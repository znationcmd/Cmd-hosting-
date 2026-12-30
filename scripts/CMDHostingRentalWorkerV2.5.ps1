#requires -version 5.1
# CMD Hosting Windows Rental Worker V2.5. Independent of Lenovo V5 and Mods Agent.
# Base: c1302ecee259a98fc4e6fe949289325da9e55fb7. ARK preparation and runtime gates are separate.
# Only verified, paid, authorized jobs. Existing game folders NEVER overwritten.
[CmdletBinding()]
param([switch]$Install,[switch]$Once,[switch]$Diagnose,[switch]$Update,[switch]$AuthorizeBeta)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$workerHome=Join-Path $env:LOCALAPPDATA 'CMDHosting\RentalWorkerV2'
$settings=Join-Path $workerHome 'settings.json'
$secretFile=Join-Path $workerHome 'machine-token.dpapi'
$logFile=Join-Path $workerHome 'activity.log'
$worker=Join-Path $workerHome 'CMDHostingRentalWorkerV2.ps1'
$cloud='https://cmd-hosting-cloud-agents-production.up.railway.app'
$task='CMDHostingRentalWorkerV2'
$modsSettings=Join-Path $env:LOCALAPPDATA 'CMDHosting\ModsAgent\settings.json'
$legacyAuth=Join-Path $env:APPDATA 'CMDHostingAgent\auth.json'
$portableId=Join-Path (Join-Path $env:USERPROFILE '.cmdhosting') 'host-id.json'
$portableToken=Join-Path $env:LOCALAPPDATA 'CMDHosting\PortableAgentV2\machine-token.dpapi'
New-Item -Path $workerHome -ItemType Directory -Force | Out-Null

