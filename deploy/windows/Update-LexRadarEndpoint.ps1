[CmdletBinding()]
param(
  [Parameter(Mandatory=$true)][string]$NewOrigin,
  [switch]$Apply,
  [switch]$RestartConnector,
  [ValidateRange(5,60)][int]$TimeoutSeconds = 15
)

# Run in the Windows account that activated the connector. The default only
# describes the change; it does not decrypt credentials, connect or stop jobs.
# Example: .\Update-LexRadarEndpoint.ps1 -NewOrigin https://bot.example.com
# Apply only after restoring the original activation registry on the new VPS:
# .\Update-LexRadarEndpoint.ps1 -NewOrigin https://bot.example.com -Apply -RestartConnector
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Common.ps1')

function Assert-EndpointOrigin([string]$Value) {
  $origin = Assert-ConnectorHttpsOrigin $Value
  $uri = [Uri]$origin
  $hostname = $uri.DnsSafeHost.ToLowerInvariant()
  if ($uri.HostNameType -ne [UriHostNameType]::Dns -or $hostname.Length -gt 253 -or -not $hostname.Contains('.') -or $hostname -match '(^|\.)(localhost|local|internal|invalid|test|example)$') {
    throw 'Informe o hostname HTTPS publico da nova VPS; nomes locais e enderecos IP nao sao aceitos.'
  }
  foreach ($label in $hostname.Split('.')) {
    if ($label -notmatch '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$') { throw 'Hostname publico invalido.' }
  }
  $origin
}

function Assert-EndpointPath([string]$Path,[switch]$Directory) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
  if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $item.PSIsContainer -ne [bool]$Directory) { throw 'A configuracao do conector deve usar arquivos e diretorios regulares.' }
  $owner = $item.GetAccessControl([Security.AccessControl.AccessControlSections]::Owner).GetOwner([Security.Principal.SecurityIdentifier])
  if ($owner -ne [Security.Principal.WindowsIdentity]::GetCurrent().User) { throw 'Execute a ferramenta na mesma conta Windows que ativou este conector.' }
}

function Get-EndpointProcessState {
  $verified = @()
  $pidFile = Join-Path (Get-ConnectorHome) 'pids.json'
  if (Test-Path -LiteralPath $pidFile -PathType Leaf) {
    Assert-EndpointPath $pidFile
    try { $records = Get-Content -LiteralPath $pidFile -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw 'O registro de processos esta invalido. Feche o conector antes da migracao.' }
    foreach ($record in $records.PSObject.Properties) {
      $process = Get-VerifiedConnectorProcess $record.Value
      if ($process) { $verified += $process }
    }
  }
  $knownIds = @($verified | ForEach-Object { $_.ProcessId })
  $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
  $untracked = @(Get-CimInstance Win32_Process -Filter "Name = 'node.exe' OR Name = 'powershell.exe'" -ErrorAction Stop | Where-Object {
    $_.ProcessId -notin $knownIds -and (Test-LegacyConnectorProcess $_ $sessionId)
  })
  @{ Running = ($verified.Count -gt 0 -or $untracked.Count -gt 0); Untracked = ($untracked.Count -gt 0) }
}

function Test-EndpointActivation([string]$Origin,[int]$Timeout) {
  if ($env:NODE_TLS_REJECT_UNAUTHORIZED -eq '0' -or $null -ne [Net.ServicePointManager]::ServerCertificateValidationCallback) { throw 'A verificacao de certificados TLS deve estar habilitada.' }
  $token = $null
  $oldProtocols = [Net.ServicePointManager]::SecurityProtocol
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try { $health = Invoke-RestMethod -Uri "$Origin/health" -Method Get -TimeoutSec $Timeout -MaximumRedirection 0 }
    catch { throw 'A nova origem nao respondeu por HTTPS valido. Nenhuma configuracao foi alterada.' }
    if (-not $health -or -not ($health.PSObject.Properties.Name -contains 'ok') -or $health.ok -ne $true -or -not ($health.PSObject.Properties.Name -contains 'service') -or $health.service -ne 'lexradar-whatsapp-bot') { throw 'A nova origem nao confirmou o servico LexRadar Bot.' }
    try { $token = Unprotect-ConnectorSecret 'admin-token' }
    catch { throw 'Nao foi possivel abrir a ativacao nesta conta Windows. Nenhuma configuracao foi alterada.' }
    if ($token -cnotmatch '^[A-Za-z0-9_-]{43}$') { throw 'A credencial de ativacao instalada nao foi reconhecida.' }
    try { $status = Invoke-RestMethod -Uri "$Origin/api/status" -Method Get -Headers @{Authorization="Bearer $token"} -TimeoutSec $Timeout -MaximumRedirection 0 }
    catch { throw 'A nova VPS nao aceitou a ativacao existente. Confira a restauracao do registro de ativacoes antes de migrar este computador.' }
    foreach ($field in @('dispatchEnabled','leads','instances','campaigns')) {
      if (-not $status -or -not ($status.PSObject.Properties.Name -contains $field)) { throw 'A nova VPS retornou uma confirmacao invalida. Nenhuma configuracao foi alterada.' }
    }
  } finally {
    $token = $null
    [Net.ServicePointManager]::SecurityProtocol = $oldProtocols
  }
}

