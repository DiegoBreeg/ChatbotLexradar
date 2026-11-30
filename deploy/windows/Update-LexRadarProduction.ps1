[CmdletBinding()]
param(
  [ValidateSet('UI','Worker','SelfTest')][string]$Mode = 'UI',
  [string]$JobDirectory = '',
  [string]$SelfTestImage = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:ProductionUrl = 'https://srv2131161.hstgr.cloud/'
$script:UpdaterScript = $PSCommandPath
$script:UpdaterVersion = '20261130.4'
trap {
  if ($Mode -ne 'Worker') {
    try {
      Add-Type -AssemblyName System.Windows.Forms
      [void][Windows.Forms.MessageBox]::Show('Não foi possível abrir o atualizador. Extraia todos os arquivos do ZIP e abra AtualizarLexRadarBot.cmd na sua conta normal do Windows.','LexRadar Bot',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Error)
    } catch { }
  }
  exit 1
}

function New-UpdaterError([string]$Code,[string]$Message) {
  $failure=[InvalidOperationException]::new($Message)
  $failure.Data['SafeCode']=$Code
  $failure.Data['SafeMessage']=$Message
  $failure
}

function Get-UpdaterIdentity {
  $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
  [pscustomobject]@{Sid=$identity.User.Value;Elevated=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}
}

function Protect-UpdaterDirectory([string]$Path) {
  if (!(Test-Path -LiteralPath $Path)) { $null = New-Item -ItemType Directory -Path $Path }
  $item = Get-Item -LiteralPath $Path -Force
  if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw (New-UpdaterError 'PRIVATE_DIRECTORY_TYPE' 'A pasta temporária não foi reconhecida. Copie o relatório e envie ao suporte.') }
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
  $owner = $item.GetAccessControl([Security.AccessControl.AccessControlSections]::Owner).GetOwner([Security.Principal.SecurityIdentifier])
  if ($owner -ne $identity) { throw (New-UpdaterError 'PRIVATE_DIRECTORY_OWNER' 'A pasta temporária pertence a outra conta. Copie o relatório e envie ao suporte.') }
  $acl = $item.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
  $acl.SetAccessRuleProtection($true,$false)
  foreach ($rule in @($acl.Access)) { $null = $acl.RemoveAccessRuleSpecific($rule) }
  $rule = [Security.AccessControl.FileSystemAccessRule]::new($identity,[Security.AccessControl.FileSystemRights]::FullControl,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
  $acl.AddAccessRule($rule)
  $item.SetAccessControl($acl)
}

function Get-UpdaterRoot {
  $account=Get-UpdaterIdentity
  if($account.Elevated){throw (New-UpdaterError 'STARTED_AS_ADMIN' 'Feche esta janela e abra AtualizarLexRadarBot.cmd com dois cliques, na sua conta normal do Windows, sem Executar como administrador.')}
  $base = (Resolve-Path -LiteralPath $env:LOCALAPPDATA).Path
  # A previous elevated launch may have created the old root with a different
  # owner. Preserve it and use a new per-user root, rather than changing its ACL.
  $root = [IO.Path]::GetFullPath((Join-Path $base ('LexRadar Bot Updater-v2-'+$account.Sid)))
  if ([IO.Path]::GetDirectoryName($root) -ne $base) { throw 'Caminho privado inesperado.' }
  Protect-UpdaterDirectory $root
  $jobs = Join-Path $root 'jobs'
  Protect-UpdaterDirectory $jobs
  $jobs
}

function Assert-UpdaterJob([string]$Path) {
  $jobs = Get-UpdaterRoot
  $full = [IO.Path]::GetFullPath($Path)
  if ([IO.Path]::GetDirectoryName($full) -ne $jobs -or [IO.Path]::GetFileName($full) -notmatch '^[a-f0-9]{32}$') { throw 'Identificacao de atualizacao invalida.' }
  Protect-UpdaterDirectory $full
  $full
}

function Write-UpdaterJson([string]$Path,$Value) {
  $temporary = $Path + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
  $text = $Value | ConvertTo-Json -Depth 12
  [IO.File]::WriteAllText($temporary,$text,[Text.UTF8Encoding]::new($false))
  if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($temporary,$Path,[NullString]::Value) }
  else { [IO.File]::Move($temporary,$Path) }
}

