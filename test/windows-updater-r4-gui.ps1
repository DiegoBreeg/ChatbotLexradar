Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$sourcePath=Join-Path $PSScriptRoot '..\deploy\windows\Update-LexRadarProduction.ps1'
$source=[IO.File]::ReadAllText($sourcePath,[Text.Encoding]::UTF8)
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
if(@($errors).Count){throw 'The updater GUI cannot be parsed.'}
$setup=@($ast.EndBlock.Statements|Where-Object{
  $_.Extent.Text -notmatch '^if\s*\(\$Mode\s*-eq\s*''(?:Worker|SelfTest)''' -and
  !($_ -is [Management.Automation.Language.TryStatementAst] -and $_.Extent.Text.Contains('$form.ShowDialog()'))
}|ForEach-Object{$_.Extent.Text}) -join [Environment]::NewLine
$script:GuiFixture=Join-Path ([IO.Path]::GetTempPath()) ('LexRadar-updater-gui-r4-'+[Guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $script:GuiFixture
$script:LaunchCount=0
function Start-Process {
  [CmdletBinding()]param([string]$FilePath,[string]$ArgumentList,[string]$WindowStyle,[switch]$PassThru)
  if($FilePath -ne (Join-Path $PSHOME 'powershell.exe') -or $WindowStyle -ne 'Hidden' -or !$PassThru){throw 'Unexpected worker launch.'}
  if(Test-Path -LiteralPath (Join-Path $script:UpdaterJob 'activation-code.dat')){throw 'A blank code created a credential file.'}
  if($ArgumentList -notmatch '-Mode Worker' -or $ArgumentList -match 'ActivationCode'){throw 'Unexpected arguments.'}
  $script:LaunchCount++
  [pscustomobject]@{HasExited=$false;Id=0}
}
$Mode='UI';$JobDirectory='';$SelfTestImage=''
try{
  . ([ScriptBlock]::Create($setup))
  function Get-UpdaterRoot { $script:GuiFixture }
  $script:UpdaterScript=$sourcePath
  $form.StartPosition='Manual';$form.Location=New-Object Drawing.Point(-30000,-30000);$form.ShowInTaskbar=$false
  $form.Show();[Windows.Forms.Application]::DoEvents()
  if($codeInput.Text){throw 'Code field is not empty by default.'}
  $update.PerformClick()
  [Windows.Forms.Application]::DoEvents()
  if($script:LaunchCount -ne 1 -or !$timer.Enabled -or $update.Enabled -or $script:UpdaterResult){throw 'The real Update button did not launch an update with an empty code.'}
  if($form.Text -notmatch '4' -or $instructions.Text -notmatch 'sem c'){throw 'Revision 4 instructions are absent.'}
  Write-Host 'Windows updater R4 GUI empty-code click passed.'
}finally{
  if(Get-Variable timer -ErrorAction SilentlyContinue){$timer.Stop();$timer.Dispose()}
  if(Get-Variable form -ErrorAction SilentlyContinue){$form.Dispose()}
  $resolved=[IO.Path]::GetFullPath($script:GuiFixture)
  $allowed=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\LexRadar-updater-gui-r4-'
  if(-not $resolved.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid fixture cleanup path.'}
  Remove-Item -LiteralPath $resolved -Recurse -Force
}
