$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$repository=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('LexRadar-updater-r4-'+[Guid]::NewGuid().ToString('N'))
$package=Join-Path $fixture 'package'
$null=New-Item -ItemType Directory -Path $package
try{
  # This package cannot run: binaries and application entry points are inert
  # fixtures, and every installer/process/network boundary is denied or mocked.
  foreach($directory in @('src','client','runtime')){$null=New-Item -ItemType Directory -Path (Join-Path $package $directory)}
  foreach($name in @('Common.ps1','Start-LexRadarConnector.ps1','Install-LexRadarConnector.ps1','Test-LexRadarConnector.ps1','Uninstall-LexRadarConnector.ps1')){
    Copy-Item -LiteralPath (Join-Path $repository ('deploy\windows\'+$name)) -Destination (Join-Path $package $name)
  }
  foreach($relative in @('src\bridge.js','client\connector-proxy.js','runtime\node.exe','runtime\LICENSE','package.json')){
    [IO.File]::WriteAllText((Join-Path $package $relative),'INERT SYNTHETIC FIXTURE; NEVER EXECUTE',[Text.UTF8Encoding]::new($false))
  }
  [IO.File]::WriteAllText((Join-Path $package 'VERSION'),'1.0.0-beta.8',[Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $package 'connector-bootstrap.json'),'{"activationUrl":"https://srv2131161.hstgr.cloud"}',[Text.UTF8Encoding]::new($false))
  $archive=Join-Path $fixture 'connector-fixture.zip'
  Compress-Archive -Path (Join-Path $package '*') -DestinationPath $archive
  $hash=(Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
  $coreSource=[IO.File]::ReadAllText((Join-Path $repository 'deploy\windows\Update-LexRadarProductionCore.ps1'),[Text.Encoding]::UTF8)
  $pinPattern="(?m)(\(Get-FileHash -LiteralPath \`$zip -Algorithm SHA256\)\.Hash -ine ')\S+(')"
  if([regex]::Matches($coreSource,$pinPattern).Count -ne 1){throw 'The connector fingerprint could not be isolated.'}
  $coreSource=[regex]::Replace($coreSource,$pinPattern,('${1}'+$hash+'${2}'))
  $coreFixture=Join-Path $fixture 'Update-LexRadarProductionCore.ps1'
  [IO.File]::WriteAllText($coreFixture,$coreSource,[Text.UTF8Encoding]::new($false))
  & (Join-Path $PSScriptRoot 'windows-updater-r4-core.ps1') -CorePath $coreFixture -ConnectorDirectory $package -ConnectorArchive $archive
  Write-Host 'Windows updater R4 isolated core checks passed.'
}finally{
  $resolved=[IO.Path]::GetFullPath($fixture)
  $allowed=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\LexRadar-updater-r4-'
  if(-not $resolved.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid fixture cleanup path.'}
  Remove-Item -LiteralPath $resolved -Recurse -Force
}
