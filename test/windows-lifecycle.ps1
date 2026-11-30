$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\deploy\windows\Common.ps1')
function Assert([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message } }
$testHome=Join-Path $env:TEMP ('LexRadar-lifecycle-test-'+[Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $testHome | Out-Null
function Get-ConnectorHome { $testHome }
function Get-NodeExecutable { Join-Path $testHome 'runtime\node.exe' }
$created=Get-Date
$script:fakeProcess=[pscustomobject]@{ProcessId=123;CreationDate=$created;ExecutablePath=(Get-NodeExecutable);CommandLine=('"{0}" "{1}"' -f (Get-NodeExecutable),(Join-Path $testHome 'app\src\bridge.js'))}
function Get-CimInstance { param($ClassName,$Filter,$ErrorAction); $script:fakeProcess }
$record=[pscustomobject]@{id=123;role='bridge';createdUtc=$created.ToUniversalTime().ToString('o');executablePath=(Get-NodeExecutable)}
Assert ([bool](Get-VerifiedConnectorProcess $record)) 'Owned absolute bridge not recognized.'
$record.createdUtc=$created.AddSeconds(-1).ToUniversalTime().ToString('o')
Assert (-not (Get-VerifiedConnectorProcess $record)) 'Reused PID accepted.'
$record.createdUtc=$created.ToUniversalTime().ToString('o')
$script:fakeProcess.CommandLine='node.exe src/bridge.js'
Assert (-not (Get-VerifiedConnectorProcess $record)) 'Ambiguous relative system Node script accepted.'
$script:fakeProcess.CommandLine=('"{0}" "{1}"' -f (Get-NodeExecutable),(Join-Path $testHome 'app\src\other.js'))
Assert (-not (Get-VerifiedConnectorProcess $record)) 'Unrelated Node process accepted.'
$script:fakeProcess.CommandLine=('"{0}" "{1}"' -f (Get-NodeExecutable),(Join-Path $testHome 'app\src\bridge.js'))
$script:fakeProcess.ExecutablePath='C:\unrelated\node.exe'
Assert (-not (Get-VerifiedConnectorProcess $record)) 'Unrelated executable accepted.'

# beta2 migration recognizes only the bundled runtime and exact known argument.
$legacy=[pscustomobject]@{Name='node.exe';ProcessId=123;SessionId=7;CreationDate=$created;ExecutablePath=(Get-NodeExecutable);CommandLine=('"{0}" src/bridge.js' -f (Get-NodeExecutable))}
Assert (Test-LegacyConnectorProcess $legacy 7) 'Legacy bundled bridge not recognized.'
$legacy.CommandLine=('"{0}" client/connector-proxy.js' -f (Get-NodeExecutable))
Assert (Test-LegacyConnectorProcess $legacy 7) 'Legacy bundled proxy not recognized.'
Assert (-not (Test-LegacyConnectorProcess $legacy 8)) 'Other-session legacy process accepted.'
$legacy.ExecutablePath='C:\Program Files\nodejs\node.exe'
Assert (-not (Test-LegacyConnectorProcess $legacy 7)) 'Arbitrary system Node accepted for migration.'
$legacy.ExecutablePath=Get-NodeExecutable
$legacy.CommandLine=('"{0}" another-app.js src/bridge.js' -f (Get-NodeExecutable))
Assert (-not (Test-LegacyConnectorProcess $legacy 7)) 'Unrelated bundled Node accepted for migration.'
$legacy.Name='powershell.exe';$legacy.ExecutablePath=Join-Path $PSHOME 'powershell.exe'
$launcherPath=Join-Path $testHome 'scripts\Start-LexRadarConnector.ps1'
$legacy.CommandLine=('"{0}" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{1}" -Mode Worker' -f $legacy.ExecutablePath,$launcherPath)
Assert (Test-LegacyConnectorProcess $legacy 7) 'Legacy worker not recognized.'
$legacy.CommandLine=$legacy.CommandLine.Replace('-Mode Worker','-Mode Open')
Assert (-not (Test-LegacyConnectorProcess $legacy 7)) 'Panel opener accepted as worker.'

$script:migrationCandidate=[pscustomobject]@{Name='node.exe';ProcessId=321;SessionId=([Diagnostics.Process]::GetCurrentProcess().SessionId);CreationDate=$created;ExecutablePath=(Get-NodeExecutable);CommandLine=('"{0}" src/bridge.js' -f (Get-NodeExecutable))}
$script:migrationQueries=0;$script:migrationKills=0
function Stop-ConnectorProcesses {}
function Get-CimInstance {
  param($ClassName,$Filter,$ErrorAction)
  if($Filter -like 'ProcessId*') {
    # PID was reused after discovery, before termination.
    [pscustomobject]@{Name='node.exe';ProcessId=321;SessionId=$script:migrationCandidate.SessionId;CreationDate=$created.AddSeconds(1);ExecutablePath=$script:migrationCandidate.ExecutablePath;CommandLine=$script:migrationCandidate.CommandLine}
  } else {
    $script:migrationQueries++
    if($script:migrationQueries -eq 1){$script:migrationCandidate}
  }
}
function Stop-Process { param($Id,[switch]$Force,$ErrorAction);$script:migrationKills++ }
Stop-ConnectorForUpgrade
Assert ($script:migrationKills -eq 0) 'Migration killed a reused PID.'

# Restore the real stop helper for the graceful-stop scenario below.
$commonAst=[Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\deploy\windows\Common.ps1')),[ref]$null,[ref]$null)
$stopDefinition=$commonAst.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Stop-ConnectorProcesses'},$true)
Invoke-Expression $stopDefinition.Extent.Text

# A validated worker receives a stop signal before any forceful fallback.
$worker=[pscustomobject]@{id=99;role='worker';createdUtc='test';executablePath='test'}
$worker | ConvertTo-Json | Set-Content (Join-Path $testHome 'worker-record.json')
@{worker=$worker;bridge=$record} | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $testHome 'pids.json')
$script:kills=0
function Get-VerifiedConnectorProcess { param($Record); if($Record -and $Record.role -eq 'worker' -and -not (Test-Path (Join-Path $testHome 'stop-request'))){ [pscustomobject]@{ProcessId=99} } }
function Start-Sleep { param($Milliseconds) }
function Stop-Process { param($Id,[switch]$Force,$ErrorAction); $script:kills++ }
Stop-ConnectorProcesses
Assert ($script:kills -eq 0) 'Graceful worker stop used force.'
Assert (-not (Test-Path (Join-Path $testHome 'pids.json'))) 'Stopped worker records retained.'

# Initialization failure must not leave the named mutex owned.
function Stop-ConnectorProcesses {}
function Get-ConnectorProcessRecord { param($ProcessId,$Role); @{id=$ProcessId;role=$Role;createdUtc='test';executablePath='test'} }
function Write-ConnectorProcessRecords { param($Records) }
function Write-ConnectorStatus { param($Values) }
function Read-ConnectorConfig { throw 'Synthetic config failure' }
function Start-Process { throw 'No process may be started by this test' }
$mutexName='Local\LexRadarLifecycleTest'+[Guid]::NewGuid().ToString()
$launcher=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\deploy\windows\Start-LexRadarConnector.ps1'))
$launcher=$launcher.Replace(". (Join-Path `$PSScriptRoot 'Common.ps1')",'').Replace("'Local\LexRadarBotConnector'",("'{0}'" -f $mutexName)).Replace('if ($failed) { exit 1 }','')
& ([ScriptBlock]::Create($launcher)) -Mode Worker
$createdNew=$false
$mutex=[Threading.Mutex]::new($true,$mutexName,[ref]$createdNew)
try { Assert $createdNew 'Initialization failure left mutex alive.' } finally { if($createdNew){$mutex.ReleaseMutex()};$mutex.Dispose() }

# The shortcut honors a custom panel port and never opens an unready panel.
function Read-ConnectorConfig { [pscustomobject]@{panelPort=3311} }
$script:ready=$false; $script:opened=@(); $script:dialogs=0
function Get-ConnectorWorkerProcess { [pscustomobject]@{ProcessId=99} }
function Show-ConnectorStartupError { $script:dialogs++ }
function Invoke-RestMethod { param($Uri,$TimeoutSec); Assert ($Uri -eq 'http://127.0.0.1:3311/connector/status') 'Open ignored configured port.'; [pscustomobject]@{ready=$script:ready} }
function Start-Process { param($FilePath); $script:opened+=,$FilePath }
$openLauncher=$launcher.Replace('$timer.Elapsed.TotalSeconds -lt 125','$timer.Elapsed.TotalSeconds -lt 0').Replace('exit 0','return').Replace('exit 1','throw "Synthetic failed Open"')
$failedOpen=$false
try { & ([ScriptBlock]::Create($openLauncher)) -Mode Open } catch { $failedOpen=$true }
Assert ($failedOpen -and $script:opened.Count -eq 0) 'Unready panel opened a browser.'
Assert ($script:dialogs -eq 1) 'Open failure did not request a visible error dialog.'
$script:ready=$true
& ([ScriptBlock]::Create($openLauncher)) -Mode Open
Assert ($script:opened.Count -eq 1 -and $script:opened[0] -eq 'http://127.0.0.1:3311') 'Ready panel used incorrect browser address.'

# WhatIf must not stop a process, remove a shortcut, or unregister a task.
function Get-ConnectorHome { Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector' }
function Stop-ConnectorProcesses { throw 'WhatIf stopped processes' }
function Unregister-ScheduledTask { throw 'WhatIf unregistered task' }
function Remove-Item { throw 'WhatIf removed files' }
$uninstall=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\deploy\windows\Uninstall-LexRadarConnector.ps1')).Replace(". (Join-Path `$PSScriptRoot 'Common.ps1')",'')
& ([ScriptBlock]::Create($uninstall)) -WhatIf

# Bypass only the mocked Remove-Item for our isolated synthetic test directory.
$resolved=[IO.Path]::GetFullPath($testHome)
Assert ($resolved.StartsWith([IO.Path]::GetFullPath($env:TEMP),[StringComparison]::OrdinalIgnoreCase)) 'Invalid cleanup path.'
Microsoft.PowerShell.Management\Remove-Item -LiteralPath $resolved -Recurse -Force
Write-Host 'Windows lifecycle regression checks passed.'
