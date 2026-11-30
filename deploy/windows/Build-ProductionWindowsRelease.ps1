[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$NodeRuntimeDir,
  [string]$OutputDir='',
  [switch]$SnapshotReady
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if(-not $SnapshotReady){throw 'Finalize e valide o snapshot de codigo antes de gerar a publicacao. Use -SnapshotReady somente depois dessa conferencia.'}
$repo=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
if(-not $OutputDir){$OutputDir=Join-Path $repo 'artifacts'}
$OutputDir=[IO.Path]::GetFullPath($OutputDir)
if(-not(Test-Path -LiteralPath $OutputDir)){$null=New-Item -ItemType Directory -Path $OutputDir}
$connectorOutput=Join-Path $OutputDir 'production-connector-beta8'
$updaterOutput=Join-Path $OutputDir 'production-updater-20261130-r4'
foreach($destination in @($connectorOutput,$updaterOutput)){
  if(Test-Path -LiteralPath $destination){throw 'Ja existe uma publicacao neste destino. Preserve-a e escolha outra pasta de saida.'}
}
$null=New-Item -ItemType Directory -Path $connectorOutput
& (Join-Path $PSScriptRoot 'Build-ClientPackage.ps1') -Version '1.0.0-beta.8' -NodeRuntimeDir $NodeRuntimeDir -OutputDir $connectorOutput -ActivationUrl 'https://srv2131161.hstgr.cloud'
$connectorDirectory=Join-Path $connectorOutput 'LexRadar-Bot-Connector-1.0.0-beta.8'
$connectorZip=$connectorDirectory+'.zip'
$connectorHash=(Get-FileHash -LiteralPath $connectorZip -Algorithm SHA256).Hash.ToLowerInvariant()
$corePath=Join-Path $PSScriptRoot 'Update-LexRadarProductionCore.ps1'
$core=[IO.File]::ReadAllText($corePath,[Text.Encoding]::UTF8)
$pinPattern="(?m)(\(Get-FileHash -LiteralPath \`$zip -Algorithm SHA256\)\.Hash -ine ')\S+(')"
$pinMatches=[regex]::Matches($core,$pinPattern)
if($pinMatches.Count -ne 1){throw 'O hash fixado do conector nao foi localizado de forma univoca.'}
$core=[regex]::Replace($core,$pinPattern,('${1}'+$connectorHash+'${2}'))
[IO.File]::WriteAllText($corePath,$core,[Text.UTF8Encoding]::new($false))
$null=New-Item -ItemType Directory -Path $updaterOutput
$payload=Join-Path $updaterOutput 'LexRadar-Bot-Atualizador-20261130-r4'
$null=New-Item -ItemType Directory -Path $payload
$entries=@()
foreach($name in @('AtualizarLexRadarBot.cmd','Update-LexRadarProduction.ps1','Update-LexRadarProductionCore.ps1','ATUALIZADOR-LEIA-ME.txt')){
  $source=Join-Path $PSScriptRoot $name
  $target=Join-Path $payload $(if($name -eq 'ATUALIZADOR-LEIA-ME.txt'){'LEIA-ME.txt'}else{$name})
  $text=[IO.File]::ReadAllText($source,[Text.Encoding]::UTF8) -replace '\r?\n',"`r`n"
  if($name.EndsWith('.cmd')){[IO.File]::WriteAllText($target,$text,[Text.ASCIIEncoding]::new())}
  else{[IO.File]::WriteAllText($target,$text,[Text.UTF8Encoding]::new($true))}
  if($name.EndsWith('.ps1')){
    $tokens=$null;$errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($target,[ref]$tokens,[ref]$errors)
    if(@($errors).Count){throw ('Erro de sintaxe PowerShell 5.1: '+$name)}
    if([IO.File]::ReadAllBytes($target)[0] -ne 239){throw 'Scripts distribuidos exigem UTF8 BOM para Windows PowerShell 5.1.'}
  }
  $entries+=[pscustomobject]@{name=[IO.Path]::GetFileName($target);bytes=(Get-Item -LiteralPath $target).Length;sha256=(Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()}
}
$updaterZip=Join-Path $updaterOutput 'LexRadar-Bot-Atualizador-20261130-r4.zip'
Compress-Archive -LiteralPath @($entries|ForEach-Object{Join-Path $payload $_.name}) -DestinationPath $updaterZip -CompressionLevel Optimal
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($updaterZip)
try{
  if($archive.Entries.Count -ne 4){throw 'Conteudo inesperado no ZIP do atualizador.'}
  foreach($entry in $archive.Entries){
    if($entry.FullName -notin $entries.name){throw 'Arquivo inesperado no ZIP do atualizador.'}
    $stream=$entry.Open();$sha=[Security.Cryptography.SHA256]::Create()
    try{$actual=([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant()}
    finally{$stream.Dispose();$sha.Dispose()}
    if($actual -ne ($entries|Where-Object name -eq $entry.FullName).sha256){throw 'Hash incorreto no ZIP do atualizador.'}
  }
}finally{$archive.Dispose()}
$result=[ordered]@{
  createdAt=[DateTime]::UtcNow.ToString('o');connectorVersion='1.0.0-beta.8';connectorArchive=$connectorZip
  connectorDirectory=$connectorDirectory;connectorSha256=$connectorHash;connectorBytes=(Get-Item -LiteralPath $connectorZip).Length
  updaterVersion='20261130.4';updaterArchive=$updaterZip;updaterSha256=(Get-FileHash -LiteralPath $updaterZip -Algorithm SHA256).Hash.ToLowerInvariant()
  updaterBytes=(Get-Item -LiteralPath $updaterZip).Length;files=$entries
  connectorUrl='https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Connector-1.0.0-beta.8.zip'
  updaterUrl='https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Atualizador-20261130-r4.zip'
  containsCredentials=$false;clientInstalled=$false;published=$false;realSends=0;testsCompleted=$false
}
$result|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $updaterOutput 'verification.json') -Encoding UTF8
$result|ConvertTo-Json -Depth 8
