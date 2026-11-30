# PowerShell 5.1 library. Dot-sourcing defines functions only; no installation,
# network request, prompt or filesystem mutation runs until Invoke is called.

function New-LexRadarProductionError([string]$Code,[string]$Message) {
  $errorObject=[InvalidOperationException]::new($Message)
  $errorObject.Data['SafeMessage']=$Message
  $errorObject.Data['SafeCode']=$Code
  $errorObject
}

function Get-LexRadarProductionContext {
  $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
  [pscustomobject]@{LocalAppData=[IO.Path]::GetFullPath($env:LOCALAPPDATA);CanonicalLocalAppData=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData);Account=$identity.Name;Sid=$identity.User.Value;Elevated=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}
}

function Assert-LexRadarProductionPath([string]$Path,[string]$Sid,[switch]$Directory,[switch]$Tree,[switch]$AllowExistingOwner) {
  try {
  $full=[IO.Path]::GetFullPath($Path)
  $ancestor=$full
  while($ancestor) {
    if(Test-Path -LiteralPath $ancestor) {
      $entry=Get-Item -LiteralPath $ancestor -Force
      if(($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {throw (New-LexRadarProductionError 'unsafe-path' 'O local do conector usa um atalho de pasta nao suportado. Solicite ajuda para preservar a instalacao.')}
    }
    $parent=[IO.Path]::GetDirectoryName($ancestor)
    if($parent -eq $ancestor){break};$ancestor=$parent
  }
  $item=Get-Item -LiteralPath $full -Force -ErrorAction Stop
  if($item.PSIsContainer -ne [bool]$Directory){throw (New-LexRadarProductionError 'unsafe-path' 'A instalacao ou pasta de trabalho nao foi reconhecida.')}
  if(-not $AllowExistingOwner){
    $owner=$item.GetAccessControl([Security.AccessControl.AccessControlSections]::Owner).GetOwner([Security.Principal.SecurityIdentifier]).Value
    if($owner -ne $Sid){throw (New-LexRadarProductionError 'private-owner-mismatch' 'A pasta privada do atualizador nao pertence a esta conta Windows. Abra uma nova tentativa ou solicite ajuda; a instalacao anterior foi preservada.')}
  }
  if($Tree) {
    foreach($child in Get-ChildItem -LiteralPath $full -Force -ErrorAction Stop) {
      if($child.PSIsContainer){Assert-LexRadarProductionPath $child.FullName $Sid -Directory -Tree -AllowExistingOwner:$AllowExistingOwner}
      else {Assert-LexRadarProductionPath $child.FullName $Sid -AllowExistingOwner:$AllowExistingOwner}
    }
  }
  } catch {
    if($_.Exception.Data['SafeMessage']){throw}
    if($AllowExistingOwner){throw (New-LexRadarProductionError 'existing-access-denied' 'O Windows nao permitiu acessar os arquivos existentes do conector. Nada foi apagado. Feche o LexRadar Bot e solicite ajuda se persistir.')}
    throw (New-LexRadarProductionError 'private-path-unavailable' 'A pasta privada do atualizador nao pode ser validada. Abra uma nova tentativa ou solicite ajuda.')
  }
}

function Protect-LexRadarProductionPath([string]$Path,[string]$Sid,[switch]$Directory) {
  Assert-LexRadarProductionPath $Path $Sid -Directory:$Directory
  $item=Get-Item -LiteralPath $Path -Force
  $acl=$item.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
  $acl.SetAccessRuleProtection($true,$false)
  foreach($rule in @($acl.Access)){$null=$acl.RemoveAccessRuleSpecific($rule)}
  $identity=[Security.Principal.SecurityIdentifier]::new($Sid)
  if($Directory){$rule=[Security.AccessControl.FileSystemAccessRule]::new($identity,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)}
  else {$rule=[Security.AccessControl.FileSystemAccessRule]::new($identity,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.AccessControlType]::Allow)}
  $acl.AddAccessRule($rule);$item.SetAccessControl($acl)
}

function New-LexRadarProductionDirectory([string]$Path,[string]$Sid,[switch]$AllowExistingParentOwner) {
  if(-not(Test-Path -LiteralPath $Path)){
    Assert-LexRadarProductionPath ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($Path))) $Sid -Directory -AllowExistingOwner:$AllowExistingParentOwner
    $null=New-Item -ItemType Directory -Path $Path -ErrorAction Stop
  }
  Protect-LexRadarProductionPath $Path $Sid -Directory
}