if ($Mode -eq 'Worker') {
  $job = Assert-UpdaterJob $JobDirectory
  $codePath = Join-Path $job 'activation-code.dat'
  $statusPath = Join-Path $job 'progress.json'
  $resultPath = Join-Path $job 'result.json'
  $secureCode = $null
  $progress = {
    param([string]$Message)
    Write-UpdaterJson $statusPath @{ status='running'; message=$Message; at=[DateTime]::UtcNow.ToString('o') }
  }
  try {
    if (Test-Path -LiteralPath $codePath -PathType Leaf) {
      $secretItem = Get-Item -LiteralPath $codePath -Force
      if (($secretItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Arquivo privado inesperado.' }
      $secureCode = (Get-Content -LiteralPath $codePath -Raw -Encoding UTF8).Trim() | ConvertTo-SecureString
      Remove-Item -LiteralPath $codePath -Force
    }
    . (Join-Path $PSScriptRoot 'Update-LexRadarProductionCore.ps1')
    $answer = Invoke-LexRadarProductionUpdate -ActivationCode $secureCode -WorkDirectory (Join-Path $job 'work') -Progress $progress
    if (!$answer -or $answer.PSObject.Properties.Name -notcontains 'connectionVerified' -or $answer.connectionVerified -ne $true) { throw 'Conexao nao confirmada.' }
    $safe = [ordered]@{ status='success'; message='Atualização concluída. A conexão com o servidor foi verificada.'; at=[DateTime]::UtcNow.ToString('o'); upstreamUrl=$script:ProductionUrl; attemptId=[IO.Path]::GetFileName($job); updaterVersion=$script:UpdaterVersion }
    foreach ($key in @('backupDirectory','activationUsed','installedVersion','connectionVerified','bridgeRemoteVerified','reusedActivation','recoveryDirectory')) {
      if ($answer -and $answer.PSObject.Properties.Name -contains $key) { $safe[$key] = $answer.$key }
    }
    Write-UpdaterJson $resultPath $safe
  } catch {
    $safeMessage = 'A atualização não foi concluída. Envie o relatório ao suporte antes de tentar novamente.'
    $safeCode = 'UPDATE_FAILED'
    if ($_.Exception.Data.Contains('SafeMessage')) { $safeMessage = [string]$_.Exception.Data['SafeMessage'] }
    if ($_.Exception.Data.Contains('SafeCode')) { $safeCode = [string]$_.Exception.Data['SafeCode'] }
    Write-UpdaterJson $resultPath @{ status='error'; message=$safeMessage; code=$safeCode; at=[DateTime]::UtcNow.ToString('o'); upstreamUrl=$script:ProductionUrl; attemptId=[IO.Path]::GetFileName($job); updaterVersion=$script:UpdaterVersion }
  } finally {
    if (Test-Path -LiteralPath $codePath -PathType Leaf) { Remove-Item -LiteralPath $codePath -Force }
    if ($null -ne $secureCode) { $secureCode.Dispose() }
  }
  exit
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$script:UpdaterProcess = $null
$script:UpdaterJob = $null
$script:UpdaterResult = $null
$script:UpdaterFinished = $false
$form = New-Object Windows.Forms.Form
$form.Text = 'Atualizar LexRadar Bot — revisão 4'
$form.ClientSize = New-Object Drawing.Size(610,440)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.Font = New-Object Drawing.Font('Segoe UI',10)

$title = New-Object Windows.Forms.Label
$title.Text = 'Atualizar o LexRadar Bot'
$title.Font = New-Object Drawing.Font('Segoe UI',15,[Drawing.FontStyle]::Bold)
$title.SetBounds(24,20,560,34)
$form.Controls.Add($title)
$instructions = New-Object Windows.Forms.Label
$instructions.Text = "1. Se já usa o bot neste computador, clique em Atualizar sem código.`r`n2. Aguarde a conclusão e clique em Abrir LexRadar Bot.`r`nA ativação e a configuração anterior serão preservadas."
$instructions.SetBounds(24,64,560,70)
$form.Controls.Add($instructions)
$label = New-Object Windows.Forms.Label
$label.Text = 'Código de ativação (somente para primeira ativação ou migração)'
$label.SetBounds(24,148,550,25)
$form.Controls.Add($label)
$codeInput = New-Object Windows.Forms.TextBox
$codeInput.SetBounds(24,177,428,30)
$codeInput.UseSystemPasswordChar = $true
$codeInput.MaxLength = 43
$codeInput.AccessibleName = 'Código de ativação fornecido pelo suporte'
$form.Controls.Add($codeInput)
$paste = New-Object Windows.Forms.Button
$paste.Text = 'Colar código'
$paste.SetBounds(462,175,124,34)
$paste.Add_Click({ if ([Windows.Forms.Clipboard]::ContainsText()) { $codeInput.Text=[Windows.Forms.Clipboard]::GetText().Trim() } })
$form.Controls.Add($paste)
$update = New-Object Windows.Forms.Button
$update.Text = 'Atualizar'
$update.SetBounds(24,224,162,40)
$form.Controls.Add($update)
$progressBar = New-Object Windows.Forms.ProgressBar
$progressBar.SetBounds(202,232,384,22)
$progressBar.Style = 'Blocks'
$form.Controls.Add($progressBar)
$statusLabel = New-Object Windows.Forms.Label
$statusLabel.Text = 'Pronto para começar.'
$statusLabel.SetBounds(24,281,562,76)
$statusLabel.AccessibleName = 'Andamento da atualização'
$form.Controls.Add($statusLabel)
$copyReport = New-Object Windows.Forms.Button
$copyReport.Text = 'Copiar relatório'
$copyReport.SetBounds(24,380,162,36)
$copyReport.Enabled = $false
$form.Controls.Add($copyReport)
$openBot = New-Object Windows.Forms.Button
$openBot.Text = 'Abrir LexRadar Bot'
$openBot.SetBounds(200,380,210,36)
$openBot.Enabled = $false
$form.Controls.Add($openBot)
$close = New-Object Windows.Forms.Button
$close.Text = 'Fechar'
$close.SetBounds(424,380,162,36)
$close.Add_Click({ $form.Close() })
$form.Controls.Add($close)

$update.Add_Click({
  $startPhase='VALIDATING_CODE'
  try {
    if ($script:UpdaterProcess -and !$script:UpdaterProcess.HasExited) { return }
    $plainCode = $codeInput.Text.Trim()
    if ($plainCode -and $plainCode -cnotmatch '^[A-Za-z0-9_-]{43}$') { $statusLabel.Text='Para atualizar a instalação existente, deixe o código vazio. Para uma nova ativação, cole os 43 caracteres.'; $codeInput.Focus(); return }
    $startPhase='CREATING_PRIVATE_ROOT'
    $jobs = Get-UpdaterRoot
    $startPhase='CREATING_ATTEMPT'
    $script:UpdaterJob = Join-Path $jobs ([Guid]::NewGuid().ToString('N'))
    Protect-UpdaterDirectory $script:UpdaterJob
    $startPhase='PROTECTING_ACTIVATION'
    $secure = $null
    try {
      if ($plainCode) {
        $secure = ConvertTo-SecureString $plainCode -AsPlainText -Force
        $secure | ConvertFrom-SecureString | Set-Content -LiteralPath (Join-Path $script:UpdaterJob 'activation-code.dat') -Encoding UTF8
      }
    }
    finally { if($secure){$secure.Dispose()}; $plainCode=$null; $codeInput.Clear() }
    $startPhase='STARTING_WORKER'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $script:UpdaterScript + '" -Mode Worker -JobDirectory "' + $script:UpdaterJob + '"'
    $script:UpdaterProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $script:UpdaterFinished = $false
    $update.Enabled=$false; $paste.Enabled=$false; $codeInput.Enabled=$false; $close.Enabled=$false
    $statusLabel.Text='Iniciando atualização…'
    $progressBar.Style='Marquee'
    $timer.Start()
  } catch {
    $startupFailure=$_
    if ($script:UpdaterJob -and (!$script:UpdaterProcess -or $script:UpdaterProcess.HasExited)) {
      $unusedCode=Join-Path $script:UpdaterJob 'activation-code.dat'
      if (Test-Path -LiteralPath $unusedCode -PathType Leaf) { Remove-Item -LiteralPath $unusedCode -Force -ErrorAction SilentlyContinue }
    }
    $safeCode='STARTUP_FAILED'
    $safeMessage='Não foi possível iniciar a atualização. Clique em Copiar relatório e envie o texto ao suporte.'
    if($startupFailure.Exception.Data.Contains('SafeCode')){$safeCode=[string]$startupFailure.Exception.Data['SafeCode']}
    if($startupFailure.Exception.Data.Contains('SafeMessage')){$safeMessage=[string]$startupFailure.Exception.Data['SafeMessage']}
    $admin=$null
    try{$admin=(Get-UpdaterIdentity).Elevated}catch{}
    $script:UpdaterResult=[pscustomobject]@{status='error';code=$safeCode;message=$safeMessage;phase=$startPhase;exceptionType=$startupFailure.Exception.GetType().FullName;hresult=$startupFailure.Exception.HResult;startedAsAdministrator=$admin;updaterVersion=$script:UpdaterVersion;upstreamUrl=$script:ProductionUrl;at=[DateTime]::UtcNow.ToString('o')}
    $statusLabel.Text=$safeMessage
    $copyReport.Enabled=$true
    $update.Enabled=$true; $paste.Enabled=$true; $codeInput.Enabled=$true; $close.Enabled=$true
  }
})

$timer = New-Object Windows.Forms.Timer
$timer.Interval=400
$timer.Add_Tick({
  try {
    if (!$script:UpdaterJob -or $script:UpdaterFinished) { return }
    $progressPath=Join-Path $script:UpdaterJob 'progress.json'
    $resultPath=Join-Path $script:UpdaterJob 'result.json'
    if (Test-Path -LiteralPath $progressPath -PathType Leaf) { $p=Get-Content -LiteralPath $progressPath -Raw -Encoding UTF8 | ConvertFrom-Json; $statusLabel.Text=$p.message }
    if (Test-Path -LiteralPath $resultPath -PathType Leaf) {
      $script:UpdaterResult=Get-Content -LiteralPath $resultPath -Raw -Encoding UTF8 | ConvertFrom-Json
      $script:UpdaterFinished=$true
      $timer.Stop(); $progressBar.Style='Blocks'; $close.Enabled=$true; $copyReport.Enabled=$true
      $statusLabel.Text=$script:UpdaterResult.message
      if ($script:UpdaterResult.status -eq 'success') { $progressBar.Value=100; $openBot.Enabled=$true }
      else { $statusLabel.ForeColor=[Drawing.Color]::DarkRed }
    } elseif ($script:UpdaterProcess.HasExited) {
      $script:UpdaterFinished=$true; $timer.Stop(); $progressBar.Style='Blocks'; $close.Enabled=$true
      $script:UpdaterResult=[pscustomobject]@{status='error'; code='WORKER_STOPPED'; message='O atualizador foi interrompido. Envie este relatório ao suporte antes de repetir.'; upstreamUrl=$script:ProductionUrl}
      $statusLabel.Text=$script:UpdaterResult.message; $copyReport.Enabled=$true
    }
  } catch { $statusLabel.Text='Aguardando a próxima confirmação do atualizador…' }
})
$copyReport.Add_Click({
  $rows=@('ATUALIZADOR LEXRADAR BOT','Destino: '+$script:ProductionUrl)
  if ($script:UpdaterResult) {
    foreach ($key in @('status','code','message','at','attemptId','updaterVersion','phase','exceptionType','hresult','startedAsAdministrator','installedVersion','connectionVerified','bridgeRemoteVerified','activationUsed','reusedActivation')) {
      if ($script:UpdaterResult.PSObject.Properties.Name -contains $key) { $rows+=($key+': '+[string]$script:UpdaterResult.$key) }
    }
  }
  $rows+='Nenhuma senha, código de ativação ou chave foi incluída neste relatório.'
  [Windows.Forms.Clipboard]::SetText(($rows -join [Environment]::NewLine))
})
$openBot.Add_Click({
  try {
    $launcher=Join-Path (Join-Path $env:LOCALAPPDATA 'LexRadar Bot Connector') 'scripts\Start-LexRadarConnector.ps1'
    if (!(Test-Path -LiteralPath $launcher -PathType Leaf)) { throw 'Launcher ausente.' }
    $args='-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "'+$launcher+'" -Mode Open'
    $null=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $args -WindowStyle Hidden -PassThru
  } catch { $statusLabel.Text='Abra o atalho LexRadar Bot na Área de Trabalho. Se não abrir, copie o relatório e envie ao suporte.' }
})
$form.Add_FormClosing({
  param($sender,$event)
  if ($script:UpdaterProcess -and !$script:UpdaterProcess.HasExited -and !$script:UpdaterFinished) {
    $event.Cancel=$true
    $statusLabel.Text='A atualização ainda está em andamento. Aguarde o resultado antes de fechar.'
  }
})
if ($Mode -eq 'SelfTest') {
  if ($SelfTestImage) {
    $form.StartPosition='Manual'; $form.Location=New-Object Drawing.Point(-30000,-30000); $form.ShowInTaskbar=$false
    $form.Show(); [Windows.Forms.Application]::DoEvents(); $form.PerformLayout()
    $bitmap=New-Object Drawing.Bitmap($form.Width,$form.Height)
    try { $form.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle(0,0,$form.Width,$form.Height))); $bitmap.Save($SelfTestImage,[Drawing.Imaging.ImageFormat]::Png) }
    finally { $bitmap.Dispose(); $form.Hide() }
  }
  [pscustomobject]@{ title=$form.Text; activationMaxLength=$codeInput.MaxLength; hidesActivation=$codeInput.UseSystemPasswordChar; updateButton=$update.Text; copyReportEnabled=$copyReport.Enabled; openBotEnabled=$openBot.Enabled; requiresTerminal=$false; requiresFolderChoice=$false; controls=$form.Controls.Count } | ConvertTo-Json -Compress
  $timer.Dispose(); $form.Dispose(); exit
}
try { $null=$form.ShowDialog() }
finally { $timer.Dispose(); $form.Dispose() }