function Write-Log([string]$line){
 $msg=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')+' '+$line
 Write-Host $msg
 Add-Content -LiteralPath $logFile -Value $msg -Encoding UTF8
}
function Json([string]$path){
 if(!(Test-Path -LiteralPath $path -PathType Leaf)){throw 'Required local file missing.'}
 return Get-Content -LiteralPath $path -Raw -Encoding UTF8|ConvertFrom-Json
}
function Json-New([string]$path,[object]$item){
 if(Test-Path -LiteralPath $path){throw 'Existing rental file cannot be overwritten.'}
 [IO.File]::WriteAllText($path,(ConvertTo-Json -InputObject $item -Depth 30)+[Environment]::NewLine,([Text.UTF8Encoding]::new($false)))
}
function Read-Token(){
 $candidate=$secretFile
 if(!(Test-Path -LiteralPath $candidate -PathType Leaf) -and (Test-Path -LiteralPath $portableToken -PathType Leaf)){$candidate=$portableToken}
 if(!(Test-Path -LiteralPath $candidate -PathType Leaf)){throw 'Machine has not been paired with CMD Hosting cloud.'}
 $safe=(Get-Content -LiteralPath $candidate -Raw -Encoding UTF8).Trim()|ConvertTo-SecureString
 $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($safe)
 try{return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}
 finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)}
}
function Api([string]$path,[hashtable]$payload){
 $token=Read-Token
 try{
  return Invoke-RestMethod -Uri ($cloud+$path) -Method Post -ContentType 'application/json' -Headers @{Authorization=('Bearer '+$token)} -Body (ConvertTo-Json -InputObject $payload -Compress -Depth 10) -TimeoutSec 40
 }finally{$token=$null}
}
function Send-MachineHeartbeat([string]$agentId){
 if($agentId -notmatch '^host-[a-f0-9-]{36}$'){throw 'Invalid portable worker identity.'}
 $key=Read-Token
 try{
  $body=@{agentId=$agentId;role='host';version='paid-rental-worker-v2.1';serverCount=0}|ConvertTo-Json -Compress
  $answer=Invoke-RestMethod -Method Post -Uri ($cloud+'/v1/agents/heartbeat') -Headers @{Authorization=('Bearer '+$key)} -ContentType 'application/json' -Body $body -TimeoutSec 30
  if(!$answer.ok -or !$answer.heartbeatAccepted){throw 'Cloud refused machine heartbeat.'}
 }finally{$key=$null}
}
function Get-Steam([switch]$Bootstrap){
 if(Test-Path -LiteralPath $modsSettings){
  $obj=Json $modsSettings
  if($obj.PSObject.Properties['steamCmdExe'] -and $obj.steamCmdExe -and (Test-Path -LiteralPath ([string]$obj.steamCmdExe) -PathType Leaf)){return [string]$obj.steamCmdExe}
 }
 foreach($p in @('C:\SteamCMD\steamcmd.exe','C:\steamcmd\steamcmd.exe','C:\CMD-Servers\steamcmd\steamcmd.exe','C:\CMD-Servers\tools\steamcmd\steamcmd.exe')){
  if(Test-Path -LiteralPath $p -PathType Leaf){return $p}
 }
 if(!$Bootstrap){throw 'SteamCMD official installation not located. Existing agents were not altered.'}
 $steamDir=Join-Path $workerHome 'steamcmd'
 New-Item -ItemType Directory -Force -Path $steamDir|Out-Null
 $zip=Join-Path $steamDir 'valve-installer.zip'
 [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
 Invoke-WebRequest -UseBasicParsing -Uri 'https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip' -OutFile $zip -TimeoutSec 120
 Expand-Archive -LiteralPath $zip -DestinationPath $steamDir -Force
 Remove-Item -LiteralPath $zip -Force
 $candidate=Join-Path $steamDir 'steamcmd.exe'
 if(!(Test-Path -LiteralPath $candidate -PathType Leaf)){throw 'Official SteamCMD bootstrap failed.'}
 return $candidate
}
function Valid-Root([string]$p){
 if($p -notmatch '^[A-Za-z]:\\' -or $p -match '^[A-Za-z]:\\$' -or $p.StartsWith('\\')){throw 'Invalid isolated root.'}
 $root=[IO.Path]::GetFullPath($p).TrimEnd('\')
 if($root -match '(?i)^[a-z]:\\(windows|program files( \(x86\))?|users|programdata)(\\|$)'){throw 'Root is a protected Windows path.'}
 return $root
}
function Download-Official([string]$name,[string]$url,[string]$marker){
 $file=Join-Path $workerHome $name
 $temp=$file+'.tmp'
 Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $temp -TimeoutSec 60
 $errors=$null;$tokens=$null
 [void][System.Management.Automation.Language.Parser]::ParseFile($temp,[ref]$tokens,[ref]$errors)
 if($errors -and $errors.Count){throw 'Downloaded script is syntactically invalid.'}
 if(!(Select-String -LiteralPath $temp -SimpleMatch $marker -Quiet)){throw 'Unexpected publisher installer source.'}
 Move-Item -LiteralPath $temp -Destination $file -Force
 return $file
}
function Existing-Node(){
 if(Test-Path -LiteralPath $legacyAuth){
  $auth=Json $legacyAuth
  foreach($key in @('nodeId','node_id','nodeID','node','id')){
   $x=$auth.PSObject.Properties[$key]
   if($x -and $x.Value -is [string] -and $x.Value -match '^[A-Za-z0-9][A-Za-z0-9._:-]{2,110}$'){return [string]$x.Value}
  }
 }
 return ''
}
function New-AgentId(){
 if((Test-Path -LiteralPath $portableId -PathType Leaf) -and (Test-Path -LiteralPath $portableToken -PathType Leaf)){
  $portable=Json $portableId
  if([string]$portable.id -match '^host-[0-9a-f-]{36}$'){return [string]$portable.id}
 }
 $id=Join-Path $workerHome 'agent-id.json'
 if(Test-Path -LiteralPath $id){return [string](Json $id).agentId}
 $v='host-'+[guid]::NewGuid().ToString()
 Json-New $id @{agentId=$v}
 return $v
}
function One-Time-Pair(){
 if(Test-Path -LiteralPath $secretFile){return}
 if((Test-Path -LiteralPath $portableToken -PathType Leaf) -and (Test-Path -LiteralPath $portableId -PathType Leaf)){return}
 $id=New-AgentId
 Write-Host 'Code temporaire CMD Hosting (fourni une seule fois par le proprietaire).'
 $code=$env:CMD_HOSTING_BETA_GRANT
 Remove-Item Env:CMD_HOSTING_BETA_GRANT -ErrorAction SilentlyContinue
 if(!$code){$code=Read-Host 'Code association'}
 if($code -notmatch '^[a-zA-Z0-9_-]{32,128}$'){throw 'Code association invalide.'}
 $response=Invoke-RestMethod -Uri ($cloud+'/v1/agents/enroll/claim') -Method Post -ContentType 'application/json' -Body (@{agentId=$id;code=$code}|ConvertTo-Json -Compress) -TimeoutSec 40
 $code=$null
 if(!$response.ok -or !$response.machineToken){throw 'Cloud pairing refused.'}
 if($response.PSObject.Properties['authorizedNodeId'] -and $response.authorizedNodeId){$script:pairedBetaNode=[string]$response.authorizedNodeId}
 $sec=ConvertTo-SecureString -String ([string]$response.machineToken) -AsPlainText -Force
 ConvertFrom-SecureString -SecureString $sec|Set-Content -LiteralPath $secretFile -Encoding UTF8
 Write-Log 'Secure machine pairing completed; installation permission remains under owner control.'
}
function Register-NewRental([string]$root,[string]$game,[string]$serverId,[string]$arguments){
 if(!(Test-Path -LiteralPath $modsSettings)){
  $fallback=Join-Path $workerHome 'managed-servers.json'
  if(!(Test-Path -LiteralPath $fallback)){Json-New $fallback @{servers=@()}}
  $modcfg=[pscustomobject]@{serversFile=$fallback}
 }else{$modcfg=Json $modsSettings}
 if(!$modcfg.PSObject.Properties['serversFile'] -or !$modcfg.serversFile){return 'mod-agent-servers-file-not-configured'}
 $file=[string]$modcfg.serversFile
 if(!(Test-Path -LiteralPath $file -PathType Leaf)){return 'mod-agent-server-list-missing'}
 $list=Json $file
 if(!$list.PSObject.Properties['servers']){throw 'Mod agent server list not recognized.'}
 $matches=@($list.servers|Where-Object {$_.id -eq $serverId})
 if($matches.Count){
  if($matches.Count -ne 1){throw 'Duplicate server ID in runtime registry; refusing ambiguous registration.'}
  $expected=@{dayz='DayZServer_x64.exe';'ark-asa'='ShooterGame\Binaries\Win64\ArkAscendedServer.exe';'arma-reforger'='ArmaReforgerServer.exe';'7dtd'='7DaysToDieServer.exe';palworld='PalServer.exe'}[$game]
  if(!$expected){throw 'Unsupported game registry mapping.'}
  $expectedExe=[IO.Path]::GetFullPath((Join-Path $root $expected))
  $actualExe=[string]$matches[0].exe
  if(!$actualExe -or !([IO.Path]::GetFullPath($actualExe)).Equals($expectedExe,[StringComparison]::OrdinalIgnoreCase)){
   throw 'Existing server ID belongs to another executable; refusing to claim success.'
  }
  if($matches[0].cmdHostingRental -ne $true){throw 'Existing server ID is not an authorized CMD Hosting rental.'}
  return 'existing-rental-entry-preserved'
 }
 $exe=@{dayz='DayZServer_x64.exe';'ark-asa'='ShooterGame\Binaries\Win64\ArkAscendedServer.exe';'arma-reforger'='ArmaReforgerServer.exe';'7dtd'='7DaysToDieServer.exe';palworld='PalServer.exe'}[$game]
 if(!$exe){throw 'Unsupported game registry mapping.'}
 $entry=@{id=$serverId;exe=(Join-Path $root $exe);cwd=$root;args=$arguments;cmdHostingRental=$true}
 $list.servers=@($list.servers)+@($entry)
 $stamp=Get-Date -Format 'yyyyMMddHHmmssfff'
 Copy-Item -LiteralPath $file -Destination ($file+'.cmdhosting-before-new-rental-'+$stamp+'.bak') -ErrorAction Stop
 $tmp=$file+'.cmdhosting-new-rental.tmp'
 [IO.File]::WriteAllText($tmp,(ConvertTo-Json -InputObject $list -Depth 50)+[Environment]::NewLine,([Text.UTF8Encoding]::new($false)))
 Move-Item -LiteralPath $tmp -Destination $file -Force
 return 'new-rental-added-with-backup'
}
# Preparing Steam files is not the same resource requirement as running ARK.
# Fail closed on missing/invalid telemetry. These are conservative CMD Hosting
# thresholds, not a publisher guarantee that a given modded world will run.
function Get-ArkMemoryPolicy([double]$totalGB,[double]$availableGB,[double]$minimumRuntimeGB){
 if([double]::IsNaN($totalGB) -or [double]::IsNaN($availableGB) -or [double]::IsNaN($minimumRuntimeGB) -or
    [double]::IsInfinity($totalGB) -or [double]::IsInfinity($availableGB) -or [double]::IsInfinity($minimumRuntimeGB) -or
    $totalGB -le 0 -or $availableGB -lt 0 -or $availableGB -gt $totalGB -or $minimumRuntimeGB -le 0){
  throw 'Invalid memory telemetry; preparation and startup refused.'
 }
 $installTotal=12
 $installFree=4
 $startTotal=[Math]::Max(32,$minimumRuntimeGB)
 $startFree=24
 return [pscustomobject]@{
  canPrepare=($totalGB -ge $installTotal -and $availableGB -ge $installFree)
  canStart=($totalGB -ge $startTotal -and $availableGB -ge $startFree)
  installTotalGB=$installTotal;installFreeGB=$installFree
  startTotalGB=$startTotal;startFreeGB=$startFree
 }
}
function Get-FreeRamGB {
 $os=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
 if($null -eq $os -or $null -eq $os.FreePhysicalMemory){throw 'Free RAM unavailable.'}
 return [Math]::Round([double]$os.FreePhysicalMemory/1MB,2)
}

# Start only newly provisioned, isolated Windows game servers.
# Process liveness is not proof of internet connectivity or player joinability.
function Start-NewRental([string]$root,[string]$game,[string]$serverId,[string]$arguments,[double]$minimumRuntimeGB=32){
 $exeRelative=@{dayz='DayZServer_x64.exe';'ark-asa'='ShooterGame\Binaries\Win64\ArkAscendedServer.exe';'arma-reforger'='ArmaReforgerServer.exe';'7dtd'='7DaysToDieServer.exe';palworld='PalServer.exe'}[$game]
 if(!$exeRelative){return 'startup-not-supported-for-game'}
 $exe=[IO.Path]::GetFullPath((Join-Path $root $exeRelative))
 $dir=[IO.Path]::GetFullPath($root).TrimEnd('\')
 if(!$exe.StartsWith($dir+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Executable outside isolated rental.'}
 if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Executable missing before startup.'}
 $initial=Json (Join-Path $dir '.cmdhosting-initial-install.json')
 if([string]$initial.serverId -cne $serverId -or [string]$initial.gameKey -cne $game -or $initial.contentPrepared -ne $true){throw 'New rental marker invalid before startup.'}
 if($game -eq 'dayz'){
  if(!(Test-Path -LiteralPath (Join-Path $dir 'serverDZ.cfg') -PathType Leaf)){throw 'DayZ configuration missing.'}
  $arguments='-config=serverDZ.cfg -profiles=profiles -dologs -adminlog -netlog '+$arguments
 }elseif($game -eq 'ark-asa'){
  $launch=Json (Join-Path $dir 'cmdhosting-launch.json')
  if($launch.gameKey -cne 'ark-asa'){throw 'Invalid ARK launch configuration.'}
  # ARK itself downloads the approved CurseForge IDs on startup. A running process is NOT proof mods finished.
  $arguments=@($launch.arguments) -join ' '
 }
 if($game -eq 'arma-reforger'){$arguments='-config config.json -profile profiles -maxFPS 60'}
 if($game -eq '7dtd'){$arguments='-configfile=cmdhosting-serverconfig.xml -dedicated -batchmode -nographics'}
 if($game -eq 'palworld'){$launch=Json (Join-Path $dir 'cmdhosting-launch.json');$arguments=@($launch.arguments) -join ' '}
 $existing=@(Get-Process -Name @('DayZServer_x64','ArkAscendedServer','ShooterGameServer','ArmaReforgerServer','arma3server_x64','7DaysToDieServer','PalServer','PalServer-Win64-Shipping','FactoryServer') -ErrorAction SilentlyContinue)
 if($existing.Count){
  if($game -eq 'ark-asa'){return 'prepared-on-disk-active-game'}
  throw 'A dedicated server already runs on this PC. Stop it before launching another.'
 }
 if($game -eq 'ark-asa'){
  $currentTotal=[Math]::Round([double](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory/1GB,2)
  $currentAvailable=Get-FreeRamGB
  $policy=Get-ArkMemoryPolicy $currentTotal $currentAvailable $minimumRuntimeGB
  if(!$policy.canStart){
   Write-Log ('ARK launch deferred: total RAM '+$currentTotal+' GB / free '+$currentAvailable+' GB. Requires '+$policy.startTotalGB+' GB total and '+$policy.startFreeGB+' GB free for automatic startup.')
   return 'prepared-on-disk-waiting-for-memory'
  }
 }
 $proc=Start-Process -FilePath $exe -ArgumentList $arguments -WorkingDirectory $dir -PassThru -ErrorAction Stop
 Start-Sleep -Seconds 8
 $proc.Refresh()
 if($proc.HasExited){throw ('Game process exited during startup; exit code '+$proc.ExitCode)}
 $status=@{schema='cmd-hosting/runtime-start-v1';serverId=$serverId;gameKey=$game;processId=$proc.Id;startedAt=(Get-Date).ToUniversalTime().ToString('o');processAliveAfter8Seconds=$true;networkVerified=$false;playerJoinVerified=$false}
 Json-New (Join-Path $dir 'cmdhosting-runtime-start.json') $status
 return 'process-started-network-unverified'
}
function Get-WorkshopUser(){
 if(Test-Path -LiteralPath $settings){
  $cfg=Json $settings
  if($cfg.PSObject.Properties['steamUser'] -and $cfg.steamUser){return [string]$cfg.steamUser}
 }
 if(Test-Path -LiteralPath $modsSettings){
  $cfg=Json $modsSettings
  if($cfg.PSObject.Properties['steamUser'] -and $cfg.steamUser){return [string]$cfg.steamUser}
 }
 throw 'Licensed Steam Workshop account not configured.'
}
function Install-DayZMods([string]$gameRoot,[string[]]$ids,[string]$steamExe,[string]$serverExe){
 if(!$ids.Count){return ''}
 $steamUser=Get-WorkshopUser
 $sync=Download-Official 'Sync-CMDDayZWorkshop.ps1' ($cloud+'/downloads/dayz-workshop.ps1') 'Managed mod junction expected.'
 return & $sync -ServerRoot $gameRoot -SteamCmdPath $steamExe -SteamUser $steamUser -ModIdList ($ids -join ',')
}

# Periodic DayZ Workshop updates for new, isolated rentals only.
# Never changes maps, saves, passwords or other machines.
function Sync-ManagedDayZ([string]$installationRoot,[string]$steamExe){
 if(!(Test-Path -LiteralPath $installationRoot -PathType Container)){return}
 if(Get-Process -Name 'DayZServer_x64' -ErrorAction SilentlyContinue){return}
 $rentals=@(Get-ChildItem -LiteralPath $installationRoot -Directory -ErrorAction SilentlyContinue | Select-Object -First 60)
 foreach($rental in $rentals){
  $folder=Join-Path $rental.FullName 'dayz'
  $marker=Join-Path $folder '.cmdhosting-initial-install.json'
  $pending=Join-Path $folder 'cmdhosting-content-pending.json'
  if(!(Test-Path -LiteralPath $marker -PathType Leaf) -or !(Test-Path -LiteralPath $pending -PathType Leaf)){continue}
  if(((Get-Item -LiteralPath $folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){continue}
  $id=Join-Path $folder 'DayZServer_x64.exe'
  if(!(Test-Path -LiteralPath $id -PathType Leaf)){continue}
  try{
   $m=Json $marker
   $p=Json $pending
   if($m.contentPrepared -ne $true -or $m.gameKey -ne 'dayz' -or [string]$m.serverId -cne $rental.Name){continue}
   if($p.gameKey -ne 'dayz' -or [string]$p.serverId -cne $rental.Name){continue}
   $mods=@($p.modIds|Where-Object {$_})
   if(!$mods.Count){continue}
   if($mods.Count -gt 100 -or @($mods|Where-Object {$_ -notmatch '^[1-9][0-9]{0,12}$'}).Count){continue}
   $stateFile=Join-Path $folder '.cmdhosting-modsync-state.json'
   if(Test-Path -LiteralPath $stateFile){
    $state=Json $stateFile
    if($state.lastAttempt){
     $age=((Get-Date).ToUniversalTime()-[datetime]$state.lastAttempt).TotalMinutes
     if($age -lt 180){continue}
    }
   }
   [void](Install-DayZMods $folder $mods $steamExe $id)
   $new=@{lastAttempt=(Get-Date).ToUniversalTime().ToString('o');state='downloaded_on_disk';
     modIds=@($mods);nextCheckMinutes=180;serverRestarted=$false;runtimeVerified=$false}
   $temp=$stateFile+'.tmp'
   [IO.File]::WriteAllText($temp,(ConvertTo-Json -InputObject $new)+[Environment]::NewLine,([Text.UTF8Encoding]::new($false)))
   Move-Item -LiteralPath $temp -Destination $stateFile -Force
   Write-Log ('Workshop updated for a managed DayZ rental '+$rental.Name+' (server restart remains subject to maintenance).')
  }catch{
   Write-Log ('Managed DayZ Workshop update deferred for '+$rental.Name+': '+$_.Exception.Message)
  }
  return # Bound the SteamCMD workload to one rental per 10-minute tick.
 }
}

if($Diagnose){
 Write-Host 'CMD Hosting Rental Worker V2 — diagnostic local (aucun serveur modifie)'
 $scheduled=Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
 $settingsExists=Test-Path -LiteralPath $settings -PathType Leaf
 $scriptExists=Test-Path -LiteralPath $worker -PathType Leaf
 $paired=(Test-Path -LiteralPath $secretFile -PathType Leaf) -or (Test-Path -LiteralPath $portableToken -PathType Leaf)
 $steamPresent=$false
 try{$null=Get-Steam;$steamPresent=$true}catch{}
 $configValid=$false;$node=''
 if($settingsExists){
  try{
   $cfg=Json $settings
   $node=[string]$cfg.nodeId
   $null=Valid-Root ([string]$cfg.installRoot)
   $configValid=($cfg.ownerPublisherTermsApproved -eq $true) -and
    ([string]$cfg.agentId -match '^host-[a-f0-9-]{36}$') -and
    ($node -match '^[A-Za-z0-9][A-Za-z0-9._:-]{2,110}$') -and
    ([IO.Path]::GetFileName([string]$cfg.steamCmdPath) -ieq 'steamcmd.exe') -and
    (Test-Path -LiteralPath ([string]$cfg.steamCmdPath) -PathType Leaf)
  }catch{Write-Host ('Config invalide : '+$_.Exception.Message)}
 }
 $cloudReachable=$false
 try{$probe=Invoke-WebRequest -UseBasicParsing -Uri ($cloud+'/health') -TimeoutSec 12;$cloudReachable=$probe.StatusCode -eq 200}catch{}
 $ready=[bool]$scheduled -and $scriptExists -and $paired -and $steamPresent -and $configValid -and $cloudReachable
 Write-Host ('Agent V5 identifiable : '+[bool](Existing-Node))
 Write-Host ('Worker programme : '+[bool]$scheduled)
 Write-Host ('Fichier worker : '+$scriptExists)
 Write-Host ('Configuration valide : '+$configValid)
 Write-Host ('Association machine : '+$paired)
 Write-Host ('SteamCMD disponible : '+$steamPresent)
 Write-Host ('Cloud accessible : '+$cloudReachable)
 $runtimeRegistryReady=$false
 $runtimeRegistryReason='Mods Agent non configure'
 if(Test-Path -LiteralPath $modsSettings -PathType Leaf){
  try{
   $modcfg=Json $modsSettings
   if($modcfg.PSObject.Properties['serversFile'] -and $modcfg.serversFile){
    $serverListPath=[string]$modcfg.serversFile
    if(Test-Path -LiteralPath $serverListPath -PathType Leaf){
     $serverList=Json $serverListPath
     if($serverList.PSObject.Properties['servers']){
      $runtimeRegistryReady=$true
      $runtimeRegistryReason='Registre des serveurs disponible'
     }else{$runtimeRegistryReason='Format du registre non reconnu'}
    }else{$runtimeRegistryReason='Fichier de registre introuvable'}
   }else{$runtimeRegistryReason='Chemin du registre absent'}
  }catch{$runtimeRegistryReason='Registre illisible ou invalide'}
 }
 Write-Host ('Registre de gestion des serveurs : '+$runtimeRegistryReady+' ('+$runtimeRegistryReason+')')
 Write-Host ('Worker pret a traiter une commande autorisee : '+$ready)
 if($node){Write-Host ('Node ID (non secret) : '+$node)}
 Write-Host 'Le diagnostic ne prouve ni location validee ni serveur de jeu demarre.'
 if(!$ready){Write-Host 'ACTION : terminer l installation du worker puis executer -Once.';exit 2}
 exit 0
}
if($AuthorizeBeta){
 $cfg=Json $settings
 if($cfg.ownerPublisherTermsApproved -ne $true){throw 'Publisher terms not approved.'}
 $code=$env:CMD_HOSTING_BETA_GRANT
 Remove-Item Env:CMD_HOSTING_BETA_GRANT -ErrorAction SilentlyContinue
 if(!$code){$code=Read-Host 'Code unique CMD Hosting beta'}
 if($code -notmatch '^[A-Za-z0-9_-]{32,128}$'){throw 'Invalid authorization code.'}
 try{$response=Api '/v1/provisioning/worker/beta-redeem' @{nodeId=[string]$cfg.nodeId;code=$code}}
 finally{$code=$null}
 if(!$response.ok -or !$response.workerAuthorized){throw 'Beta worker authorization refused.'}
 Write-Log 'Free beta authorization confirmed for this machine.'
 exit 0
}
if($Update){
 if(!$PSCommandPath -or !(Test-Path -LiteralPath $worker -PathType Leaf) -or !(Test-Path -LiteralPath $settings -PathType Leaf)){throw 'Existing worker not found; use Install first.'}
 if([IO.Path]::GetFullPath($PSCommandPath) -ieq [IO.Path]::GetFullPath($worker)){throw 'Run Update from a separately downloaded worker file.'}
 $updateLock=$null
 try{
  $updateLock=[IO.File]::Open((Join-Path $workerHome 'worker.lock'),'OpenOrCreate','ReadWrite','None')
  $parseErrors=$null;$parseTokens=$null
  [void][System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath,[ref]$parseTokens,[ref]$parseErrors)
  if($parseErrors -and $parseErrors.Count){throw 'Replacement worker has syntax errors.'}
  $backup=$worker+'.before-update-'+(Get-Date -Format 'yyyyMMddHHmmssfff')+'.bak'
  Copy-Item -LiteralPath $worker -Destination $backup -ErrorAction Stop
  $temp=$worker+'.update.tmp'
  Copy-Item -LiteralPath $PSCommandPath -Destination $temp -Force -ErrorAction Stop
  Move-Item -LiteralPath $temp -Destination $worker -Force -ErrorAction Stop
  Write-Log 'Worker updated; existing settings, pairing, scheduled task and game files preserved.'
 }finally{if($updateLock){$updateLock.Dispose()}}
 exit 0
}
if($Install){
 if(Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue){
  $configured=$false
  if((Test-Path -LiteralPath $worker -PathType Leaf) -and (Test-Path -LiteralPath $settings -PathType Leaf)){
   try{
    $existing=Json $settings
    $configured=($existing.ownerPublisherTermsApproved -eq $true) -and
     ([string]$existing.agentId -match '^host-[a-f0-9-]{36}$') -and
     ([IO.Path]::GetFileName([string]$existing.steamCmdPath) -ieq 'steamcmd.exe') -and
     (Test-Path -LiteralPath ([string]$existing.steamCmdPath) -PathType Leaf) -and
     ((Test-Path -LiteralPath $secretFile -PathType Leaf) -or (Test-Path -LiteralPath $portableToken -PathType Leaf))
   }catch{$configured=$false}
  }
  if(!$configured){throw 'Worker planifie mais configuration incomplete : lancer -Diagnose. Aucun fichier existant ne sera ecrase.'}
  Write-Log 'Worker existant et configure : tache Windows conservee. Utiliser -Update pour appliquer une nouvelle version.'
  exit 0
 }
 $steam=Get-Steam -Bootstrap
 $root=Valid-Root 'C:\CMD-Servers'
 One-Time-Pair
 $id=New-AgentId
 $node=Existing-Node
 if(Get-Variable -Name pairedBetaNode -Scope Script -ErrorAction SilentlyContinue){$node=$script:pairedBetaNode}
 if(!$node){$node=$id}
 $local=@{agentId=$id;nodeId=$node;installRoot=$root;steamCmdPath=$steam;
  ownerPublisherTermsApproved=$false;contentVersion='2.0'}
 Write-Host 'Autoriser seulement les futures locations PC verifiees et sous reserve des conditions editeurs ?'
 $ok=Read-Host 'Entrer O pour accepter'
 if($ok -notin @('O','o','Oui','oui')){throw 'Publisher license terms not approved.'}
 $local.ownerPublisherTermsApproved=$true
 $steamUser=Read-Host 'Compte Steam disposant de DayZ pour telechargements (facultatif ; aucun mot de passe)'
 if($steamUser){
  if($steamUser -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$'){throw 'Invalid Steam account name.'}
  $local.steamUser=$steamUser
  $login=Start-Process -FilePath $steam -ArgumentList @('+login',$steamUser,'+quit') -WorkingDirectory (Split-Path -Parent $steam) -Wait -PassThru
  if($login.ExitCode -ne 0){throw 'Steam login not completed.'}
 }
 [IO.File]::WriteAllText($settings,(ConvertTo-Json $local)+[Environment]::NewLine,([Text.UTF8Encoding]::new($false)))
 if($PSCommandPath -ne $worker){Copy-Item -LiteralPath $PSCommandPath -Destination $worker -ErrorAction Stop}
 $exe=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
 $a=New-ScheduledTaskAction -Execute $exe -Argument ('-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$worker+'" -Once')
 $atLogon=New-ScheduledTaskTrigger -AtLogOn -User ([Security.Principal.WindowsIdentity]::GetCurrent().Name)
 $every10=New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(2)) -RepetitionInterval (New-TimeSpan -Minutes 10) -RepetitionDuration (New-TimeSpan -Days 3650)
 $principal=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
 $options=New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 7)
 Register-ScheduledTask -TaskName $task -Action $a -Trigger @($atLogon,$every10) -Principal $principal -Settings $options -Description 'Isolated verified paid PC rentals only'|Out-Null
 Write-Log ('Worker installed. Owner must authorize agent '+$id+' for rental node '+$node+' in cloud.')
 exit 0
}
if(!$Once){throw 'Use -Install, -Diagnose, -Update, or -Once.'}
$lock=$null;$job=$null;$conf=$null
try{$lock=[IO.File]::Open((Join-Path $workerHome 'worker.lock'),'OpenOrCreate','ReadWrite','None')}
catch{Write-Log 'Worker already running; no duplicate started.';exit 0}
try{
 $conf=Json $settings
 if($conf.ownerPublisherTermsApproved -ne $true){throw 'Publisher terms not approved.'}
 $root=Valid-Root ([string]$conf.installRoot)
 $steam=[string]$conf.steamCmdPath
 if([IO.Path]::GetFileName($steam) -ine 'steamcmd.exe' -or !(Test-Path -LiteralPath $steam -PathType Leaf)){throw 'SteamCMD missing.'}
 $ramGB=[math]::Round([double](Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB,1)
 $diskGB=[math]::Round([double](Get-PSDrive -Name $root.Substring(0,1)).Free/1GB,1)
 $heart=Api '/v1/agents/heartbeat' @{
   agentId=[string]$conf.agentId;role='host';version='rental-worker-v2.5';serverCount=0}
 if(!$heart.heartbeatAccepted){throw 'CMD Hosting cloud did not acknowledge this authorized machine.'}
 Sync-ManagedDayZ $root $steam
 if(@(Get-Process -Name @('DayZServer_x64','ArkAscendedServer','ShooterGameServer','ArmaReforgerServer','arma3server_x64','7DaysToDieServer','PalServer','PalServer-Win64-Shipping','FactoryServer') -ErrorAction SilentlyContinue).Count){Write-Log 'A dedicated game is active; next install deferred to protect players and ports.';exit 0}
 $reply=Api '/v1/provisioning/agent/claim' @{nodeId=[string]$conf.nodeId}
 if(!$reply.ok){throw 'Cloud refused provisioning claim.'}
 if(!$reply.PSObject.Properties['job'] -or !$reply.job){Write-Log 'No authorized rental work available.';exit 0}
 $job=$reply.job
 $names=@{dayz='DayZ';'ark-asa'='ARK Ascended';'ark-survival-ascended'='ARK Ascended';'arma-reforger'='Arma Reforger';'7dtd'='7 Days to Die';palworld='Palworld'}
 $key=[string]$job.gameKey
 if(!$names.ContainsKey($key)){throw 'Game not allowed on Windows rental worker.'}
 if($job.platform -notin @('pc','crossplay') -or [string]$job.action -ne 'install_steamcmd_in_isolated_rental_directory'){throw 'Invalid job platform or command.'}
 $serverId=[string]$job.serverId
 if($serverId -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{2,63}$'){throw 'Invalid server identifier.'}
 $slots=[int]$job.slots
 if($slots -lt 1 -or $slots -gt 200){throw 'Invalid rental slot count.'}
 $isArk=$key -in @('ark-asa','ark-survival-ascended')
 if($isArk){
  $available=Get-FreeRamGB
  $policy=Get-ArkMemoryPolicy $ramGB $available ([double]$job.minimumRamGB)
  if(!$policy.canPrepare){throw ('ARK preparation requires '+$policy.installTotalGB+' GB total and '+$policy.installFreeGB+' GB free. No installation attempted.')}
  if(!$policy.canStart){Write-Log 'ARK binaries/config preparation authorized; automatic startup will require a separate fresh RAM check.'}
 }elseif($ramGB -lt [double]$job.minimumRamGB){throw 'Not enough RAM for this game. Future dedicated server required.'}
 if($diskGB -lt [double]$job.minimumFreeGB){throw 'Not enough disk space for this game.'}
 $slug=@{dayz='dayz';'ark-asa'='ark-asa';'ark-survival-ascended'='ark-asa';'arma-reforger'='arma-reforger';'7dtd'='7dtd';palworld='palworld'}[$key]
 $folder=Join-Path (Join-Path $root $serverId) $slug
 if((Test-Path -LiteralPath $folder) -and @(Get-ChildItem -LiteralPath $folder -Force).Count){throw 'Files already present; refusing to overwrite a rental.'}
 $installScript=Download-Official 'Install-CMDGameServer.ps1' ($cloud+'/downloads/game-installer.ps1') 'AcceptPublisherTerms'
 $steamLogin=@{}
 if($key -eq 'dayz' -and $conf.PSObject.Properties['steamUser'] -and $conf.steamUser){$steamLogin=@{SteamUser=[string]$conf.steamUser}}
 & $installScript -Game $names[$key] -ServerId $serverId -InstallRoot $root -SteamCmdPath $steam -Install -AcceptPublisherTerms @steamLogin
 if($LASTEXITCODE -and $LASTEXITCODE -ne 0){throw 'Official installer returned an error.'}
 $exe=Join-Path $folder ([string]$job.expectedExecutable).Replace('/','\')
 if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Binary verification failed.'}
 $validation=Json (Join-Path $folder 'cmdhosting-steam-validation.json')
 if($validation.schema -cne 'cmd-hosting/steam-validation-v1' -or $validation.steamValidated -ne $true -or [string]$validation.appId -cne [string]$job.steamAppId -or [int]$validation.manifestStateFlags -ne 4){throw 'Complete Steam file validation receipt missing or wrong game.'}
 $manifest=Join-Path (Join-Path $folder 'steamapps') ('appmanifest_'+[string]$validation.appId+'.acf')
 if((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash.ToLowerInvariant() -cne [string]$validation.manifestSha256){throw 'Steam manifest changed after validation.'}
 $canon=if($key -eq 'ark-survival-ascended'){'ark-asa'}else{$key}
 Json-New (Join-Path $folder '.cmdhosting-initial-install.json') @{
  serverId=$serverId;gameKey=$canon;binaryVerified=$true;contentPrepared=$false;jobId=[string]$job.jobId}
 $contentScript=Download-Official 'Configure-CMDGameContent.ps1' ($cloud+'/downloads/game-content.ps1') 'cmdhosting-content-pending'
 $mapId=[string]$job.mapId
 if(!$mapId){throw 'Cloud returned no validated game map.'}
 $ids=@($job.modIds|Where-Object {$_})
 if($canon -eq 'dayz'){
  $terrainIds=@{namalsk=@('2289456201','2289461232');'namalsk-hardcore'=@('2289456201','2289461232');deerisle=@('1559212036','1602372402');'takistan-plus'=@('1559212036','2545327648','2563233742');'lux-redux'=@('1559212036','2545327648','3371742728')}
  if($terrainIds.ContainsKey($mapId)){$ids=@(@($terrainIds[$mapId])+@($ids)|Select-Object -Unique)}
 }
 if($canon -eq 'dayz'){
  if($mapId -in @('chernarusplus','livonia','sakhal','nasdara')){
   $official=Download-Official 'Install-CMDOfficialDayZMission.ps1' ($cloud+'/downloads/dayz-official-mission.ps1') 'official Bohemia mission files'
   & $official -ServerRoot $folder -MapId $mapId -Slots $slots
  }elseif(!(Test-Path -LiteralPath (Join-Path $folder 'serverDZ.cfg'))){
   $body=@('hostname = "CMD Hosting";','password = "";',('maxPlayers = '+$slots+';'),'verifySignatures = 2;','steamQueryPort = 27016;','class Missions { class DayZ { template = "dayzOffline.chernarusplus"; }; };') -join [Environment]::NewLine
   [IO.File]::WriteAllText((Join-Path $folder 'serverDZ.cfg'),$body,([Text.UTF8Encoding]::new($false)))
  }
 }
 $terrainArgs=''
 if($canon -eq 'dayz' -and $mapId -in @('namalsk','namalsk-hardcore','deerisle','takistan-plus','lux-redux')){
  $steamUser=Get-WorkshopUser
  $null=Download-Official 'Sync-CMDDayZWorkshop.ps1' ($cloud+'/downloads/dayz-workshop.ps1') 'Managed mod junction expected.'
  $terrain=Download-Official 'Install-CMDDayZTerrain.ps1' ($cloud+'/downloads/dayz-terrain.ps1') 'Workshop terrain'
  $terrainArgs=& $terrain -MapId $mapId -ServerRoot $folder -SteamCmdPath $steam -SteamUser $steamUser -NonInteractive
 }
 $approved=($job.publisherEntitlementApproved -eq $true)
 & $contentScript -GameKey $canon -ServerId $serverId -ServerRoot $folder -MapId $mapId -ModIds $ids -Slots $slots -Platform ([string]$job.platform) -Apply -PublisherEntitlementApproved:$approved
 $initial=Json (Join-Path $folder '.cmdhosting-initial-install.json')
 if($initial.contentPrepared -ne $true){throw 'Map content was not prepared.'}
 $args=''
 if($canon -eq 'dayz'){
  $extra=@($ids|Where-Object {$terrainArgs -notmatch ('@CMD_'+[regex]::Escape([string]$_)+'(?:;|"$)')})
  $additional=if($extra.Count){Install-DayZMods $folder $extra $steam $exe}else{''}
  $parts=@(@($terrainArgs,$additional)|Where-Object {$_}|ForEach-Object {$_.Trim() -replace '^[-]mod="','' -replace '"$',''})
  if($parts.Count){$args='-mod="'+($parts -join ';')+'"'}
 }
 if($canon -eq 'ark-asa'){
  $data=Json (Join-Path $folder 'cmdhosting-launch.json')
  $args=@($data.arguments) -join ' '
 }
 $registeredArgs=$args
 if($canon -eq 'dayz'){$registeredArgs='-config=serverDZ.cfg -profiles=profiles -dologs -adminlog -netlog '+$args}
 if($canon -eq 'arma-reforger'){$registeredArgs='-config config.json -profile profiles -maxFPS 60'}
 if($canon -eq '7dtd'){$registeredArgs='-configfile=cmdhosting-serverconfig.xml -dedicated -batchmode -nographics'}
 if($canon -eq 'palworld'){$launch=Json (Join-Path $folder 'cmdhosting-launch.json');$registeredArgs=@($launch.arguments) -join ' '}
 $registered=Register-NewRental $folder $canon $serverId $registeredArgs
 Write-Log ('New server registry status: '+$registered)
 if($registered -ne 'new-rental-added-with-backup' -and $registered -ne 'existing-rental-entry-preserved'){
  throw ('Server binaries installed but Dashboard runtime registration failed: '+$registered+'. Check Mods Agent configuration before marking this rental ready.')
 }
 $startup=Start-NewRental $folder $canon $serverId $args ([double]$job.minimumRamGB)
 Write-Log ('New rental startup status: '+$startup)
 $runtime=$null
 if($startup -eq 'process-started-network-unverified'){$runtime=Json (Join-Path $folder 'cmdhosting-runtime-start.json')}
 $payload=@{nodeId=[string]$conf.nodeId;jobId=[string]$job.jobId;resultCode='content_prepared';fileVerification=$validation}
 if($runtime){$payload.runtimeVerification=$runtime}
 $report=Api '/v1/provisioning/agent/report' $payload
 if(!$report.ok){throw 'Cloud did not confirm game/map content preparation.'}
 if($startup -like 'prepared-on-disk-*'){
  Write-Log ('Binaries and map configuration prepared for '+$canon+'. Instance intentionally left STOPPED; no runtime, network or mod-download verification claimed.')
 }else{
  Write-Log ('Binaries and initial map prepared for '+$canon+'. Server startup and external connectivity not yet verified.')
 }
}catch{
 Write-Log ('Rental requires attention: '+$_.Exception.Message)
 if($job -and $job.jobId -and $conf){
  try{[void](Api '/v1/provisioning/agent/report' @{nodeId=[string]$conf.nodeId;jobId=[string]$job.jobId;resultCode='needs_attention'})}catch{}
 }
 exit 1
}finally{if($lock){$lock.Dispose()}}
