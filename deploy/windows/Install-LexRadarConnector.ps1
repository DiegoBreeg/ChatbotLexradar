[CmdletBinding()]
param(
  [ValidatePattern('^[A-Za-z0-9.-]*$')][string]$VpsHost,
  [ValidatePattern('^[a-z_][a-z0-9_-]{0,31}$')][string]$VpsUser,
  [string]$IdentityFile,
  [string]$KnownHostsFile,
  [int]$TunnelPort = 3199,
  [int]$PanelPort = 3100,
  [int]$RemotePort = 3100,
  [int]$SyncIntervalSeconds = 30
)

$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')
$bootstrapFile=Join-Path $PSScriptRoot 'connector-bootstrap.json'
$httpsMode=Test-Path -LiteralPath $bootstrapFile -PathType Leaf
foreach ($port in @($TunnelPort,$PanelPort,$RemotePort)) { if ($port -lt 1 -or $port -gt 65535) { throw 'Porta invalida.' } }
if ($SyncIntervalSeconds -lt 10 -or $SyncIntervalSeconds -gt 3600) { throw 'Intervalo deve ficar entre 10 e 3600 segundos.' }
$packageRoot=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
if (-not (Test-Path (Join-Path $packageRoot 'src\bridge.js'))) { $packageRoot=(Resolve-Path -LiteralPath $PSScriptRoot).Path }
$scriptSource=Join-Path $packageRoot 'deploy\windows'
if (-not (Test-Path $scriptSource)) { $scriptSource=$PSScriptRoot }
# Validate local prerequisites before consuming a one-time activation code.
foreach ($required in @('src\bridge.js','client\connector-proxy.js','package.json')) {
  if (-not (Test-Path -LiteralPath (Join-Path $packageRoot $required) -PathType Leaf)) { throw "Pacote incompleto: $required. Extraia novamente o ZIP completo." }
}
foreach ($required in @('Common.ps1','Start-LexRadarConnector.ps1','Test-LexRadarConnector.ps1','Uninstall-LexRadarConnector.ps1')) {
  if (-not (Test-Path -LiteralPath (Join-Path $scriptSource $required) -PathType Leaf)) { throw "Pacote incompleto: $required." }
}
$bundledNode=Join-Path $packageRoot 'runtime\node.exe'
$node=if(Test-Path -LiteralPath $bundledNode -PathType Leaf){$bundledNode}else{Get-NodeExecutable}
$runtimeVersion=(& $node --version)
if ($LASTEXITCODE -ne 0 -or $runtimeVersion -notmatch '^v(\d+)\.' -or [int]$Matches[1] -lt 20) { throw 'Runtime Node.js 20 ou superior e necessario.' }
foreach ($command in @('New-ScheduledTaskAction','New-ScheduledTaskTrigger','New-ScheduledTaskSettingsSet','Register-ScheduledTask')) { $null=Get-Command $command -ErrorAction Stop }
$reuseActivation=$false
if ($httpsMode) {
  $bootstrap=Get-Content -LiteralPath $bootstrapFile -Raw | ConvertFrom-Json
  $upstreamUrl=Assert-ConnectorHttpsOrigin $bootstrap.activationUrl
  if (Test-Path -LiteralPath (Get-ConnectorConfigPath) -PathType Leaf) {
    $existing=Read-ConnectorConfig
    if (($existing.PSObject.Properties.Name -contains 'transport') -and $existing.transport -eq 'https' -and (Assert-ConnectorHttpsOrigin $existing.upstreamUrl) -eq $upstreamUrl) {
      $adminToken=ConvertTo-SecureString (Unprotect-ConnectorSecret 'admin-token') -AsPlainText -Force
      $bridgeToken=ConvertTo-SecureString (Unprotect-ConnectorSecret 'bridge-token') -AsPlainText -Force
      $installationId=$existing.installationId
      if (-not $PSBoundParameters.ContainsKey('PanelPort')) { $PanelPort=[int]$existing.panelPort }
      if (-not $PSBoundParameters.ContainsKey('SyncIntervalSeconds')) { $SyncIntervalSeconds=[int]($existing.syncIntervalMs/1000) }
      $reuseActivation=$true
      Write-Host 'Ativacao existente preservada. Atualizando os arquivos do conector.'
    } else { throw 'Este computador ja possui outra configuracao. Solicite a migracao ao suporte antes de instalar.' }
  }
  if (-not $reuseActivation) {
  $installationId=[Guid]::NewGuid().ToString()
  $code=Read-Host -AsSecureString 'Codigo de ativacao fornecido pelo suporte'
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($code)
  try {
    $body=@{code=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer);installationId=$installationId} | ConvertTo-Json
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    try { $activation=Invoke-RestMethod -Uri "$upstreamUrl/connector/activate" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 30 -MaximumRedirection 0 }
    catch { throw 'Ativacao recusada ou servidor indisponivel. Solicite um novo codigo ao suporte antes de repetir a instalacao.' }
  } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer); $body=$null; $code=$null }
  if ($activation.installationId -ne $installationId -or $activation.adminToken -isnot [string] -or $activation.bridgeToken -isnot [string] -or $activation.adminToken -cnotmatch '^[A-Za-z0-9_-]{43}$' -or $activation.bridgeToken -cnotmatch '^[A-Za-z0-9_-]{43}$') { throw 'Resposta de ativacao invalida.' }
  }
} else {
if (-not $VpsHost) { $VpsHost=Read-Host 'Endereco da VPS fornecido pelo suporte' }
if (-not $VpsUser) { $VpsUser=Read-Host 'Usuario SSH restrito fornecido pelo suporte' }
if (-not $IdentityFile) { $IdentityFile=Read-Host 'Caminho da chave SSH dedicada' }
if (-not $KnownHostsFile) { $KnownHostsFile=Read-Host 'Caminho do arquivo known_hosts assinado pelo suporte' }
if ($VpsUser -eq 'root') { throw 'Use uma conta SSH restrita e dedicada; root nao e permitido.' }
if ($TunnelPort -eq $PanelPort) { throw 'A porta do tunel e a porta do painel devem ser diferentes.' }
foreach ($port in @($TunnelPort,$PanelPort,$RemotePort)) { if ($port -lt 1 -or $port -gt 65535) { throw 'Porta invalida.' } }
if ($SyncIntervalSeconds -lt 10 -or $SyncIntervalSeconds -gt 3600) { throw 'Intervalo deve ficar entre 10 e 3600 segundos.' }
$identitySource=(Resolve-Path -LiteralPath $IdentityFile).Path
$knownHostsSource=(Resolve-Path -LiteralPath $KnownHostsFile).Path
}