function Invoke-LexRadarProductionHttp {
  param([string]$Uri,[string]$Method='GET',[hashtable]$Headers=@{},[string]$Body,[string]$OutFile)
  if(-not $Uri.StartsWith('https://srv2131161.hstgr.cloud/',[StringComparison]::Ordinal) -or $env:NODE_TLS_REJECT_UNAUTHORIZED -eq '0' -or $null -ne [Net.ServicePointManager]::ServerCertificateValidationCallback){throw (New-LexRadarProductionError 'tls-required' 'A conexao segura nao pode ser validada. Feche o atualizador e solicite ajuda.')}
  $oldProtocol=[Net.ServicePointManager]::SecurityProtocol
  try {
    [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
    if($OutFile){$null=Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing -Method Get -MaximumRedirection 0 -TimeoutSec 180 -ErrorAction Stop;return}
    $options=@{Uri=$Uri;Method=$Method;Headers=$Headers;MaximumRedirection=0;TimeoutSec=30;ErrorAction='Stop'}
    if($Body){$options.Body=$Body;$options.ContentType='application/json'}
    Invoke-RestMethod @options
  } finally {[Net.ServicePointManager]::SecurityProtocol=$oldProtocol}
}

function Get-LexRadarProductionPackage([string]$WorkDirectory) {
  $zip=Join-Path $WorkDirectory 'connector-beta8.zip'
  try {Invoke-LexRadarProductionHttp -Uri 'https://srv2131161.hstgr.cloud/downloads/LexRadar-Bot-Connector-1.0.0-beta.8.zip' -OutFile $zip}
  catch {throw (New-LexRadarProductionError 'download-failed' 'Nao foi possivel baixar a atualizacao. Confira a internet e tente novamente; o conector antigo nao foi alterado.')}
  if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine 'a3b61eec0f32377f79910f30350b40d4d5b356e2ac652498c39e3d474a9e4100'){throw (New-LexRadarProductionError 'download-hash' 'O arquivo baixado nao corresponde a atualizacao aprovada. O conector antigo nao foi alterado.')}
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $destination=Join-Path $WorkDirectory 'package'
  if(Test-Path -LiteralPath $destination){throw (New-LexRadarProductionError 'work-not-empty' 'Esta tentativa ja possui arquivos. Abra uma nova tentativa no atualizador.')}
  $null=New-Item -ItemType Directory -Path $destination
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try {
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    [long]$total=0
    if($archive.Entries.Count -gt 30000){throw 'Invalid archive size'}
    foreach($entry in $archive.Entries){
      $name=$entry.FullName.Replace('\','/');$parts=$name.TrimEnd('/').Split('/')
      $kind=($entry.ExternalAttributes -shr 16) -band 61440
      if(-not $name -or $name.StartsWith('/') -or $name -match '[:\x00-\x1f<>"|?*]' -or @($parts|Where-Object{$_ -in @('','..','.')}).Count -or $kind -eq 40960 -or (($entry.ExternalAttributes -band 1024) -ne 0) -or -not $seen.Add($name.TrimEnd('/'))){throw 'Unsafe archive member'}
      $total+=$entry.Length
      if($total -gt 536870912 -or $entry.Length -gt 268435456){throw 'Invalid archive size'}
      $target=[IO.Path]::GetFullPath((Join-Path $destination $name.Replace('/','\')))
      if(-not $target.StartsWith($destination+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Archive path escaped destination'}
    }
    foreach($entry in $archive.Entries){
      $target=Join-Path $destination $entry.FullName.Replace('/','\')
      if(-not $entry.Name){$null=[IO.Directory]::CreateDirectory($target);continue}
      $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
      $source=$entry.Open();$output=[IO.File]::Open($target,[IO.FileMode]::CreateNew)
      try{$source.CopyTo($output)}finally{$output.Dispose();$source.Dispose()}
    }
  } catch {throw (New-LexRadarProductionError 'invalid-package' 'O pacote da atualizacao nao pode ser validado. O conector antigo nao foi alterado.')}
  finally {$archive.Dispose()}
  foreach($required in @('VERSION','connector-bootstrap.json','Common.ps1','Install-LexRadarConnector.ps1','Start-LexRadarConnector.ps1','Test-LexRadarConnector.ps1','Uninstall-LexRadarConnector.ps1','runtime\node.exe','runtime\LICENSE','package.json','src\bridge.js','client\connector-proxy.js')){if(-not(Test-Path -LiteralPath (Join-Path $destination $required) -PathType Leaf)){throw (New-LexRadarProductionError 'incomplete-package' 'O pacote de atualizacao esta incompleto. O conector antigo nao foi alterado.')}}
  $bootstrap=Get-Content -LiteralPath (Join-Path $destination 'connector-bootstrap.json') -Raw -Encoding UTF8 | ConvertFrom-Json
  if((Get-Content -LiteralPath (Join-Path $destination 'VERSION') -Raw).Trim() -ne '1.0.0-beta.8' -or $bootstrap.activationUrl -ne 'https://srv2131161.hstgr.cloud'){throw (New-LexRadarProductionError 'wrong-package' 'O pacote nao aponta para a producao aprovada. O conector antigo nao foi alterado.')}
  [pscustomobject]@{PackageRoot=$destination}
}

function Read-LexRadarProductionSecret([string]$Path) {
  $secure=(Get-Content -LiteralPath $Path -Raw).Trim() | ConvertTo-SecureString
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try {[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}
}

function Write-LexRadarProductionSecret([string]$Path,[string]$Value,[string]$Sid) {
  if($Value -cnotmatch '^[A-Za-z0-9_-]{43}$'){throw (New-LexRadarProductionError 'invalid-activation' 'A ativacao recebida nao foi reconhecida. Solicite ajuda antes de repetir o codigo.')}
  $cipher=ConvertTo-SecureString $Value -AsPlainText -Force | ConvertFrom-SecureString
  [IO.File]::WriteAllText($Path,$cipher,[Text.UTF8Encoding]::new($false))
  Protect-LexRadarProductionPath $Path $Sid
}

function Test-LexRadarProductionConnection([string]$Token) {
  if($Token -cnotmatch '^[A-Za-z0-9_-]{43}$'){throw (New-LexRadarProductionError 'invalid-credential' 'A credencial do conector nao foi reconhecida nesta conta Windows.')}
  try {
    $health=Invoke-LexRadarProductionHttp -Uri 'https://srv2131161.hstgr.cloud/health'
    if($health.ok -ne $true -or $health.service -ne 'lexradar-whatsapp-bot'){throw 'Invalid service'}
    $status=Invoke-LexRadarProductionHttp -Uri 'https://srv2131161.hstgr.cloud/api/status' -Headers @{Authorization=('Bearer '+$Token)}
    foreach($field in @('leads','instances','campaigns','dispatchEnabled')){if(-not($status.PSObject.Properties.Name -contains $field)){throw 'Invalid status'}}
  } catch {throw (New-LexRadarProductionError 'connection-failed' 'A nova producao nao confirmou a conexao administrativa. Nenhuma mensagem foi enviada; confira a internet e solicite ajuda se persistir.')}
}

function Stop-LexRadarProductionConnector([string]$PackageRoot,[string]$ConnectorHome) {
  if([IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector')) -ne [IO.Path]::GetFullPath($ConnectorHome)){throw (New-LexRadarProductionError 'wrong-account' 'A conta Windows do conector nao corresponde a esta tentativa.')}
  . (Join-Path $PackageRoot 'Common.ps1')
  Stop-ConnectorForUpgrade
}

function Invoke-LexRadarProductionInstaller([string]$PackageRoot,[string]$ConnectorHome,[int]$PanelPort,[int]$SyncIntervalSeconds) {
  if([IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector')) -ne [IO.Path]::GetFullPath($ConnectorHome)){throw (New-LexRadarProductionError 'wrong-account' 'A conta Windows do conector nao corresponde a esta tentativa.')}
  function Read-Host {throw (New-LexRadarProductionError 'interactive-installer' 'O instalador solicitou uma etapa inesperada. O conector anterior sera preservado; solicite ajuda.')}
  # The approved installer predates this updater. Its positional filesystem
  # arguments must remain literal when an account/path contains square brackets.
  # Wrappers are local to this invocation; packaged/installed files stay intact.
  function Copy-Item {
    [CmdletBinding()]param([Parameter(Position=0)][string[]]$Path,[string[]]$LiteralPath,[Parameter(Position=1)][string]$Destination,[switch]$Recurse,[switch]$Force)
    $options=@{LiteralPath=$(if($PSBoundParameters.ContainsKey('LiteralPath')){$LiteralPath}else{$Path});Destination=$Destination;Recurse=$Recurse;Force=$Force}
    Microsoft.PowerShell.Management\Copy-Item @options
  }
  function Test-Path {
    [CmdletBinding()]param([Parameter(Position=0)][string[]]$Path,[string[]]$LiteralPath,[Microsoft.PowerShell.Commands.TestPathType]$PathType='Any')
    $options=@{LiteralPath=$(if($PSBoundParameters.ContainsKey('LiteralPath')){$LiteralPath}else{$Path});PathType=$PathType}
    Microsoft.PowerShell.Management\Test-Path @options
  }
  function Get-Content {
    [CmdletBinding()]param([Parameter(Position=0)][string[]]$Path,[string[]]$LiteralPath,[switch]$Raw,[string]$Encoding)
    $options=@{LiteralPath=$(if($PSBoundParameters.ContainsKey('LiteralPath')){$LiteralPath}else{$Path});Raw=$Raw}
    if($PSBoundParameters.ContainsKey('Encoding')){$options.Encoding=$Encoding}
    Microsoft.PowerShell.Management\Get-Content @options
  }
  function Set-Content {
    [CmdletBinding()]param([Parameter(Position=0)][string[]]$Path,[string[]]$LiteralPath,[Parameter(Position=1,ValueFromPipeline=$true)]$Value,[string]$Encoding)
    process {
      $options=@{LiteralPath=$(if($PSBoundParameters.ContainsKey('LiteralPath')){$LiteralPath}else{$Path});Value=$Value}
      if($PSBoundParameters.ContainsKey('Encoding')){$options.Encoding=$Encoding}
      Microsoft.PowerShell.Management\Set-Content @options
    }
  }
  & (Join-Path $PackageRoot 'Install-LexRadarConnector.ps1') -PanelPort $PanelPort -SyncIntervalSeconds $SyncIntervalSeconds *> $null
}

function Test-LexRadarProductionInstalledFiles([string]$PackageRoot,[string]$ConnectorHome) {
  $pairs=@(@('package.json','app\package.json'),@('runtime\node.exe','runtime\node.exe'),@('runtime\LICENSE','runtime\LICENSE'))
  foreach($scriptName in @('Common.ps1','Start-LexRadarConnector.ps1','Test-LexRadarConnector.ps1','Uninstall-LexRadarConnector.ps1')){$pairs+=,@($scriptName,('scripts\'+$scriptName))}
  foreach($directory in @('src','client')){
    $prefix=(Join-Path $PackageRoot $directory)+'\'
    foreach($file in Get-ChildItem -LiteralPath (Join-Path $PackageRoot $directory) -File -Recurse){$relative=$file.FullName.Substring($prefix.Length);$pairs+=,@(($directory+'\'+$relative),('app\'+$directory+'\'+$relative))}
  }
  foreach($pair in $pairs){$source=Join-Path $PackageRoot $pair[0];$target=Join-Path $ConnectorHome $pair[1];if(-not(Test-Path -LiteralPath $target -PathType Leaf) -or (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash){throw (New-LexRadarProductionError 'installation-verification' 'A instalacao nao corresponde aos arquivos aprovados. A versao anterior sera preservada.')}}
}

function Invoke-LexRadarProductionUpdate {
  [CmdletBinding()]
  param([Security.SecureString]$ActivationCode,[Parameter(Mandatory=$true)][string]$WorkDirectory,[scriptblock]$Progress)
  $origin='https://srv2131161.hstgr.cloud'
  $context=Get-LexRadarProductionContext
  $ConnectorHome=Join-Path $context.LocalAppData 'LexRadar Bot Connector'
  $runId=[Guid]::NewGuid().ToString('N')
  $backupRoot=Join-Path $context.LocalAppData ('LexRadar Bot Connector Backups-'+$runId)
  $backup=Join-Path $backupRoot 'previous'
  $partial=Join-Path $backupRoot 'partial'
  $stage=$null;$packageRoot=$null;$journal=$null;$journalFile=$null
  $oldMoved=$false;$stageMoved=$false;$activationUsed=$false;$adminToken=$null;$bridgeToken=$null;$mutex=$null;$ownsMutex=$false
  try {
    if($context.Elevated){throw (New-LexRadarProductionError 'run-without-admin' 'Feche esta janela e abra o atualizador normalmente, sem Executar como administrador, na mesma conta que usa o LexRadar Bot.')}
    $canonical=$(if($context.PSObject.Properties.Name -contains 'CanonicalLocalAppData'){$context.CanonicalLocalAppData}else{[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)})
    if(-not $canonical -or -not [IO.Path]::IsPathRooted($canonical) -or -not [IO.Path]::GetFullPath($canonical).TrimEnd('\').Equals([IO.Path]::GetFullPath($context.LocalAppData).TrimEnd('\'),[StringComparison]::OrdinalIgnoreCase)){throw (New-LexRadarProductionError 'profile-mismatch' 'A pasta de dados nao corresponde ao perfil Windows atual. A instalacao anterior foi preservada; solicite ajuda.')}
    if(-not [IO.Path]::IsPathRooted($WorkDirectory)){throw (New-LexRadarProductionError 'invalid-work-directory' 'A pasta temporaria do atualizador nao foi reconhecida. Abra uma nova tentativa.')}
    $WorkDirectory=[IO.Path]::GetFullPath($WorkDirectory)
    if($WorkDirectory -eq $ConnectorHome -or $WorkDirectory.StartsWith($ConnectorHome+'\',[StringComparison]::OrdinalIgnoreCase) -or $ConnectorHome.StartsWith($WorkDirectory+'\',[StringComparison]::OrdinalIgnoreCase)){throw (New-LexRadarProductionError 'work-overlap' 'A pasta temporaria nao pode substituir a instalacao atual.')}
    Assert-LexRadarProductionPath $context.LocalAppData $context.Sid -Directory -AllowExistingOwner
    New-LexRadarProductionDirectory $WorkDirectory $context.Sid
    if(@(Get-ChildItem -LiteralPath $WorkDirectory -Force).Count){throw (New-LexRadarProductionError 'work-not-empty' 'Esta tentativa ja possui arquivos. Abra uma nova tentativa no atualizador.')}
    $mutex=[Threading.Mutex]::new($false,('Local\LexRadarBotProductionUpdate-'+$context.Sid))
    try{$ownsMutex=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$ownsMutex=$true}
    if(-not $ownsMutex){throw (New-LexRadarProductionError 'update-in-progress' 'Ja existe uma atualizacao em andamento nesta conta. Aguarde a outra janela terminar.')}
    $oldConfig=$null;$panelPort=3100;$interval=30
    if(Test-Path -LiteralPath $ConnectorHome){
      Assert-LexRadarProductionPath $ConnectorHome $context.Sid -Directory -Tree -AllowExistingOwner
      $oldFile=Join-Path $ConnectorHome 'config.json'
      if(-not(Test-Path -LiteralPath $oldFile -PathType Leaf)){throw (New-LexRadarProductionError 'old-config-missing' 'A instalacao anterior nao possui configuracao reconhecida. Solicite ajuda para preserva-la.')}
      try{$oldConfig=Get-Content -LiteralPath $oldFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json}
      catch{throw (New-LexRadarProductionError 'existing-access-denied' 'A configuracao existente nao pode ser lida nesta conta Windows. Nenhum arquivo antigo foi substituido; solicite ajuda.')}
      if($oldConfig.PSObject.Properties.Name -contains 'panelPort'){$number=0;if([int]::TryParse([string]$oldConfig.panelPort,[ref]$number) -and $number -ge 1 -and $number -le 65535){$panelPort=$number}}
      if($oldConfig.PSObject.Properties.Name -contains 'syncIntervalMs'){$number=0;if([int]::TryParse([string]$oldConfig.syncIntervalMs,[ref]$number) -and $number -ge 10000 -and $number -le 3600000 -and $number%1000 -eq 0){$interval=$number/1000}}
    }
    if($Progress){$null=& $Progress 'Baixando e conferindo a atualizacao aprovada...'}
    $package=Get-LexRadarProductionPackage -WorkDirectory $WorkDirectory
    $packageRoot=$package.PackageRoot
    Assert-LexRadarProductionPath $packageRoot $context.Sid -Directory -Tree
    $stage=Join-Path $WorkDirectory 'prepared-home'
    New-LexRadarProductionDirectory $stage $context.Sid
    New-LexRadarProductionDirectory (Join-Path $stage 'secrets') $context.Sid
    New-LexRadarProductionDirectory $backupRoot $context.Sid -AllowExistingParentOwner
    $installationId=[Guid]::NewGuid().ToString()
    $reuse=$false
    if($oldConfig -and ($oldConfig.PSObject.Properties.Name -contains 'upstreamUrl') -and $oldConfig.upstreamUrl -eq $origin -and ($oldConfig.PSObject.Properties.Name -contains 'installationId')){
      try {
        $adminToken=Read-LexRadarProductionSecret (Join-Path $ConnectorHome 'secrets\admin-token.dat')
        $bridgeToken=Read-LexRadarProductionSecret (Join-Path $ConnectorHome 'secrets\bridge-token.dat')
        if($bridgeToken -cnotmatch '^[A-Za-z0-9_-]{43}$' -or $oldConfig.installationId -notmatch '^[A-Za-z0-9_-]{16,128}$'){throw 'Invalid existing activation'}
        Test-LexRadarProductionConnection $adminToken
        $installationId=$oldConfig.installationId;$reuse=$true
      }catch{
        $adminToken=$null;$bridgeToken=$null
        throw (New-LexRadarProductionError 'existing-activation-unavailable' 'Nao foi possivel validar a ativacao ja instalada. Confira a internet e envie o relatorio ao suporte. Nenhum codigo novo foi usado e a instalacao anterior foi preservada.')
      }
    }
    $journalFile=Join-Path $WorkDirectory 'recovery.json'
    $journal=[ordered]@{schemaVersion=1;status='prepared';upstreamUrl=$origin;installationId=$installationId;activationState='not-attempted';originalHome=$ConnectorHome;backupDirectory=$backup;partialDirectory=$partial;preparedHome=$stage;oldMoved=$false;stageMoved=$false}
    $journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8
    Protect-LexRadarProductionPath $journalFile $context.Sid
    if(-not $reuse){
      if(-not $ActivationCode -or $ActivationCode.Length -ne 43){throw (New-LexRadarProductionError 'activation-code-required' 'Informe o codigo de ativacao recebido para conectar a nova producao. O conector antigo nao foi alterado.')}
      if($Progress){$null=& $Progress 'Ativando a nova producao com seguranca...'}
      $journal.activationState='inconclusive';$journal.status='activation-requested'
      $journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8
      $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($ActivationCode)
      try {
        $body=@{code=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer);installationId=$installationId}|ConvertTo-Json -Compress
        try{$activation=Invoke-LexRadarProductionHttp -Uri ($origin+'/connector/activate') -Method POST -Body $body}
        catch{throw (New-LexRadarProductionError 'activation-failed' 'A ativacao nao foi confirmada. O codigo pode ter sido utilizado; solicite ajuda antes de tentar novamente. O conector antigo continua preservado.')}
      }finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer);$body=$null}
      if($activation.installationId -ne $installationId -or $activation.adminToken -cnotmatch '^[A-Za-z0-9_-]{43}$' -or $activation.bridgeToken -cnotmatch '^[A-Za-z0-9_-]{43}$'){throw (New-LexRadarProductionError 'invalid-activation' 'A resposta de ativacao nao foi reconhecida. Nao repita o codigo; solicite ajuda. O conector antigo continua preservado.')}
      $adminToken=$activation.adminToken;$bridgeToken=$activation.bridgeToken;$activation=$null;$activationUsed=$true
    }
    Write-LexRadarProductionSecret (Join-Path $stage 'secrets\admin-token.dat') $adminToken $context.Sid
    Write-LexRadarProductionSecret (Join-Path $stage 'secrets\bridge-token.dat') $bridgeToken $context.Sid
    $journal.activationState=$(if($activationUsed){'consumed'}else{'reused'});$journal.status='credentials-protected'
    $journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8
    Test-LexRadarProductionConnection $adminToken
    $seed=[ordered]@{version='1.0.0-beta.8';transport='https';upstreamUrl=$origin;installationId=$installationId;panelPort=$panelPort;syncIntervalMs=($interval*1000)}
    $seed | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $stage 'config.json') -Encoding UTF8
    Protect-LexRadarProductionPath (Join-Path $stage 'config.json') $context.Sid
    if((Read-LexRadarProductionSecret (Join-Path $stage 'secrets\admin-token.dat')) -cne $adminToken -or (Read-LexRadarProductionSecret (Join-Path $stage 'secrets\bridge-token.dat')) -cne $bridgeToken){throw (New-LexRadarProductionError 'credential-protection' 'As credenciais nao puderam ser verificadas nesta conta. O conector antigo nao foi alterado.')}
    if($Progress){$null=& $Progress 'Preservando a instalacao anterior em backup privado...'}
    if(Test-Path -LiteralPath $ConnectorHome){
      Stop-LexRadarProductionConnector -PackageRoot $packageRoot -ConnectorHome $ConnectorHome
      Assert-LexRadarProductionPath $ConnectorHome $context.Sid -Directory -Tree -AllowExistingOwner
      if(Test-Path -LiteralPath $backup){throw 'Unexpected backup collision'}
      try{Move-Item -LiteralPath $ConnectorHome -Destination $backup -ErrorAction Stop}
      catch{throw (New-LexRadarProductionError 'existing-access-denied' 'O Windows nao permitiu guardar a instalacao anterior em backup. Feche o LexRadar Bot e solicite ajuda se persistir; os arquivos antigos foram preservados.')}
      $oldMoved=$true;$journal.oldMoved=$true
    }
    $journal.status='old-home-preserved';$journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8
    Move-Item -LiteralPath $stage -Destination $ConnectorHome -ErrorAction Stop
    $stageMoved=$true;$journal.stageMoved=$true;$journal.status='installing'
    $journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8
    if($Progress){$null=& $Progress 'Instalando e preparando o acesso ao painel...'}
    Invoke-LexRadarProductionInstaller -PackageRoot $packageRoot -ConnectorHome $ConnectorHome -PanelPort $panelPort -SyncIntervalSeconds $interval
    if($Progress){$null=& $Progress 'Verificando a instalacao e a conexao administrativa...'}
    Assert-LexRadarProductionPath $ConnectorHome $context.Sid -Directory -Tree
    Test-LexRadarProductionInstalledFiles $packageRoot $ConnectorHome
    $config=Get-Content -LiteralPath (Join-Path $ConnectorHome 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if($config.version -ne '1.0.0-beta.8' -or $config.transport -ne 'https' -or $config.upstreamUrl -ne $origin -or $config.installationId -ne $installationId -or $config.panelPort -ne $panelPort -or $config.syncIntervalMs -ne $interval*1000){throw (New-LexRadarProductionError 'final-config' 'A configuracao final nao corresponde a producao aprovada. A instalacao anterior sera preservada.')}
    if((Read-LexRadarProductionSecret (Join-Path $ConnectorHome 'secrets\admin-token.dat')) -cne $adminToken -or (Read-LexRadarProductionSecret (Join-Path $ConnectorHome 'secrets\bridge-token.dat')) -cne $bridgeToken){throw (New-LexRadarProductionError 'final-credential' 'As credenciais finais nao foram confirmadas. A instalacao anterior sera preservada.')}
    Test-LexRadarProductionConnection $adminToken
    $journal.status='success';$journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8
    [pscustomobject]@{status='success';backupDirectory=$(if($oldMoved){$backup}else{$null});account=$context.Account;activationUsed=$activationUsed;reusedActivation=$reuse;installedVersion='1.0.0-beta.8';upstreamUrl=$origin;connectionVerified=$true;bridgeRemoteVerified=$false;launcherPath=(Join-Path $ConnectorHome 'scripts\Start-LexRadarConnector.ps1')}
  } catch {
    $safeCode='update-failed';$safeMessage='A atualizacao nao foi concluida. Seus arquivos foram preservados; solicite ajuda antes de tentar novamente.'
    if($_.Exception.Data['SafeMessage']){$safeMessage=[string]$_.Exception.Data['SafeMessage'];$safeCode=[string]$_.Exception.Data['SafeCode']}
    $rollbackFailed=$false
    try {
      if($stageMoved -and (Test-Path -LiteralPath $ConnectorHome)){
        Stop-LexRadarProductionConnector -PackageRoot $packageRoot -ConnectorHome $ConnectorHome
        Assert-LexRadarProductionPath $ConnectorHome $context.Sid -Directory -Tree
        Move-Item -LiteralPath $ConnectorHome -Destination $partial -ErrorAction Stop
      }
      if($oldMoved -and (Test-Path -LiteralPath $backup)){
        if(Test-Path -LiteralPath $ConnectorHome){throw 'Home still in use'}
        Move-Item -LiteralPath $backup -Destination $ConnectorHome -ErrorAction Stop
      }
    } catch {$rollbackFailed=$true}
    if($journal){
      $journal.status=$(if($rollbackFailed){'recovery-required'}elseif($oldMoved -or $stageMoved){'rolled-back'}else{'failed-before-swap'})
      $journal['safeCode']=$safeCode
      try{$journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalFile -Encoding UTF8}catch{}
    }
    if($activationUsed){$safeMessage+=' O codigo ja foi utilizado; as novas credenciais cifradas foram preservadas para recuperacao. Nao repita o codigo.'}
    if($rollbackFailed){$safeCode='recovery-required';$safeMessage='A atualizacao foi interrompida e os arquivos foram preservados para recuperacao. Nao repita o codigo nem reinstale; solicite ajuda.'}
    throw (New-LexRadarProductionError $safeCode $safeMessage)
  } finally {
    $adminToken=$null;$bridgeToken=$null
    if($ownsMutex){$mutex.ReleaseMutex()};if($mutex){$mutex.Dispose()}
  }
}
