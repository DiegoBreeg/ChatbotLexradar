[CmdletBinding()]
param([ValidateSet('Open','Worker','Stop')][string]$Mode = 'Open')

. (Join-Path $PSScriptRoot 'Common.ps1')
$connectorHome = Get-ConnectorHome

if ($Mode -eq 'Stop') { Stop-ConnectorProcesses; Write-Host 'Conector encerrado.'; exit 0 }

if ($Mode -eq 'Open') {
  try {
  $openConfig=Read-ConnectorConfig
  $panelUrl="http://127.0.0.1:$($openConfig.panelPort)"
  $status = $null
  $openedAt=Get-Date
  try { $status = Invoke-RestMethod "$panelUrl/connector/status" -TimeoutSec 2 } catch {}
  # A proxy can outlive its supervisor after Windows closes a background
  # process. A response from that orphan must not prevent recovery: only the
  # verified worker record proves that somebody is already reconnecting.
  if ((-not $status -or -not $status.ready) -and -not (Get-ConnectorWorkerProcess)) {
    $workerArguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Mode Worker"
    Start-Process powershell.exe -ArgumentList $workerArguments -WindowStyle Hidden
  }
  $timer=[Diagnostics.Stopwatch]::StartNew()
  while ((-not $status -or -not $status.ready) -and $timer.Elapsed.TotalSeconds -lt 125) {
    Start-Sleep -Milliseconds 500
    try { $status = Invoke-RestMethod "$panelUrl/connector/status" -TimeoutSec 2 } catch { $status=$null }
    try {
      $saved=Get-Content -LiteralPath (Join-Path $connectorHome 'status.json') -Raw | ConvertFrom-Json
      if (($saved.PSObject.Properties.Name -contains 'failedAt') -and $saved.failedAt -and [DateTime]$saved.failedAt -ge $openedAt) { break }
    } catch {}
  }
  if (-not $status -or -not $status.ready) { throw 'O conector ainda nao esta conectado. Execute Diagnostico.cmd para verificar o acesso ao servidor.' }
  Start-Process $panelUrl
  exit 0
  } catch {
    Show-ConnectorStartupError
    exit 1
  }
}

$createdNew = $false
$mutex = [Threading.Mutex]::new($true, 'Local\LexRadarBotConnector', [ref]$createdNew)
if (-not $createdNew) { $mutex.Dispose(); exit 0 }

