[CmdletBinding()]
param(
  [string]$CorePath = '',
  [Parameter(Mandatory=$true)][string]$ConnectorDirectory,
  [Parameter(Mandatory=$true)][string]$ConnectorArchive
)
# Run with Windows PowerShell 5.1. Only synthetic files under this test's own
# workspace are used. All connector process/installer/network entry points are
# replaced after importing the trusted core; no real LOCALAPPDATA is changed.
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if (!$CorePath) { $CorePath=Join-Path $PSScriptRoot '..\deploy\windows\Update-LexRadarProductionCore.ps1' }
$script:FixtureRoot=Join-Path $PSScriptRoot ('ut-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
$script:RepoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$script:PackageRoot=[IO.Path]::GetFullPath($ConnectorDirectory)
$script:PackageZip=[IO.Path]::GetFullPath($ConnectorArchive)
$script:RealLocalAppData=$env:LOCALAPPDATA
$script:Identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$script:Results=New-Object 'System.Collections.Generic.List[object]'

function Assert-Test([bool]$Condition,[string]$Message) { if (!$Condition) { throw $Message } }
function Assert-InFixture([string]$Path) {
  $full=[IO.Path]::GetFullPath($Path)
  $prefix=[IO.Path]::GetFullPath($script:FixtureRoot).TrimEnd('\')+'\'
  Assert-Test ($full.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) 'Attempt to access a non-fixture test path.'
  $full
}
function Write-TestText([string]$Path,[string]$Value) {
  $null=Assert-InFixture $Path
  [IO.File]::WriteAllText($Path,$Value,[Text.UTF8Encoding]::new($false))
}
function Get-TestTree([string]$Path) {
  $rows=@()
  if (!(Test-Path -LiteralPath $Path)) { return '' }
  foreach ($file in @(Get-ChildItem -LiteralPath $Path -File -Recurse -Force | Sort-Object FullName)) {
    $rows+=($file.FullName.Substring($Path.Length)+' '+(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)
  }
  $rows -join "`n"
}
function New-TestInstallation([string]$Name,[string]$Origin='https://srv2036112.hstgr.cloud') {
  $script:CaseRoot=Join-Path $script:FixtureRoot $Name
  $script:LocalData=Join-Path $script:CaseRoot "Edimilson Junior [isolado] O'Brien"
  $script:ConnectorHome=Join-Path $script:LocalData 'LexRadar Bot Connector'
  $script:Work=Join-Path $script:CaseRoot 'work [safe]'
  foreach ($path in @($script:LocalData,$script:ConnectorHome,(Join-Path $script:ConnectorHome 'secrets'),(Join-Path $script:ConnectorHome 'scripts'),(Join-Path $script:ConnectorHome 'app'),(Join-Path $script:ConnectorHome 'logs'))) {
    $null=New-Item -ItemType Directory -Path $path -Force
  }
  $script:OldAdmin=('a'*43)
  $script:OldBridge=('b'*43)
  $script:NewAdmin=('c'*43)
  $script:NewBridge=('d'*43)
  $script:ActivationPlain=('e'*43)
  $script:OldInstallationId='synthetic-installation-0123456789'
  $configuration=[ordered]@{version='1.0.0-beta.5';transport='https';upstreamUrl=$Origin;installationId=$script:OldInstallationId;panelPort=3311;syncIntervalMs=47000;customPreserved='fixture'}
  Write-TestText (Join-Path $script:ConnectorHome 'config.json') ($configuration|ConvertTo-Json)
  foreach ($pair in @(@('admin-token',$script:OldAdmin),@('bridge-token',$script:OldBridge))) {
    $secret=ConvertTo-SecureString $pair[1] -AsPlainText -Force
    try { $protected=ConvertFrom-SecureString $secret; Write-TestText (Join-Path $script:ConnectorHome ('secrets\'+$pair[0]+'.dat')) $protected }
    finally { $secret.Dispose() }
  }
  Copy-Item -LiteralPath (Join-Path $script:PackageRoot 'Common.ps1') -Destination (Join-Path $script:ConnectorHome 'scripts\Common.ps1')
  Copy-Item -LiteralPath (Join-Path $script:PackageRoot 'Start-LexRadarConnector.ps1') -Destination (Join-Path $script:ConnectorHome 'scripts\Start-LexRadarConnector.ps1')
  Write-TestText (Join-Path $script:ConnectorHome 'app\previous.txt') 'old-app-marker'
  Write-TestText (Join-Path $script:ConnectorHome 'logs\previous.log') 'old-log-marker'
  $script:OriginalTree=Get-TestTree $script:ConnectorHome
  $script:Events=New-Object 'System.Collections.Generic.List[string]'
  $script:HttpMode='ok'; $script:InstallerMode='ok'; $script:PackageMode='local'; $script:StopMode='ok'
  $script:Elevated=$false
  $script:MockLegacyOwners=$false;$script:LegacyBeforeSwap=$true;$script:CanonicalMismatch=$false
  $script:ProgressMessages=New-Object 'System.Collections.Generic.List[string]'
}
function Read-TestToken([string]$Name,[string]$ConnectorHome=$script:ConnectorHome) {
  $path=Join-Path $ConnectorHome ('secrets\'+$Name+'.dat')
  $value=(Get-Content -LiteralPath $path -Raw -Encoding UTF8).Trim()|ConvertTo-SecureString
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($value)
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer);$value.Dispose() }
}
function Invoke-TestUpdate {
  $code=ConvertTo-SecureString $script:ActivationPlain -AsPlainText -Force
  try {
    Invoke-LexRadarProductionUpdate -ActivationCode $code -WorkDirectory $script:Work -Progress {param($Message);$script:ProgressMessages.Add([string]$Message)}
  } finally { $code.Dispose() }
}
function Assert-OldInstallation {
  Assert-Test ((Get-TestTree $script:ConnectorHome) -ceq $script:OriginalTree) 'Previous installation bytes changed after a failed update.'
  Assert-Test ((Read-TestToken 'admin-token') -ceq $script:OldAdmin) 'Previous DPAPI admin token is not readable.'
  Assert-Test ((Read-TestToken 'bridge-token') -ceq $script:OldBridge) 'Previous DPAPI bridge token is not readable.'
  Assert-Test ($env:LOCALAPPDATA -ceq $script:RealLocalAppData) 'Test or core changed LOCALAPPDATA.'
}
function Invoke-TestCase([string]$Name,[scriptblock]$Body) {
  & $Body
  if (Get-Variable CaseRoot -Scope Script -ErrorAction SilentlyContinue) {
    foreach ($file in @(Get-ChildItem -LiteralPath $script:CaseRoot -File -Force -Recurse | Where-Object {$_.Extension -in @('.json','.dat','.log','.txt')})) {
      $text=[IO.File]::ReadAllText($file.FullName)
      foreach ($sensitive in @($script:ActivationPlain,$script:OldAdmin,$script:OldBridge,$script:NewAdmin,$script:NewBridge)) {
        Assert-Test (!$text.Contains($sensitive)) 'Fixture journal, configuration, logs, or credentials contain a plaintext secret.'
      }
    }
  }
  $script:Results.Add([pscustomobject]@{name=$Name;passed=$true})
}

$null=New-Item -ItemType Directory -Path $script:FixtureRoot
try {
  $tokens=$null;$errors=$null
  $null=[Management.Automation.Language.Parser]::ParseFile([IO.Path]::GetFullPath($CorePath),[ref]$tokens,[ref]$errors)
  Assert-Test (@($errors).Count -eq 0) 'Core does not parse in Windows PowerShell 5.1.'
  # Parallel test runs have independent synthetic installations. Give their
  # production update mutex independent namespaces too; retain real locking
  # within this test run and never contend with the installed connector.
  $isolatedCore=[IO.File]::ReadAllText([IO.Path]::GetFullPath($CorePath),[Text.Encoding]::UTF8)
  $isolatedCore=$isolatedCore.Replace('Local\LexRadarBotProductionUpdate-','Local\LexRadarBotProductionUpdate-Test-'+[Guid]::NewGuid().ToString('N')+'-')
  . ([ScriptBlock]::Create($isolatedCore))
  $script:OriginalPackageFunction=${function:Get-LexRadarProductionPackage}

  function Get-LexRadarProductionContext {
    [pscustomobject]@{LocalAppData=$script:LocalData;CanonicalLocalAppData=$(if($script:CanonicalMismatch){$script:CaseRoot}else{$script:LocalData});Account=$script:Identity.Name;Sid=$script:Identity.User.Value;Elevated=$script:Elevated}
  }
  function Get-Item {
    [CmdletBinding()]param([string]$LiteralPath,[switch]$Force)
    $item=Microsoft.PowerShell.Management\Get-Item -LiteralPath $LiteralPath -Force:$Force
    if($script:MockLegacyOwners -and ($item.FullName -eq $script:LocalData -or ($script:LegacyBeforeSwap -and ($item.FullName -eq $script:ConnectorHome -or $item.FullName.StartsWith($script:ConnectorHome+'\',[StringComparison]::OrdinalIgnoreCase))))) {
      $mock=[pscustomobject]@{Attributes=$item.Attributes;PSIsContainer=$item.PSIsContainer;FullName=$item.FullName;FakeOwner=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')}
      $mock|Add-Member -MemberType ScriptMethod -Name GetAccessControl -Value {
        param($Sections)
        $acl=[pscustomobject]@{FakeOwner=$this.FakeOwner}
        $acl|Add-Member -MemberType ScriptMethod -Name GetOwner -Value {param($Type);$this.FakeOwner}
        $acl
      }
      return $mock
    }
    $item
  }
  function Get-LexRadarProductionPackage {
    param([string]$WorkDirectory)
    if ($script:PackageMode -eq 'real') { return & $script:OriginalPackageFunction -WorkDirectory $WorkDirectory }
    [pscustomobject]@{PackageRoot=$script:PackageRoot}
  }
  function Invoke-LexRadarProductionHttp {
    param([string]$Uri,[string]$Method='Get',$Headers,$Body,[string]$OutFile)
    $script:Events.Add(('HTTP '+$Method+' '+([Uri]$Uri).AbsolutePath))
    Assert-Test (([Uri]$Uri).GetLeftPart([UriPartial]::Authority) -eq 'https://srv2131161.hstgr.cloud') 'Updater contacted an unexpected origin.'
    if ($OutFile) {
      $null=Assert-InFixture $OutFile
      if ($script:HttpMode -eq 'download-failed') { throw 'synthetic network failure' }
      if ($script:HttpMode -eq 'hash-mismatch') { Write-TestText $OutFile 'synthetic corrupted ZIP'; return }
      Copy-Item -LiteralPath $script:PackageZip -Destination $OutFile
      return
    }
    if (([Uri]$Uri).AbsolutePath -eq '/health') { return [pscustomobject]@{ok=$true;service='lexradar-whatsapp-bot'} }
    if (([Uri]$Uri).AbsolutePath -eq '/connector/activate') {
      if ($script:HttpMode -eq 'bad-code') { throw 'synthetic activation rejection' }
      $payload=$Body|ConvertFrom-Json
      Assert-Test ($payload.code -ceq $script:ActivationPlain) 'Activation body did not receive the SecureString value.'
      return [pscustomobject]@{installationId=$payload.installationId;adminToken=$script:NewAdmin;bridgeToken=$script:NewBridge}
    }
    if (([Uri]$Uri).AbsolutePath -eq '/api/status') {
      if ($script:HttpMode -eq 'status-failed') { throw 'synthetic status rejection' }
      Assert-Test ($Headers.Authorization -ceq ('Bearer '+$script:NewAdmin) -or $Headers.Authorization -ceq ('Bearer '+$script:OldAdmin)) 'Authenticated probe missing expected fixture token.'
      return [pscustomobject]@{dispatchEnabled=$false;leads=0;instances=@();campaigns=0}
    }
    throw 'Unexpected fake HTTP endpoint.'
  }
  function Stop-LexRadarProductionConnector {
    param([string]$PackageRoot,[string]$ConnectorHome)
    $null=Assert-InFixture $ConnectorHome
    $script:Events.Add('STOP')
    if ($script:StopMode -eq 'failed') { throw 'synthetic stop rejection' }
    $script:LegacyBeforeSwap=$false
  }
  function Invoke-LexRadarProductionInstaller {
    param([string]$PackageRoot,[string]$ConnectorHome,[int]$PanelPort,[int]$SyncIntervalSeconds)
    $null=Assert-InFixture $ConnectorHome
    $script:Events.Add('INSTALL')
    $configuration=Get-Content -LiteralPath (Join-Path $ConnectorHome 'config.json') -Raw -Encoding UTF8|ConvertFrom-Json
    $configuration.version='1.0.0-beta.8'
    Write-TestText (Join-Path $ConnectorHome 'config.json') ($configuration|ConvertTo-Json -Depth 20)
    if (!(Test-Path -LiteralPath (Join-Path $ConnectorHome 'app'))) { $null=New-Item -ItemType Directory -Path (Join-Path $ConnectorHome 'app') }
    Write-TestText (Join-Path $ConnectorHome 'app\new.txt') 'new-app-marker'
    if ($script:InstallerMode -eq 'failed') { throw 'synthetic installer failure after writes' }
    foreach ($directory in @('src','client')) { Copy-Item -LiteralPath (Join-Path $PackageRoot $directory) -Destination (Join-Path $ConnectorHome 'app') -Recurse }
    Copy-Item -LiteralPath (Join-Path $PackageRoot 'package.json') -Destination (Join-Path $ConnectorHome 'app\package.json')
    Copy-Item -LiteralPath (Join-Path $PackageRoot 'runtime') -Destination $ConnectorHome -Recurse
    $null=New-Item -ItemType Directory -Path (Join-Path $ConnectorHome 'scripts') -Force
    foreach ($name in @('Common.ps1','Start-LexRadarConnector.ps1','Test-LexRadarConnector.ps1','Uninstall-LexRadarConnector.ps1')) { Copy-Item -LiteralPath (Join-Path $PackageRoot $name) -Destination (Join-Path $ConnectorHome 'scripts') }
  }
  # Hard deny OS operations outside the explicit, safely mocked boundaries.
  function Start-Process { throw 'Forbidden real process launch during isolated updater test.' }
  function Stop-Process { throw 'Forbidden real process stop during isolated updater test.' }
  function Invoke-WebRequest { throw 'Forbidden real network during isolated updater test.' }
  function Invoke-RestMethod { throw 'Forbidden real network during isolated updater test.' }
  function Register-ScheduledTask { throw 'Forbidden real task registration during isolated updater test.' }
  function Unregister-ScheduledTask { throw 'Forbidden real task mutation during isolated updater test.' }

  Invoke-TestCase 'Windows PowerShell 5.1 syntax' { Assert-Test ($PSVersionTable.PSVersion.Major -eq 5) 'Run this regression with Windows PowerShell 5.1.' }
  foreach ($failure in @('bad-code','status-failed')) {
    Invoke-TestCase ($failure+' preserves installation before stopping') {
      New-TestInstallation $failure
      $script:HttpMode=$failure
      $failed=$false
      try { $null=Invoke-TestUpdate } catch { $failed=$true }
      Assert-Test $failed 'Unsafe activation failure was accepted.'
      Assert-Test (!$script:Events.Contains('STOP')) 'Existing connector stopped before activation validation.'
      Assert-Test (!$script:Events.Contains('INSTALL')) 'Installer was invoked for invalid activation.'
      Assert-OldInstallation
    }
  }
  foreach ($failure in @('download-failed','hash-mismatch')) {
    Invoke-TestCase ($failure+' preserves installation before stopping') {
      New-TestInstallation $failure
      $script:PackageMode='real';$script:HttpMode=$failure
      $failed=$false
      try { $null=Invoke-TestUpdate } catch { $failed=$true }
      Assert-Test $failed 'Broken or unavailable package was accepted.'
      Assert-Test (!$script:Events.Contains('STOP')) 'Existing connector stopped before package validation.'
      Assert-Test (!$script:Events.Contains('INSTALL')) 'Installer ran for an unverified package.'
      Assert-Test (@($script:Events|Where-Object {$_ -like 'HTTP*connector/activate'}).Count -eq 0) 'Activation code was consumed before verifying the package.'
      Assert-OldInstallation
    }
  }
  Invoke-TestCase 'installer failure after partial writes restores complete old installation and DPAPI' {
    New-TestInstallation 'installer-failed'
    $script:InstallerMode='failed'
    $failed=$false
    try { $null=Invoke-TestUpdate } catch { $failed=$true }
    Assert-Test $failed 'Synthetic installation failure was ignored.'
    Assert-Test ($script:Events.Contains('STOP') -and $script:Events.Contains('INSTALL')) 'Rollback regression did not reach the post-write failure.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'stop failure preserves complete old installation' {
    New-TestInstallation 'stop-failed'
    $script:StopMode='failed'
    $failed=$false
    try { $null=Invoke-TestUpdate } catch { $failed=$true }
    Assert-Test $failed 'Stop failure was ignored.'
    Assert-Test (!$script:Events.Contains('INSTALL')) 'Installer ran despite the stop failure.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'elevated context rejected before network and installation changes' {
    New-TestInstallation 'elevated'
    $script:Elevated=$true
    $failed=$false
    try { $null=Invoke-TestUpdate } catch { $failed=$true }
    Assert-Test $failed 'Elevated execution was not refused.'
    Assert-Test ($script:Events.Count -eq 0) 'Elevated context performed network or process operations.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'work inside installed home refused without changing old files' {
    New-TestInstallation 'nested-work'
    $script:Work=Join-Path $script:ConnectorHome 'unsafe-work'
    $failed=$false
    try { $null=Invoke-TestUpdate } catch { $failed=$true }
    Assert-Test $failed 'Nested work directory was accepted.'
    Assert-Test ($script:Events.Count -eq 0) 'Nested work directory performed network or process operations.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'junction below existing installation refused before activation' {
    New-TestInstallation 'reparse'
    $target=Join-Path $script:CaseRoot 'external synthetic directory'
    $null=New-Item -ItemType Directory -Path $target
    Write-TestText (Join-Path $target 'canary.txt') 'untouched'
    $junction=Join-Path $script:ConnectorHome 'linked-directory'
    try {
      $null=New-Item -ItemType Junction -Path $junction -Target $target
      $failed=$false
      try { $null=Invoke-TestUpdate } catch { $failed=$true }
      Assert-Test $failed 'Reparse point below connector home was accepted.'
      Assert-Test ($script:Events.Count -eq 0) 'Reparse point validation occurred after activation or stop.'
      Assert-Test (([IO.File]::ReadAllText((Join-Path $target 'canary.txt'))) -ceq 'untouched') 'Junction target changed.'
    } finally {
      if (Test-Path -LiteralPath $junction) { [IO.Directory]::Delete($junction) }
    }
    Assert-OldInstallation
  }
  Invoke-TestCase 'real verified ZIP success with spaces brackets and apostrophe preserves backup and local settings' {
    New-TestInstallation 'success'
    $script:PackageMode='real'
    $answer=Invoke-TestUpdate
    Assert-Test ($answer.connectionVerified -eq $true) 'Success did not authenticate the new connection.'
    Assert-Test ($answer.upstreamUrl.TrimEnd('/') -eq 'https://srv2131161.hstgr.cloud') 'Success uses an unexpected origin.'
    $newConfig=Get-Content -LiteralPath (Join-Path $script:ConnectorHome 'config.json') -Raw -Encoding UTF8|ConvertFrom-Json
    Assert-Test ($newConfig.panelPort -eq 3311 -and $newConfig.syncIntervalMs -eq 47000) 'Valid local port or interval was lost.'
    Assert-Test ((Read-TestToken 'admin-token') -ceq $script:NewAdmin -and (Read-TestToken 'bridge-token') -ceq $script:NewBridge) 'New DPAPI credentials are not readable by this Windows account.'
    $null=Assert-InFixture $answer.backupDirectory
    Assert-Test ((Get-TestTree $answer.backupDirectory) -ceq $script:OriginalTree) 'Success did not preserve the complete old installation.'
    foreach ($message in $script:ProgressMessages) {
      Assert-Test (!$message.Contains($script:ActivationPlain) -and !$message.Contains($script:NewAdmin) -and !$message.Contains($script:NewBridge)) 'Progress exposed a fixture credential.'
    }
  }
  Invoke-TestCase 'existing production activation reused without another activation request' {
    New-TestInstallation 'reused' 'https://srv2131161.hstgr.cloud'
    $answer=Invoke-LexRadarProductionUpdate -WorkDirectory $script:Work
    Assert-Test ($answer.connectionVerified -eq $true -and $answer.activationUsed -eq $false -and $answer.reusedActivation -eq $true) 'Valid production activation was not reused without a code.'
    Assert-Test (@($script:Events|Where-Object {$_ -like 'HTTP*connector/activate'}).Count -eq 0) 'Existing valid activation unnecessarily consumed another code.'
    Assert-Test ((Read-TestToken 'admin-token') -ceq $script:OldAdmin -and (Read-TestToken 'bridge-token') -ceq $script:OldBridge) 'Reused DPAPI credentials differ.'
  }
  Invoke-TestCase 'unavailable production activation refuses fallback activation and preserves files' {
    New-TestInstallation 'reused-offline' 'https://srv2131161.hstgr.cloud'
    $script:HttpMode='status-failed'
    $rejected=$false
    try{$null=Invoke-TestUpdate}catch{$rejected=$_.Exception.Data['SafeCode'] -eq 'existing-activation-unavailable'}
    Assert-Test $rejected 'An unavailable existing activation was silently replaced.'
    Assert-Test (@($script:Events|Where-Object {$_ -like 'HTTP*connector/activate'}).Count -eq 0) 'An unavailable activation consumed a new code.'
    Assert-Test (!$script:Events.Contains('STOP') -and !$script:Events.Contains('INSTALL')) 'An unavailable activation altered running components.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'legacy production without a new code is preserved' {
    New-TestInstallation 'legacy-no-code'
    $rejected=$false
    try{$null=Invoke-LexRadarProductionUpdate -WorkDirectory $script:Work}catch{$rejected=$_.Exception.Data['SafeCode'] -eq 'activation-code-required'}
    Assert-Test $rejected 'A migration without a new activation code was accepted.'
    Assert-Test (@($script:Events|Where-Object {$_ -like 'HTTP*connector/activate'}).Count -eq 0) 'A migration consumed an absent code.'
    Assert-Test (!$script:Events.Contains('STOP')) 'A migration without a code stopped the old connector.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'legacy owner mismatch accepted while private paths remain strict' {
    New-TestInstallation 'legacy-owner-success'
    $script:MockLegacyOwners=$true
    $rejected=$false
    try { Assert-LexRadarProductionPath $script:ConnectorHome $script:Identity.User.Value -Directory -Tree } catch { $rejected=$_.Exception.Data['SafeCode'] -eq 'private-owner-mismatch' }
    Assert-Test $rejected 'Fixture did not prove strict legacy ownership mismatch.'
    Assert-LexRadarProductionPath $script:ConnectorHome $script:Identity.User.Value -Directory -Tree -AllowExistingOwner
    $answer=Invoke-TestUpdate
    Assert-Test ($answer.connectionVerified -eq $true) 'Legacy owner profile did not update.'
    Assert-Test ((Get-TestTree $answer.backupDirectory) -ceq $script:OriginalTree) 'Legacy owner backup lost bytes.'
    $rejected=$false
    try { Assert-LexRadarProductionPath $script:Work 'S-1-5-18' -Directory } catch { $rejected=$_.Exception.Data['SafeCode'] -eq 'private-owner-mismatch' }
    Assert-Test $rejected 'New private work path ownership is no longer strict.'
  }
  Invoke-TestCase 'legacy owner mismatch preserves complete old installation after partial failure' {
    New-TestInstallation 'legacy-owner-rollback'
    $script:MockLegacyOwners=$true;$script:InstallerMode='failed'
    $failed=$false
    try { $null=Invoke-TestUpdate } catch { $failed=$true }
    Assert-Test ($failed -and $script:Events.Contains('INSTALL')) 'Legacy owner rollback did not reach installer.'
    Assert-OldInstallation
  }
  Invoke-TestCase 'canonical profile mismatch rejected before HTTP' {
    New-TestInstallation 'profile-mismatch'
    $script:CanonicalMismatch=$true
    $rejected=$false
    try {$null=Invoke-TestUpdate}catch{$rejected=$_.Exception.Data['SafeCode'] -eq 'profile-mismatch'}
    Assert-Test ($rejected -and $script:Events.Count -eq 0) 'Mismatched profile performed an operation.'
    Assert-OldInstallation
  }
  $script:Results | ConvertTo-Json -Depth 5
} catch {
  Write-Output $_.ScriptStackTrace
  throw
} finally {
  Assert-Test ($env:LOCALAPPDATA -ceq $script:RealLocalAppData) 'LOCALAPPDATA was altered.'
  $resolved=[IO.Path]::GetFullPath($script:FixtureRoot)
  $allowed=[IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\')+'\ut-'
  Assert-Test ($resolved.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)) 'Invalid fixture cleanup path.'
  if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Force -Recurse }
}
