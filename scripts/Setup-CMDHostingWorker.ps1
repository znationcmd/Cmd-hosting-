#requires -version 5.1
# Owner-local GUI launcher; never exposes a token to the browser or a remote renter.
$ErrorActionPreference='Stop'
$worker=Join-Path $PSScriptRoot 'CMDHostingRentalWorkerV2.ps1'
$installed=Join-Path $env:LOCALAPPDATA 'CMDHosting\RentalWorkerV2\CMDHostingRentalWorkerV2.ps1'
$ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
Write-Host 'CMD Hosting - association de ce PC'
try{
 if(Test-Path -LiteralPath $installed -PathType Leaf){
  & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Update
 }else{
  & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Install
 }
 if($LASTEXITCODE -ne 0){throw 'Worker setup failed.'}
 $answer=Read-Host 'As-tu deja associe ce worker mais pas autorise la beta gratuite ? O/N'
 if($answer -in @('O','o','oui','Oui')){
  & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -AuthorizeBeta
  if($LASTEXITCODE -ne 0){throw 'Free beta authorization refused.'}
 }
 & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Diagnose
 & $ps -NoProfile -ExecutionPolicy Bypass -File $worker -Once
 if($LASTEXITCODE -ne 0){Write-Warning 'Worker installed; cloud claim or installation needs review.'}
} catch {Write-Warning $_.Exception.Message}
Read-Host 'Entree pour fermer'
