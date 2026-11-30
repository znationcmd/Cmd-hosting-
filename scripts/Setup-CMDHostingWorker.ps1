#requires -version 5.1
# Owner-local startup: existing installations update in place; first enrollment requires local approval.
param([switch]$Auto)
$ErrorActionPreference='Stop'
$worker=Join-Path $PSScriptRoot 'CMDHostingRentalWorkerV2.ps1'
$homePath=Join-Path $env:LOCALAPPDATA 'CMDHosting\RentalWorkerV2'
$installed=Join-Path $homePath 'CMDHostingRentalWorkerV2.ps1'
$settings=Join-Path $homePath 'settings.json'
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
try{
 if(!(Test-Path -LiteralPath $worker -PathType Leaf)){throw 'Worker absent du paquet CMD Hosting.'}
 if((Test-Path -LiteralPath $installed -PathType Leaf) -and (Test-Path -LiteralPath $settings -PathType Leaf)){
  if((Get-FileHash -LiteralPath $worker).Hash -ne (Get-FileHash -LiteralPath $installed).Hash){
   & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Update
   if($LASTEXITCODE -ne 0){throw 'Mise a jour reportee ou refusee; installation existante conservee.'}
  }
 }else{
  Write-Host 'CMD Hosting : activation initiale de ce PC pour installer les serveurs.'
  $answer=Read-Host 'Associer ce PC maintenant ? O/N'
  if($answer -notin @('O','o','Oui','oui')){return}
  & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Install
  if($LASTEXITCODE -ne 0){throw 'Association incomplete.'}
 }
 if(!$Auto){
  $answer=Read-Host 'Worker deja associe mais beta non autorisee ? O/N'
  if($answer -in @('O','o','oui','Oui')){
   & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -AuthorizeBeta
   if($LASTEXITCODE -ne 0){throw 'Autorisation beta refusee.'}
  }
  & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Diagnose
 }
 # Existing task uses the enrolled local identity, never a public token.
 $task=Get-ScheduledTask -TaskName 'CMDHostingRentalWorkerV2' -ErrorAction SilentlyContinue
 if($task -and $task.State -ne 'Running'){Start-ScheduledTask -TaskName $task.TaskName}
 Write-Host 'Worker lance ou deja actif. Les resultats reels restent verifies par le cloud.'
}catch{Write-Warning $_.Exception.Message}
if(!$Auto){Read-Host 'Entree pour fermer'}
