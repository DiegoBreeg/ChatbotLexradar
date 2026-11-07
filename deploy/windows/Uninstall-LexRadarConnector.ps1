[CmdletBinding(SupportsShouldProcess)]
param([switch]$KeepDiagnostics)
. (Join-Path $PSScriptRoot 'Common.ps1')

$connectorHome=Get-ConnectorHome
$expected=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector'))
if ([IO.Path]::GetFullPath($connectorHome) -ne $expected -or -not $connectorHome.StartsWith([IO.Path]::GetFullPath($env:LOCALAPPDATA),[StringComparison]::OrdinalIgnoreCase)) {
  throw 'Destino de desinstalacao invalido.'
}
if (-not $PSCmdlet.ShouldProcess($expected,'Encerrar e remover o conector, atalhos, inicializacao automatica e credenciais protegidas')) { return }
Stop-ConnectorProcesses
Unregister-ScheduledTask -TaskName 'LexRadar Bot Connector' -Confirm:$false -ErrorAction SilentlyContinue
foreach ($shortcut in @((Join-Path ([Environment]::GetFolderPath('Desktop')) 'LexRadar Bot.lnk'),(Join-Path ([Environment]::GetFolderPath('Programs')) 'LexRadar Bot.lnk'),(Join-Path ([Environment]::GetFolderPath('Startup')) 'LexRadar Bot Connector.lnk'))) {
  Remove-Item -LiteralPath $shortcut -Force -ErrorAction SilentlyContinue
}
if ($KeepDiagnostics -and (Test-Path (Join-Path $connectorHome 'logs'))) {
  $destination=Join-Path ([Environment]::GetFolderPath('Desktop')) ("LexRadar-Bot-Logs-{0:yyyyMMdd-HHmmss}" -f (Get-Date))
  Copy-Item (Join-Path $connectorHome 'logs') $destination -Recurse
}
Remove-Item -LiteralPath $expected -Recurse -Force
Write-Host 'Conector removido. O LexRadar e os dados dele nao foram alterados.'
