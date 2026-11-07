$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\deploy\windows\Common.ps1')

function Assert([bool]$Condition,[string]$Message) { if (-not $Condition) { throw $Message } }
$secretTestDirectory=Join-Path $env:TEMP ('LexRadar-secrets-test-'+[Guid]::NewGuid().ToString())
$secretTestPath=Join-Path $secretTestDirectory 'secrets'
New-Item -ItemType Directory -Path $secretTestPath | Out-Null
function Get-ConnectorHome { $secretTestDirectory }
try {
  Protect-ConnectorSecretPath $secretTestPath -Directory
  ConvertTo-SecureString 'synthetic-roundtrip-token' -AsPlainText -Force | ConvertFrom-SecureString | Set-Content (Join-Path $secretTestPath 'admin-token.dat')
  Protect-ConnectorSecretPath (Join-Path $secretTestPath 'admin-token.dat')
  # Reinstall repeats protection on an existing directory and DPAPI file.
  foreach ($attempt in 1..3) {
    Protect-ConnectorSecretPath $secretTestPath -Directory
    Protect-ConnectorSecretPath (Join-Path $secretTestPath 'admin-token.dat')
  }
  Assert ((Unprotect-ConnectorSecret 'admin-token') -eq 'synthetic-roundtrip-token') 'DPAPI credential roundtrip failed.'
  $actualAcl=Get-Acl -LiteralPath $secretTestPath
  Assert ($actualAcl.AreAccessRulesProtected -and $actualAcl.Access.Count -eq 1) 'Credential directory ACL not exclusive.'
} finally {
  $resolved=[IO.Path]::GetFullPath($secretTestDirectory)
  Assert ($resolved.StartsWith([IO.Path]::GetFullPath($env:TEMP),[StringComparison]::OrdinalIgnoreCase)) 'Invalid secret test cleanup path.'
  Remove-Item -LiteralPath $resolved -Recurse -Force
}
foreach ($origin in @('https://connector.example','https://connector.example:443/')) {
  Assert ((Assert-ConnectorHttpsOrigin $origin) -eq 'https://connector.example') 'Valid origin rejected.'
}
foreach ($origin in @('http://connector.example','https://user:password@connector.example','https://connector.example/path','https://connector.example?','https://connector.example#')) {
  $rejected=$false
  try { Assert-ConnectorHttpsOrigin $origin } catch { $rejected=$true }
  Assert $rejected "Unsafe origin accepted: $origin"
}

function Invoke-RestMethod {
  param($Uri,$Headers,$TimeoutSec,$MaximumRedirection)
  Assert ($Uri -eq 'https://connector.example/api/status') 'Readiness used public health.'
  Assert ($Headers.Authorization -eq 'Bearer test-token') 'Readiness missing authentication.'
  Assert ($MaximumRedirection -eq 0) 'Readiness permits credential redirect.'
  throw 'HTTP 401'
}
Assert (-not (Test-ConnectorAuthenticatedConnection 'https://connector.example' 'test-token')) 'Revoked token appears connected.'
function Invoke-RestMethod { param($Uri,$Headers,$TimeoutSec,$MaximumRedirection); [pscustomobject]@{status='ok'} }
Assert (Test-ConnectorAuthenticatedConnection 'https://connector.example' 'test-token') 'Authenticated success rejected.'

$script:started=@(); $script:statuses=@(); $script:checks=0
$testDirectory=Join-Path $env:TEMP ('LexRadar-worker-test-'+[Guid]::NewGuid().ToString())
New-Item -ItemType Directory -Path $testDirectory | Out-Null
function Get-ConnectorHome { $testDirectory }
function Read-ConnectorConfig { [pscustomobject]@{transport='https';upstreamUrl='https://connector.example';panelPort=3311;version='test';syncIntervalMs=30000} }
function Get-NodeExecutable { 'node.exe' }
function Unprotect-ConnectorSecret { 'test-token' }
function Stop-ConnectorProcesses {}
function Get-ConnectorProcessRecord { param($ProcessId,$Role); @{id=$ProcessId;role=$Role;createdUtc='test';executablePath='test'} }
function Write-ConnectorProcessRecords { param($Records) }
function Test-ConnectorAuthenticatedConnection {
  param($UpstreamUrl,$AdminToken)
  Assert ($UpstreamUrl -eq 'https://connector.example' -and $AdminToken -eq 'test-token') 'Connection check lacks token.'
  $script:checks++; return $script:checks -eq 1
}
function Start-Process {
  param($FilePath,$ArgumentList,$WorkingDirectory,[switch]$PassThru,$WindowStyle,$RedirectStandardOutput,$RedirectStandardError)
  Assert ($FilePath -eq 'node.exe') 'HTTPS mode launched SSH.'
  $script:started+=@{arguments=$ArgumentList;remoteUrl=$env:BOT_REMOTE_URL;allowRemote=$env:BRIDGE_ALLOW_REMOTE;admin=$env:BOT_ADMIN_TOKEN;bridge=$env:BOT_BRIDGE_TOKEN}
  [pscustomobject]@{Id=123;HasExited=$false}
}
function Write-ConnectorStatus { param($Values); $script:statuses+=,$Values }
function Start-Sleep { $bridgeProcess.HasExited=$true; $proxyProcess.HasExited=$true }
function Stop-Process { param($Id,[switch]$Force,$ErrorAction) }
function Get-Content { param($Path,$Tail); '{"event":"bridge.synced","eligible":2}' }
function Set-Content { param($Path,$Encoding); process {} }
function Add-Content { param($Path); process {} }
try {
  $launcher=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '..\deploy\windows\Start-LexRadarConnector.ps1'))
  $launcher=$launcher.Replace(". (Join-Path `$PSScriptRoot 'Common.ps1')",'').Replace("'Local\LexRadarBotConnector'",("'Local\LexRadarTest{0}'" -f [Guid]::NewGuid())).Replace('if ($failed) { exit 1 }','')
  & ([ScriptBlock]::Create($launcher)) -Mode Worker
  Assert ($script:started.Count -eq 2) 'Worker did not launch both components.'
  $bridge=@($script:started | Where-Object { $_.arguments -like '*\src\bridge.js*' })[0]
  Assert ($bridge.allowRemote -eq 'true') 'HTTPS bridge remote permission missing.'
  Assert ($bridge.remoteUrl -eq 'https://connector.example') 'Bridge uses incorrect origin.'
  Assert (-not $bridge.admin -and $bridge.bridge -eq 'test-token') 'Bridge inherited incorrect credentials.'
  Assert ($script:checks -eq 2) 'Worker did not recheck revoked token.'
  Assert (@($script:statuses | Where-Object { $_['tunnelConnected'] -eq $true -and $_['connectionCheckedAt'] }).Count -eq 1) 'Initial readiness missing.'
  Assert (@($script:statuses | Where-Object { $_['tunnelConnected'] -eq $false -and $_['connectionCheckedAt'] }).Count -eq 1) 'Revocation readiness missing.'
  Assert (-not $env:BRIDGE_ALLOW_REMOTE) 'Bridge environment was not cleared.'
} finally {
  $resolved=[IO.Path]::GetFullPath($testDirectory)
  Assert ($resolved.StartsWith([IO.Path]::GetFullPath($env:TEMP),[StringComparison]::OrdinalIgnoreCase)) 'Invalid test cleanup path.'
  Remove-Item -LiteralPath $resolved -Recurse -Force
}
Write-Host 'Windows activation regression checks passed.'
