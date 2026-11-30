Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ConnectorHome { Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector' }
function Assert-ConnectorHttpsOrigin([string]$Value) {
  $uri=$null
  if (-not [Uri]::TryCreate($Value,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or -not $uri.Host -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or $uri.AbsolutePath -ne '/' -or $Value.Contains('?') -or $Value.Contains('#')) { throw 'O endereco publico deve ser uma origem HTTPS sem credenciais ou caminhos.' }
  $uri.GetLeftPart([UriPartial]::Authority)
}
function Test-ConnectorAuthenticatedConnection([string]$UpstreamUrl,[string]$AdminToken) {
  try {
    $null=Invoke-RestMethod -Uri "$UpstreamUrl/api/status" -Headers @{Authorization="Bearer $AdminToken"} -TimeoutSec 5 -MaximumRedirection 0
    return $true
  } catch { return $false }
}
function Show-ConnectorStartupError {
  $message='Nao foi possivel abrir o LexRadar Bot. Execute Diagnostico.cmd na pasta do instalador e envie o relatorio ao suporte.'
  try {
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($message,'LexRadar Bot',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Error)
  } catch { Write-Host $message }
}
function Get-ConnectorConfigPath { Join-Path (Get-ConnectorHome) 'config.json' }

function Protect-ConnectorSecretPath([string]$Path,[switch]$Directory) {
  $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
  $item=if($Directory){[IO.DirectoryInfo]::new($Path)}else{[IO.FileInfo]::new($Path)}
  $owner=$item.GetAccessControl([Security.AccessControl.AccessControlSections]::Owner).GetOwner([Security.Principal.SecurityIdentifier])
  if ($owner -ne $identity.User) { throw 'A pasta de credenciais pertence a outro usuario. Solicite ao suporte a migracao para a conta Windows correta.' }
  # Read and modify only the DACL. Never request owner/SACL writes or privileges.
  $acl=$item.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
  $acl.SetAccessRuleProtection($true,$false)
  foreach ($rule in @($acl.Access)) { $acl.RemoveAccessRuleSpecific($rule) }
  if ($Directory) {
    $rule=[Security.AccessControl.FileSystemAccessRule]::new($identity.User,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
  } else {
    $rule=[Security.AccessControl.FileSystemAccessRule]::new($identity.User,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow)
  }
  $acl.AddAccessRule($rule)
  $item.SetAccessControl($acl)
}

function Read-ConnectorConfig {
  $file = Get-ConnectorConfigPath
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw 'Conector nao configurado. Execute Instalar.cmd.' }
  Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Unprotect-ConnectorSecret([string]$Name) {
  $file = Join-Path (Join-Path (Get-ConnectorHome) 'secrets') "$Name.dat"
  if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Credencial $Name nao encontrada. Reinstale o conector." }
  $secure = (Get-Content -LiteralPath $file -Raw).Trim() | ConvertTo-SecureString
  $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
  finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}

function Get-NodeExecutable {
  $bundled = Join-Path (Get-ConnectorHome) 'runtime\node.exe'
  if (Test-Path -LiteralPath $bundled -PathType Leaf) { return $bundled }
  $command = Get-Command node.exe -ErrorAction SilentlyContinue
  if (-not $command) { throw 'Runtime Node.js nao encontrado. Reinstale usando o pacote completo do conector.' }
  $major = [int]((& $command.Source --version).TrimStart('v').Split('.')[0])
  if ($major -lt 20) { throw 'Node.js 20 ou superior e necessario.' }
  $command.Source
}

function Write-ConnectorStatus([hashtable]$Values) {
  $connectorHome = Get-ConnectorHome
  $file = Join-Path $connectorHome 'status.json'
  $current = @{}
  if (Test-Path -LiteralPath $file) {
    try { (Get-Content $file -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $current[$_.Name] = $_.Value } } catch {}
  }
  foreach ($entry in $Values.GetEnumerator()) { $current[$entry.Key] = $entry.Value }
  $temporary = "$file.tmp"
  $current | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $temporary -Encoding UTF8
  Move-Item -LiteralPath $temporary -Destination $file -Force
}

function Get-ConnectorProcessRecord([int]$ProcessId,[string]$Role) {
  $process=Get-CimInstance Win32_Process -Filter "ProcessId = $ProcessId" -ErrorAction SilentlyContinue
  if (-not $process) { throw "Componente $Role encerrou antes de ser registrado." }
  @{ id=$ProcessId; role=$Role; createdUtc=$process.CreationDate.ToUniversalTime().ToString('o'); executablePath=$process.ExecutablePath }
}

function Get-VerifiedConnectorProcess($Record) {
  try {
    if (-not $Record -or $Record.id -notmatch '^\d+$' -or [int64]$Record.id -le 0) { return $null }
    $process=Get-CimInstance Win32_Process -Filter "ProcessId = $([int]$Record.id)" -ErrorAction SilentlyContinue
    if (-not $process -or $process.CreationDate.ToUniversalTime().ToString('o') -ne $Record.createdUtc -or $process.ExecutablePath -ne $Record.executablePath) { return $null }
    $connectorHome=Get-ConnectorHome
    switch ($Record.role) {
      'worker' { $executable=Join-Path $PSHOME 'powershell.exe'; $script=Join-Path $connectorHome 'scripts\Start-LexRadarConnector.ps1' }
      'bridge' { $executable=Get-NodeExecutable; $script=Join-Path $connectorHome 'app\src\bridge.js' }
      'proxy' { $executable=Get-NodeExecutable; $script=Join-Path $connectorHome 'app\client\connector-proxy.js' }
      'ssh' {
        $command=Get-Command ssh.exe -ErrorAction SilentlyContinue
        if (-not $command) { return $null }
        $executable=$command.Source; $script=Join-Path $connectorHome 'secrets\connector-key'
      }
      default { return $null }
    }
    if ([IO.Path]::GetFullPath($process.ExecutablePath) -ne [IO.Path]::GetFullPath($executable)) { return $null }
    $pattern='(?:^|[\s"''])'+[regex]::Escape($script)+'(?:$|[\s"''])'
    if ($process.CommandLine -notmatch $pattern) { return $null }
    if ($Record.role -eq 'worker' -and $process.CommandLine -notmatch '(?i)-Mode\s+Worker(?:\s|$)') { return $null }
    $process
  } catch { return $null }
}

function Get-ConnectorWorkerProcess {
  $file=Join-Path (Get-ConnectorHome) 'pids.json'
  try {
    $records=Get-Content -LiteralPath $file -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json
    if ($records.PSObject.Properties.Name -notcontains 'worker' -or $records.worker.role -ne 'worker') { return $null }
    Get-VerifiedConnectorProcess $records.worker
  } catch { return $null }
}

function Write-ConnectorProcessRecords([hashtable]$Records) {
  $file=Join-Path (Get-ConnectorHome) 'pids.json'
  $Records | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$file.tmp" -Encoding UTF8
  Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
}

function Stop-ConnectorProcesses {
  $file = Join-Path (Get-ConnectorHome) 'pids.json'
  if (-not (Test-Path -LiteralPath $file)) { return }
  try { $records = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json } catch { return }
  $worker=$null
  if ($records.PSObject.Properties.Name -contains 'worker') { $worker=$records.worker }
  $stopFile=Join-Path (Get-ConnectorHome) 'stop-request'
  if (Get-VerifiedConnectorProcess $worker) {
    New-Item -ItemType File -Path $stopFile -Force | Out-Null
    foreach ($attempt in 1..30) {
      if (-not (Get-VerifiedConnectorProcess $worker)) { break }
      Start-Sleep -Milliseconds 500
    }
  }
  foreach ($role in @('bridge','proxy','ssh','worker')) {
    if ($records.PSObject.Properties.Name -notcontains $role) { continue }
    $process=Get-VerifiedConnectorProcess $records.$role
    if ($process) { Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue }
  }
  # Numeric records from older packages are deliberately not trusted for PID reuse.
  Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $stopFile -Force -ErrorAction SilentlyContinue
}

function Test-LegacyConnectorProcess($Process,[int]$SessionId) {
  if (-not $Process -or $Process.SessionId -ne $SessionId -or -not $Process.ExecutablePath) { return $false }
  $connectorHome=Get-ConnectorHome
  $bundled=Join-Path $connectorHome 'runtime\node.exe'
  if ($Process.ExecutablePath -eq $bundled) {
    foreach ($script in @('src\bridge.js','client\connector-proxy.js')) {
      $absolute=Join-Path (Join-Path $connectorHome 'app') $script
      $relativePattern=[regex]::Escape($script).Replace('\\','[\\/]')
      $argument='(?:"'+[regex]::Escape($absolute)+'"|'+[regex]::Escape($absolute)+'|"?'+$relativePattern+'"?)'
      if ($Process.CommandLine -match ('^"?'+[regex]::Escape($bundled)+'"?\s+'+$argument+'\s*$')) { return $true }
    }
  }
  $powershell=Join-Path $PSHOME 'powershell.exe'
  $launcher=Join-Path $connectorHome 'scripts\Start-LexRadarConnector.ps1'
  if ($Process.ExecutablePath -eq $powershell -and $Process.CommandLine -notmatch '(?i)-(Command|EncodedCommand)\b' -and $Process.CommandLine -match ('(?i)-File\s+(?:"'+[regex]::Escape($launcher)+'"|'+[regex]::Escape($launcher)+')\s+-Mode\s+Worker\s*$')) { return $true }
  return $false
}

function Stop-ConnectorForUpgrade {
  Stop-ConnectorProcesses
  $sessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId
  $candidates=@(Get-CimInstance Win32_Process -Filter "Name = 'node.exe' OR Name = 'powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { Test-LegacyConnectorProcess $_ $sessionId })
  foreach ($candidate in $candidates | Where-Object { $_.Name -eq 'node.exe' }) {
    $current=Get-CimInstance Win32_Process -Filter "ProcessId = $($candidate.ProcessId)" -ErrorAction SilentlyContinue
    if ($current -and $current.CreationDate -eq $candidate.CreationDate -and (Test-LegacyConnectorProcess $current $sessionId)) { Stop-Process -Id $current.ProcessId -Force -ErrorAction Stop }
  }
  foreach ($candidate in $candidates | Where-Object { $_.Name -eq 'powershell.exe' }) {
    foreach ($attempt in 1..10) {
      $current=Get-CimInstance Win32_Process -Filter "ProcessId = $($candidate.ProcessId)" -ErrorAction SilentlyContinue
      if (-not $current -or $current.CreationDate -ne $candidate.CreationDate) { break }
      Start-Sleep -Milliseconds 500
    }
    if ($current -and $current.CreationDate -eq $candidate.CreationDate -and (Test-LegacyConnectorProcess $current $sessionId)) { Stop-Process -Id $current.ProcessId -Force -ErrorAction Stop }
  }
  $remaining=@(Get-CimInstance Win32_Process -Filter "Name = 'node.exe' OR Name = 'powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { Test-LegacyConnectorProcess $_ $sessionId })
  if ($remaining.Count) { throw 'O conector anterior ainda esta em uso. Feche o LexRadar Bot e solicite ao suporte que encerre somente os processos do conector antes de reinstalar.' }
}