function Write-EndpointConfig([string]$Path,[byte[]]$Bytes) {
  $temporary = Join-Path ([IO.Path]::GetDirectoryName($Path)) ('.endpoint-' + [Guid]::NewGuid().ToString('N') + '.tmp')
  try {
    $handle = [IO.File]::Open($temporary,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $handle.Write($Bytes,0,$Bytes.Length); $handle.Flush($true) }
    finally { $handle.Dispose() }
    Protect-ConnectorSecretPath $temporary
    [IO.File]::Replace($temporary,$Path,[NullString]::Value)
  } finally {
    if (Test-Path -LiteralPath $temporary -PathType Leaf) { Remove-Item -LiteralPath $temporary -Force }
  }
}

function Start-EndpointConnector([string]$Launcher) {
  $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $Launcher + '" -Mode Worker'
  $null = Start-Process (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -PassThru
}

$targetOrigin = Assert-EndpointOrigin $NewOrigin
$connectorHome = Get-ConnectorHome
$configFile = Get-ConnectorConfigPath
Assert-EndpointPath $connectorHome -Directory
Assert-EndpointPath $configFile
$originalBytes = [IO.File]::ReadAllBytes($configFile)
$originalHash = (Get-FileHash -LiteralPath $configFile -Algorithm SHA256).Hash
try { $configuration = Read-ConnectorConfig }
catch { throw 'A configuracao instalada nao pode ser lida. Nenhum arquivo foi alterado.' }
foreach ($field in @('version','transport','upstreamUrl','installationId')) {
  if (-not ($configuration.PSObject.Properties.Name -contains $field)) { throw 'Conector HTTPS beta.5 ou beta.6 ativado nao encontrado nesta conta.' }
}
if ($configuration.transport -ne 'https' -or $configuration.version -notin @('1.0.0-beta.5','1.0.0-beta.6') -or $configuration.installationId -notmatch '^[A-Za-z0-9_-]{16,128}$') { throw 'Esta ferramenta atende somente conectores HTTPS beta.5 ou beta.6 ja ativados.' }
$oldOrigin = Assert-EndpointOrigin $configuration.upstreamUrl
$secretDirectory = Join-Path $connectorHome 'secrets'
Assert-EndpointPath $secretDirectory -Directory
$secretHashes = @{}
foreach ($name in @('admin-token','bridge-token')) {
  $file = Join-Path $secretDirectory "$name.dat"
  Assert-EndpointPath $file
  # Hash the encrypted bytes only; the bridge credential is never decrypted.
  $secretHashes[$name] = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
}
$processState = Get-EndpointProcessState
$sameOrigin = $oldOrigin -eq $targetOrigin
if (-not $Apply) {
  [pscustomobject]@{ Mode='Plan'; InstalledVersion=$configuration.version; CurrentOrigin=$oldOrigin; NewOrigin=$targetOrigin; ChangeRequired=(-not $sameOrigin); ConnectorRunning=$processState.Running; UntrackedProcesses=$processState.Untracked; RestartRequested=[bool]$RestartConnector; ConfigFieldsToChange=@('upstreamUrl'); ActivationPreserved=$true; CredentialsDecrypted=$false; NetworkRequests=0 }
  return
}
if ($sameOrigin) { [pscustomobject]@{ Mode='Apply'; Status='AlreadyConfigured'; Changed=$false }; return }
if ($processState.Untracked) { throw 'Existem processos antigos sem identificacao verificavel. Feche o conector antes de aplicar a migracao.' }
if ($processState.Running -and -not $RestartConnector) { throw 'O conector esta em execucao. Use -RestartConnector para autorizar sua parada e reinicio, ou feche-o antes de aplicar.' }
$launcher = Join-Path $connectorHome 'scripts\Start-LexRadarConnector.ps1'
if ($RestartConnector) { Assert-EndpointPath $launcher }

# Validate the exact new origin and the existing activation before stopping jobs
# or writing anything. Redirects and TLS bypass are deliberately refused.
Test-EndpointActivation $targetOrigin $TimeoutSeconds
if ((Get-FileHash -LiteralPath $configFile -Algorithm SHA256).Hash -ne $originalHash) { throw 'A configuracao mudou durante a conferencia. Execute novamente a simulacao.' }
foreach ($name in $secretHashes.Keys) {
  if ((Get-FileHash -LiteralPath (Join-Path $secretDirectory "$name.dat") -Algorithm SHA256).Hash -ne $secretHashes[$name]) { throw 'A ativacao mudou durante a conferencia. Nenhuma configuracao foi alterada.' }
}

$backupDirectory = Join-Path $connectorHome 'endpoint-backups'
if (-not (Test-Path -LiteralPath $backupDirectory)) { $null = New-Item -ItemType Directory -Path $backupDirectory }
Assert-EndpointPath $backupDirectory -Directory
Protect-ConnectorSecretPath $backupDirectory -Directory
$backupName = 'config-' + [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ') + '-' + [Guid]::NewGuid().ToString('N') + '.json'
$backupFile = Join-Path $backupDirectory $backupName
[IO.File]::WriteAllBytes($backupFile,$originalBytes)
Protect-ConnectorSecretPath $backupFile
$stopped = $false
$changed = $false
$workerMutex = $null
$ownsWorkerMutex = $false
try {
  if ($processState.Running) { Stop-ConnectorProcesses; $stopped=$true }
  $remaining = Get-EndpointProcessState
  if ($remaining.Running) { throw 'O conector ainda esta em uso. A origem nao foi alterada.' }
  $workerMutex = [Threading.Mutex]::new($false,'Local\LexRadarBotConnector')
  try { $ownsWorkerMutex = $workerMutex.WaitOne(0) }
  catch [Threading.AbandonedMutexException] { $ownsWorkerMutex = $true }
  if (-not $ownsWorkerMutex) { throw 'O conector foi reiniciado durante a migracao. Execute novamente depois de fecha-lo.' }
  if ((Get-FileHash -LiteralPath $configFile -Algorithm SHA256).Hash -ne $originalHash) { throw 'A configuracao mudou antes da gravacao. Nenhuma origem foi substituida.' }
  $configuration.upstreamUrl = $targetOrigin
  $json = $configuration | ConvertTo-Json -Depth 50
  $encoding = [Text.UTF8Encoding]::new($false)
  Write-EndpointConfig $configFile ($encoding.GetBytes($json + [Environment]::NewLine))
  $changed = $true
  $written = Read-ConnectorConfig
  if (($written | ConvertTo-Json -Depth 50 -Compress) -cne ($configuration | ConvertTo-Json -Depth 50 -Compress)) { throw 'A verificacao da configuracao gravada falhou.' }
  foreach ($name in $secretHashes.Keys) {
    if ((Get-FileHash -LiteralPath (Join-Path $secretDirectory "$name.dat") -Algorithm SHA256).Hash -ne $secretHashes[$name]) { throw 'As credenciais foram alteradas durante a migracao; confira a instalacao antes de continuar.' }
  }
  $workerMutex.ReleaseMutex(); $ownsWorkerMutex=$false
  if ($RestartConnector) { Start-EndpointConnector $launcher }
  [pscustomobject]@{ Mode='Apply'; Status='EndpointUpdated'; Changed=$true; NewOrigin=$targetOrigin; ActivationPreserved=$true; EncryptedCredentialsUnchanged=$true; Backup=('endpoint-backups\' + $backupName); RestartLaunched=[bool]$RestartConnector; SyncVerified=$false; NextStep='Abra LexRadar Bot e confira a sincronizacao. Esta ferramenta nao habilita envios.' }
} catch {
  if ($changed) { Write-EndpointConfig $configFile $originalBytes }
  if ($ownsWorkerMutex) { $workerMutex.ReleaseMutex(); $ownsWorkerMutex=$false }
  if ($stopped -and $RestartConnector) {
    try { Start-EndpointConnector $launcher }
    catch { throw 'A configuracao anterior foi preservada, mas o conector precisa ser aberto manualmente. Use o backup privado se necessario.' }
  }
  throw
} finally {
  if ($ownsWorkerMutex) { $workerMutex.ReleaseMutex() }
  if ($workerMutex) { $workerMutex.Dispose() }
}
