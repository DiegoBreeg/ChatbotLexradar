$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\deploy\windows\Common.ps1')
function Assert([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message } }
$testRoot=Join-Path ([IO.Path]::GetTempPath()) ('LexRadar-startup-[test]-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $testRoot
function Get-ConnectorHome { $testRoot }
$recordFile=Join-Path $testRoot 'pids.json'
$currentWorker=[pscustomobject]@{
  ProcessId=731; CreationDate=(Get-Date); ExecutablePath=(Join-Path $PSHOME 'powershell.exe')
  CommandLine=('powershell.exe -NoProfile -File "{0}" -Mode Worker' -f (Join-Path $testRoot 'scripts\Start-LexRadarConnector.ps1'))
}
function Get-CimInstance { param($ClassName,$Filter,$ErrorAction); $currentWorker }
function Save-WorkerRecord([string]$Role='worker',[DateTime]$Created=$currentWorker.CreationDate) {
  @{worker=@{id=731;role=$Role;createdUtc=$Created.ToUniversalTime().ToString('o');executablePath=$currentWorker.ExecutablePath}} |
    ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $recordFile -Encoding UTF8
}
try {
  Assert (-not (Get-ConnectorWorkerProcess)) 'Missing process records were accepted.'
  Save-WorkerRecord
  Assert ([bool](Get-ConnectorWorkerProcess)) 'A verified running worker was rejected.'
  Save-WorkerRecord -Created $currentWorker.CreationDate.AddSeconds(-5)
  Assert (-not (Get-ConnectorWorkerProcess)) 'A reused PID was accepted as a running worker.'
  Save-WorkerRecord -Role 'proxy'
  Assert (-not (Get-ConnectorWorkerProcess)) 'A proxy was accepted as the worker.'
  Set-Content -LiteralPath $recordFile -Value '{incomplete' -Encoding UTF8
  Assert (-not (Get-ConnectorWorkerProcess)) 'An incomplete process registry prevented recovery.'

  # Exercise the actual Open branch without invoking processes, a browser,
  # credentials or the network. The previous launcher does not recover case 1.
  $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\deploy\windows\Start-LexRadarConnector.ps1'))
  $source=$source.Replace(". (Join-Path `$PSScriptRoot 'Common.ps1')",'').Replace('exit 0','return').Replace('exit 1','throw "Open failed"')
  $script:workerAlive=$false; $script:ready=$false; $script:launches=@(); $script:dialogs=0; $script:checks=0
  function Get-ConnectorWorkerProcess { if($script:workerAlive){[pscustomobject]@{ProcessId=731}} }
  function Read-ConnectorConfig { [pscustomobject]@{panelPort=3311} }
  function Invoke-RestMethod {
    param($Uri,$TimeoutSec)
    Assert ($Uri -eq 'http://127.0.0.1:3311/connector/status') 'The configured port was ignored.'
    $script:checks++
    if($script:workerAlive -and $script:checks -ge 2){$script:ready=$true}
    [pscustomobject]@{ready=$script:ready;connectorVersion='synthetic'}
  }
  function Start-Process {
    param($FilePath,$ArgumentList,$WindowStyle)
    $script:launches+=,[pscustomobject]@{file=$FilePath;arguments=$ArgumentList;style=$WindowStyle}
    if($FilePath -eq 'powershell.exe'){
      Assert ($ArgumentList -match '-Mode Worker') 'Recovery launched a different mode.'
      Assert ($WindowStyle -eq 'Hidden') 'Recovery opened a visible shell.'
      $script:workerAlive=$true
    } else { Assert $script:ready 'The browser opened before readiness.' }
  }
  function Start-Sleep { param($Milliseconds) }
  function Show-ConnectorStartupError { $script:dialogs++ }
  & ([ScriptBlock]::Create($source)) -Mode Open
  Assert ($script:launches.Count -eq 2 -and $script:launches[0].file -eq 'powershell.exe' -and $script:launches[1].file -eq 'http://127.0.0.1:3311') 'Orphaned proxy did not recover automatically.'
  Assert ($script:dialogs -eq 0) 'Recovery showed a failure dialog.'

  $script:workerAlive=$true; $script:ready=$false; $script:launches=@(); $script:checks=0
  & ([ScriptBlock]::Create($source)) -Mode Open
  Assert ($script:launches.Count -eq 1 -and $script:launches[0].file -eq 'http://127.0.0.1:3311') 'An existing reconnecting worker was started twice.'

  $script:ready=$true; $script:launches=@(); $script:checks=0
  & ([ScriptBlock]::Create($source)) -Mode Open
  Assert ($script:launches.Count -eq 1 -and $script:launches[0].file -eq 'http://127.0.0.1:3311') 'An already ready connector was unnecessarily restarted.'
  Write-Host 'Windows startup recovery checks passed.'
} finally {
  $resolved=[IO.Path]::GetFullPath($testRoot)
  $temporaryRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
  Assert ($resolved.StartsWith($temporaryRoot,[StringComparison]::OrdinalIgnoreCase)) 'Cleanup escaped the synthetic test directory.'
  Microsoft.PowerShell.Management\Remove-Item -LiteralPath $resolved -Recurse -Force
}