$connectorHome=Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector'
$app=Join-Path $connectorHome 'app'; $scripts=Join-Path $connectorHome 'scripts'; $secrets=Join-Path $connectorHome 'secrets'
Stop-ConnectorForUpgrade
New-Item -ItemType Directory -Path $app,$scripts,$secrets,(Join-Path $connectorHome 'logs') -Force | Out-Null
Protect-ConnectorSecretPath $secrets -Directory
Get-ChildItem -LiteralPath $secrets -File | ForEach-Object {
  Protect-ConnectorSecretPath $_.FullName
}
Copy-Item (Join-Path $packageRoot 'src') $app -Recurse -Force
Copy-Item (Join-Path $packageRoot 'client') $app -Recurse -Force
Copy-Item (Join-Path $packageRoot 'package.json') $app -Force
Copy-Item (Join-Path $scriptSource 'Common.ps1') $scripts -Force
Copy-Item (Join-Path $scriptSource 'Start-LexRadarConnector.ps1') $scripts -Force
Copy-Item (Join-Path $scriptSource 'Test-LexRadarConnector.ps1') $scripts -Force
Copy-Item (Join-Path $scriptSource 'Uninstall-LexRadarConnector.ps1') $scripts -Force
if (Test-Path (Join-Path $packageRoot 'runtime\node.exe')) { Copy-Item (Join-Path $packageRoot 'runtime') $connectorHome -Recurse -Force }