$sshProcess = $bridgeProcess = $proxyProcess = $null
$records=@{}
$failed = $false
$stopRequested=$false
$logDir = Join-Path $connectorHome 'logs'
$stopFile=Join-Path $connectorHome 'stop-request'
try {
Stop-ConnectorProcesses
Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
$records.worker=Get-ConnectorProcessRecord $PID 'worker'
Write-ConnectorProcessRecords $records
Write-ConnectorStatus @{ tunnelConnected=$false; error=$null; failedAt=$null; startedAt=(Get-Date).ToUniversalTime().ToString('o') }
$config = Read-ConnectorConfig
$node = Get-NodeExecutable
$httpsMode=$config.PSObject.Properties.Name -contains 'transport' -and $config.transport -eq 'https'
if ($httpsMode) {
  if ($env:NODE_TLS_REJECT_UNAUTHORIZED -eq '0') { throw 'A verificacao TLS nao pode ser desabilitada no conector.' }
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  $upstreamUrl=Assert-ConnectorHttpsOrigin $config.upstreamUrl
} else {
  $upstreamUrl="http://127.0.0.1:$($config.tunnelPort)"
  $ssh = Get-Command ssh.exe -ErrorAction SilentlyContinue
  if (-not $ssh) { throw 'Cliente OpenSSH do Windows nao encontrado. Instale o recurso OpenSSH Client.' }
  if ($config.vpsUser -eq 'root') { throw 'A conta root nao e aceita no conector do cliente.' }
  if (-not (Test-Path -LiteralPath $config.identityFile -PathType Leaf)) { throw 'Chave SSH dedicada nao encontrada.' }
  if (-not (Test-Path -LiteralPath $config.knownHostsFile -PathType Leaf)) { throw 'Assinatura publica da VPS nao encontrada.' }
}

New-Item -ItemType Directory $logDir -Force | Out-Null
$sshLog = Join-Path $logDir 'ssh.log'; $bridgeLog = Join-Path $logDir 'bridge.log'; $proxyLog = Join-Path $logDir 'proxy.log'
$adminToken = Unprotect-ConnectorSecret 'admin-token'
$bridgeToken = Unprotect-ConnectorSecret 'bridge-token'
if (-not $httpsMode) {
  $quotedIdentity='"{0}"' -f $config.identityFile
  $knownHostsOption='"UserKnownHostsFile={0}"' -f $config.knownHostsFile
  $sshArgs = @('-N','-T','-i',$quotedIdentity,'-o',$knownHostsOption,'-o','BatchMode=yes','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=yes','-o','ExitOnForwardFailure=yes','-o','ServerAliveInterval=30','-o','ServerAliveCountMax=3','-L',"127.0.0.1:$($config.tunnelPort):127.0.0.1:$($config.remotePort)","$($config.vpsUser)@$($config.vpsHost)")
}

  if (-not $httpsMode) {
    $sshProcess = Start-Process $ssh.Source -ArgumentList $sshArgs -PassThru -WindowStyle Hidden -RedirectStandardError $sshLog
    $records.ssh=Get-ConnectorProcessRecord $sshProcess.Id 'ssh'
    Write-ConnectorProcessRecords $records
  }
  $healthy = $false
  foreach ($attempt in 1..20) {
    if (Test-Path -LiteralPath $stopFile) { $stopRequested=$true; break }
    if ($sshProcess -and $sshProcess.HasExited) { throw 'O tunel SSH foi encerrado. Consulte o diagnostico.' }
    if (Test-ConnectorAuthenticatedConnection $upstreamUrl $adminToken) { $healthy=$true; break }
    Start-Sleep -Milliseconds 500
  }
  if ($stopRequested) { return }
  if (-not $healthy) { throw 'A VPS nao respondeu pelo tunel seguro.' }

  $env:BOT_ADMIN_TOKEN = $adminToken
  $env:CONNECTOR_PANEL_PORT = [string]$config.panelPort
  $env:CONNECTOR_UPSTREAM_URL = $upstreamUrl
  $env:CONNECTOR_STATUS_FILE = Join-Path $connectorHome 'status.json'
  $env:CONNECTOR_VERSION = [string]$config.version
  $proxyScript=Join-Path $connectorHome 'app\client\connector-proxy.js'
  $proxyProcess = Start-Process $node -ArgumentList @(('"{0}"' -f $proxyScript)) -WorkingDirectory (Join-Path $connectorHome 'app') -PassThru -WindowStyle Hidden -RedirectStandardOutput $proxyLog -RedirectStandardError (Join-Path $logDir 'proxy-error.log')
  $records.proxy=Get-ConnectorProcessRecord $proxyProcess.Id 'proxy'
  Write-ConnectorProcessRecords $records

  Remove-Item Env:BOT_ADMIN_TOKEN -ErrorAction SilentlyContinue
  $env:BOT_BRIDGE_TOKEN = $bridgeToken
  $env:BOT_REMOTE_URL = $upstreamUrl
  $env:BRIDGE_ALLOW_REMOTE = $(if($httpsMode){'true'}else{'false'})
  $env:BRIDGE_INTERVAL_MS = [string]$config.syncIntervalMs
  $env:LEXRADAR_STATE_PATH = ''
  $bridgeScript=Join-Path $connectorHome 'app\src\bridge.js'
  $bridgeProcess = Start-Process $node -ArgumentList @(('"{0}"' -f $bridgeScript)) -WorkingDirectory (Join-Path $connectorHome 'app') -PassThru -WindowStyle Hidden -RedirectStandardOutput $bridgeLog -RedirectStandardError (Join-Path $logDir 'bridge-error.log')
  $records.bridge=Get-ConnectorProcessRecord $bridgeProcess.Id 'bridge'
  Write-ConnectorProcessRecords $records
  Remove-Item Env:BOT_BRIDGE_TOKEN -ErrorAction SilentlyContinue
  $bridgeToken = $null

  Write-ConnectorStatus @{ tunnelConnected=$true; connectionCheckedAt=(Get-Date).ToUniversalTime().ToString('o'); startedAt=(Get-Date).ToUniversalTime().ToString('o') }
  while (($httpsMode -or -not $sshProcess.HasExited) -and -not $bridgeProcess.HasExited -and -not $proxyProcess.HasExited) {
    Start-Sleep -Seconds 5
    if (Test-Path -LiteralPath $stopFile) { $stopRequested=$true; break }
    $connected=Test-ConnectorAuthenticatedConnection $upstreamUrl $adminToken
    Write-ConnectorStatus @{ tunnelConnected=$connected; connectionCheckedAt=(Get-Date).ToUniversalTime().ToString('o') }
    try {
      $last = Get-Content $bridgeLog -Tail 1 | ConvertFrom-Json
      if ($last.event -eq 'bridge.synced') { Write-ConnectorStatus @{ lexradarDetected=$true; lastSyncAt=(Get-Date).ToUniversalTime().ToString('o'); eligibleCount=[int]$last.eligible } }
    } catch {}
  }
  if (-not $stopRequested) { throw 'Um componente do conector foi encerrado inesperadamente.' }
} catch {
  $failed = $true
  try { Write-ConnectorStatus @{ tunnelConnected=$false; failedAt=(Get-Date).ToUniversalTime().ToString('o'); error='Falha de conexao. Execute o diagnostico.' } } catch {}
  if (Test-Path -LiteralPath $logDir) { $_ | Out-String | Add-Content (Join-Path $logDir 'connector-error.log') }
} finally {
  foreach ($process in @($bridgeProcess,$proxyProcess,$sshProcess)) { if ($process -and -not $process.HasExited) { Stop-Process $process.Id -Force -ErrorAction SilentlyContinue } }
  Remove-Item Env:BOT_ADMIN_TOKEN,Env:BOT_BRIDGE_TOKEN,Env:BRIDGE_ALLOW_REMOTE -ErrorAction SilentlyContinue
  $adminToken=$null
  try { Write-ConnectorStatus @{ tunnelConnected=$false } } catch {}
  Remove-Item -LiteralPath (Join-Path $connectorHome 'pids.json'),$stopFile -Force -ErrorAction SilentlyContinue
  $mutex.ReleaseMutex(); $mutex.Dispose()
}
if ($failed) { exit 1 }
