$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$fixtureRoot=Join-Path ([IO.Path]::GetTempPath()) ('LexRadar-updater-worker-fixture-'+[Guid]::NewGuid().ToString('N'))
$fixture=Join-Path $fixtureRoot "Edimilson Junior [isolado] O'Brien"
$jobs=Join-Path $fixture 'jobs'
$null=New-Item -ItemType Directory -Path $jobs -Force
$source=Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\deploy\windows\Update-LexRadarProduction.ps1') -Raw -Encoding UTF8
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
if(@($errors).Count){throw 'GUI source parse failed.'}
$rootFunction=$ast.FindAll({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-UpdaterRoot'},$true)[0]
$replacement="function Get-UpdaterRoot { '"+$jobs.Replace("'","''")+"' }"
$fixtureSource=$source.Substring(0,$rootFunction.Extent.StartOffset)+$replacement+$source.Substring($rootFunction.Extent.EndOffset)
$scriptPath=Join-Path $fixture 'Update-LexRadarProduction.ps1'
[IO.File]::WriteAllText($scriptPath,$fixtureSource,[Text.UTF8Encoding]::new($true))
$corePath=Join-Path $fixture 'Update-LexRadarProductionCore.ps1'
$results=@()
foreach($scenario in @('success','error','reused-no-code')){
  $job=Join-Path $jobs ([Guid]::NewGuid().ToString('N'))
  $null=New-Item -ItemType Directory -Path $job
  if($scenario -ne 'reused-no-code'){
    $secret=ConvertTo-SecureString ('e'*43) -AsPlainText -Force
    try{$secret|ConvertFrom-SecureString|Set-Content -LiteralPath (Join-Path $job 'activation-code.dat') -Encoding UTF8}finally{$secret.Dispose()}
  }
  if($scenario -eq 'success'){
    $fake=@'
function Invoke-LexRadarProductionUpdate {
 param([Security.SecureString]$ActivationCode,[string]$WorkDirectory,[scriptblock]$Progress)
 if($ActivationCode.Length -ne 43){throw 'Invalid test activation.'}
 & $Progress 'Verificacao isolada, sem rede.'
 [pscustomobject]@{connectionVerified=$true;bridgeRemoteVerified=$false;installedVersion='fixture';activationUsed=$true;adminToken=('z'*43);password='never-include-this'}
}
'@
  }elseif($scenario -eq 'reused-no-code'){
    $fake=@'
function Invoke-LexRadarProductionUpdate {
 param([Security.SecureString]$ActivationCode,[string]$WorkDirectory,[scriptblock]$Progress)
 if($ActivationCode){throw 'Updating an existing activation must not require another code.'}
 & $Progress 'Reaproveitamento isolado, sem rede.'
 [pscustomobject]@{connectionVerified=$true;bridgeRemoteVerified=$false;installedVersion='fixture';activationUsed=$false;reusedActivation=$true}
}
'@
  }else{
    $fake=@'
function Invoke-LexRadarProductionUpdate {
 param([Security.SecureString]$ActivationCode,[string]$WorkDirectory,[scriptblock]$Progress)
 $failure=[InvalidOperationException]::new('Internal detail must not be exposed: never-include-this')
 $failure.Data['SafeMessage']='Falha simulada sem dados privados.'
 $failure.Data['SafeCode']='FIXTURE_ERROR'
 throw $failure
}
'@
  }
  [IO.File]::WriteAllText($corePath,$fake,[Text.UTF8Encoding]::new($true))
  $arguments='-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "'+$scriptPath+'" -Mode Worker -JobDirectory "'+$job+'"'
  if($arguments.Contains('e'*43)){throw 'Activation leaked into worker arguments.'}
  $testStdout=Join-Path $fixtureRoot ($scenario+'-stdout.txt')
  $testStderr=Join-Path $fixtureRoot ($scenario+'-stderr.txt')
  $process=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -PassThru -Wait -RedirectStandardOutput $testStdout -RedirectStandardError $testStderr
  if($process.ExitCode -ne 0){throw ('Worker failed outside result handling: '+$scenario)}
  $resultText=Get-Content -LiteralPath (Join-Path $job 'result.json') -Raw -Encoding UTF8
  $result=$resultText|ConvertFrom-Json
  $expectedStatus=$(if($scenario -eq 'reused-no-code'){'success'}else{$scenario})
  if($result.status -ne $expectedStatus){throw ('Unexpected result for '+$scenario)}
  if($scenario -eq 'reused-no-code' -and ($result.activationUsed -ne $false -or $result.reusedActivation -ne $true)){throw 'Existing activation reuse was not confirmed.'}
  if(Test-Path -LiteralPath (Join-Path $job 'activation-code.dat')){throw 'Worker left its activation-code file.'}
  foreach($file in @((Get-ChildItem -LiteralPath $job -File),(Get-Item -LiteralPath $testStdout),(Get-Item -LiteralPath $testStderr))|ForEach-Object{$_}){
    $text=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    if($text -and ($text.Contains('e'*43) -or $text.Contains('z'*43) -or $text.Contains('never-include-this'))){throw 'Worker leaked a test secret into report or output.'}
  }
  if($scenario -eq 'error' -and $result.code -ne 'FIXTURE_ERROR'){throw 'Safe error code missing.'}
  $results+=[pscustomobject]@{scenario=$scenario;passed=$true;codeFileRemoved=$true;noSecretArguments=$true;noSecretReports=$true;handlesSpacesBracketsAndApostrophe=$true}
}
[pscustomobject]@{passed=$results.Count;failed=0;cases=$results;realNetworkRequests=0;realConnectorChanges=0}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $PSScriptRoot '..\artifacts\production-updater-r4-worker-verification.json') -Encoding UTF8
$results|ConvertTo-Json -Depth 4
$resolved=[IO.Path]::GetFullPath($fixtureRoot)
$allowed=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\LexRadar-updater-worker-fixture-'
if(-not $resolved.StartsWith($allowed,[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid fixture cleanup path.'}
Remove-Item -LiteralPath $resolved -Recurse -Force