$identityTarget=Join-Path $secrets 'connector-key'
$knownHostsTarget=Join-Path $secrets 'known_hosts'
if (-not $httpsMode) {
Copy-Item $identitySource $identityTarget -Force
Copy-Item $knownHostsSource $knownHostsTarget -Force
$windowsIdentity=[Security.Principal.WindowsIdentity]::GetCurrent().Name
& icacls.exe $secrets /inheritance:r /grant:r "${windowsIdentity}:(OI)(CI)F" | Out-Null

Write-Host 'Cole o token administrativo fornecido pelo responsavel pela VPS.'
$adminToken=Read-Host -AsSecureString
Write-Host 'Cole o token exclusivo da ponte de importacao.'
$bridgeToken=Read-Host -AsSecureString
} elseif (-not $reuseActivation) {
  $adminToken=ConvertTo-SecureString $activation.adminToken -AsPlainText -Force
  $bridgeToken=ConvertTo-SecureString $activation.bridgeToken -AsPlainText -Force
  $activation=$null
}
if ($adminToken.Length -lt 16 -or $bridgeToken.Length -lt 16) { throw 'Os tokens fornecidos sao invalidos ou muito curtos.' }
$adminToken | ConvertFrom-SecureString | Set-Content (Join-Path $secrets 'admin-token.dat')
$bridgeToken | ConvertFrom-SecureString | Set-Content (Join-Path $secrets 'bridge-token.dat')

$version='development'
if (Test-Path (Join-Path $packageRoot 'VERSION')) { $version=(Get-Content (Join-Path $packageRoot 'VERSION') -Raw).Trim() }
$configuration=@{
  version=$version; vpsHost=$VpsHost; vpsUser=$VpsUser; identityFile=$identityTarget; knownHostsFile=$knownHostsTarget
  tunnelPort=$TunnelPort; panelPort=$PanelPort; remotePort=$RemotePort; syncIntervalMs=($SyncIntervalSeconds*1000)
}
if ($httpsMode) { $configuration=@{version=$version;transport='https';upstreamUrl=$upstreamUrl;installationId=$installationId;panelPort=$PanelPort;syncIntervalMs=($SyncIntervalSeconds*1000)} }
$configuration | ConvertTo-Json | Set-Content (Join-Path $connectorHome 'config.json') -Encoding UTF8

$launcher=Join-Path $scripts 'Start-LexRadarConnector.ps1'
$shell=New-Object -ComObject WScript.Shell
foreach ($shortcutPath in @((Join-Path ([Environment]::GetFolderPath('Desktop')) 'LexRadar Bot.lnk'),(Join-Path ([Environment]::GetFolderPath('Programs')) 'LexRadar Bot.lnk'))) {
  $shortcut=$shell.CreateShortcut($shortcutPath); $shortcut.TargetPath='powershell.exe'
  $shortcut.Arguments="-NoProfile -ExecutionPolicy Bypass -File `"$launcher`" -Mode Open"
  $shortcut.WorkingDirectory=$connectorHome; $shortcut.Save()
}

$taskName='LexRadar Bot Connector'
$arguments="-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$launcher`" -Mode Worker"
$action=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
$trigger=New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings=New-ScheduledTaskSettingsSet -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable
$startupShortcut=Join-Path ([Environment]::GetFolderPath('Startup')) 'LexRadar Bot Connector.lnk'
try {
  Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Description 'Conector local seguro do LexRadar Bot' -Force | Out-Null
  Remove-Item -LiteralPath $startupShortcut -Force -ErrorAction SilentlyContinue
} catch {
  $shortcut=$shell.CreateShortcut($startupShortcut)
  $shortcut.TargetPath='powershell.exe'
  $shortcut.Arguments=$arguments
  $shortcut.WorkingDirectory=$connectorHome
  $shortcut.WindowStyle=7
  $shortcut.Save()
}
Write-Host 'Inicializacao automatica configurada.'

Write-Host 'Instalacao concluida. Execute o atalho LexRadar Bot.'
