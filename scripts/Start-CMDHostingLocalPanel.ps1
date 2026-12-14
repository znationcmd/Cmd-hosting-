#requires -version 5.1
param([switch]$Background,[string]$ServersRoot=$env:CMD_SERVERS_ROOT)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$url='http://127.0.0.1:8788/'
$taskName='CMDHostingLocalPanel'
function Test-Panel {
 try {
  $r=Invoke-WebRequest -UseBasicParsing -Uri $url -TimeoutSec 2
  return ($r.StatusCode -eq 200 -and $r.Content -match 'createLifetimeForm' -and $r.Content -match 'lifetimeGameName')
 } catch {return $false}
}
try {
 $node=Get-Command node.exe -ErrorAction SilentlyContinue
 if(!$node){throw 'Node.js 22 ou plus recent est necessaire.'}
 $version=& $node.Source --version
 if($LASTEXITCODE -ne 0 -or $version -notmatch '^v(\d+)\.' -or [int]$Matches[1] -lt 22){throw 'Node.js 22 ou plus recent est necessaire.'}
 foreach($file in @('local-panel\server.mjs','local-panel\index.html','local-panel\map-catalog.json','scripts\Installer-CMDGame-Local.ps1')){
  if(!(Test-Path -LiteralPath (Join-Path $root $file) -PathType Leaf)){throw "Fichier manquant: $file"}
 }
 if($ServersRoot){
  if($ServersRoot -notmatch '^[A-Za-z]:\\[^"\r\n]+$'){throw 'Le dossier des installations doit être un chemin Windows local absolu.'}
  $ServersRoot=[IO.Path]::GetFullPath($ServersRoot).TrimEnd('\')
  if($ServersRoot -notmatch '^[A-Za-z]:\\.+$'){throw 'Choisis un dossier sur le disque.'}
  $env:CMD_SERVERS_ROOT=$ServersRoot
 }
 $env:CMD_FILES_LISTEN_HOST='127.0.0.1'
 $env:CMD_FILES_PORT='8788'
 $env:CMD_FILES_LAN_INSTALL='0'
 if($Background){
  if(Test-Panel){exit 0}
  if(Get-NetTCPConnection -LocalPort 8788 -State Listen -ErrorAction SilentlyContinue){throw 'Port local deja occupe; aucun processus arrete.'}
  Set-Location -LiteralPath $root
  & $node.Source (Join-Path $root 'local-panel\server.mjs')
  exit $LASTEXITCODE
 }
 # Register a limited, current-user task only when the owner opens the Windows launcher.
 # Never launch a game, expose LAN access or change existing worker credentials.
 $user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
 $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
 $arguments=('-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Background')
 if($ServersRoot){$arguments+=' -ServersRoot "'+$ServersRoot+'"'}
 $action=New-ScheduledTaskAction -Execute $ps -Argument $arguments -WorkingDirectory $root
 $trigger=New-ScheduledTaskTrigger -AtLogOn -User $user
 $principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
 Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'CMD Hosting local authenticated panel, localhost only' -Force | Out-Null
 if(!(Test-Panel)){
  Start-ScheduledTask -TaskName $taskName
  for($i=0;$i -lt 30;$i++){if(Test-Panel){break};Start-Sleep -Seconds 1}
 }
 if(!(Test-Panel)){throw 'Le panneau local ne repond pas. Verifier la tache CMDHostingLocalPanel dans Windows.'}
 Write-Host 'Panneau local actif. Demarrage automatique configure pour la connexion Windows.' -ForegroundColor Green
 Write-Host 'Si necessaire, la cle locale est dans votre dossier utilisateur .cmdhosting\files-panel\access-token.txt. Ne la partagez pas.'
 Start-Process $url
 exit 0
}catch{Write-Host $_.Exception.Message -ForegroundColor Red;exit 1}
