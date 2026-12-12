#requires -version 5.1
# Owner-local installer. Never called by an Internet-facing API.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateSet('dayz','ark-asa','ark-ase','arma-reforger','arma-3','7dtd','palworld','satisfactory','conan-exiles')][string]$GameKey,
 [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9_-]{2,63}$')][string]$ServerId,
 [Parameter(Mandatory=$true)][string]$InstallRoot,
 [ValidateRange(4,100)][ValidateScript({$_ % 2 -eq 0})][int]$Slots=4,
 [ValidateSet('pc','crossplay')][string]$Platform='pc',
 [ValidatePattern('^[a-z0-9-]*$')][string]$MapId='',
 [switch]$AcceptPublisherTerms,[switch]$Start,[switch]$PublisherEntitlementApproved,
 [string]$ModIdList='', [string]$CustomMapValue='',
 [ValidatePattern('^$|^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$')][string]$SteamUser=''
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Install-Stage([string]$stage){[Console]::WriteLine('CMD_LOCAL_STAGE:'+ $stage)}
Install-Stage 'preflight'
if(!$AcceptPublisherTerms){throw 'Publisher license acceptance is required.'}
$base=[IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
if($base -notmatch '^[A-Za-z]:\\' -or $base -match '^[A-Za-z]:\\$' -or $base -match '(?i)^[a-z]:\\(Windows|Users|Program Files( \(x86\))?|ProgramData)(\\|$)'){throw 'Invalid dedicated local install root.'}
$names=@{dayz='DayZ';'ark-asa'='ARK Ascended';'ark-ase'='ARK Evolved';'arma-reforger'='Arma Reforger';'arma-3'='Arma 3';'7dtd'='7 Days to Die';palworld='Palworld';satisfactory='Satisfactory';'conan-exiles'='Conan Exiles'}
$exes=@{dayz='DayZServer_x64.exe';'ark-asa'='ShooterGame\Binaries\Win64\ArkAscendedServer.exe';'ark-ase'='ShooterGame\Binaries\Win64\ShooterGameServer.exe';'arma-reforger'='ArmaReforgerServer.exe';'arma-3'='arma3server_x64.exe';'7dtd'='7DaysToDieServer.exe';palworld='PalServer.exe';satisfactory='FactoryServer.exe';'conan-exiles'='ConanSandboxServer.exe'}
$auto=@('dayz','ark-asa','arma-reforger','7dtd','palworld')
if($Platform -eq 'crossplay' -and $GameKey -notin @('ark-asa','arma-reforger','7dtd','palworld')){throw 'Crossplay not approved for this installer.'}
if($GameKey -eq '7dtd' -and $Platform -eq 'crossplay' -and $Slots -gt 8){throw 'Crossplay limited to 8 players.'}
if($Start -and $GameKey -notin $auto){throw 'This game requires its own setup before starting.'}
$dir=Join-Path (Join-Path $base $ServerId) $GameKey
$tools=Join-Path $base 'tools'
$steamDir=Join-Path $tools 'steamcmd'
foreach($p in @($base,$tools,$steamDir,(Join-Path $base $ServerId),$dir)){
 if(Test-Path -LiteralPath $p){if(((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Linked install directory refused.'}}
}
$running=@('DayZServer_x64','ArkAscendedServer','ShooterGameServer','ArmaReforgerServer','arma3server_x64','7DaysToDieServer','PalServer','PalServer-Win64-Shipping','FactoryServer','ConanSandboxServer','ConanSandboxServer-Win64-Shipping')
if(@(Get-Process -Name $running -ErrorAction SilentlyContinue).Count){throw 'Stop the active dedicated server before installing another.'}
Install-Stage 'steamcmd'
$steam=Join-Path $steamDir 'steamcmd.exe'
if(!(Test-Path -LiteralPath $steam -PathType Leaf)){
 New-Item -ItemType Directory -Force -Path $steamDir|Out-Null
 $tmp=Join-Path ([IO.Path]::GetTempPath()) ('cmd-steam-'+[guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $tmp|Out-Null
 try{
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  $zip=Join-Path $tmp 'steamcmd.zip'
  Invoke-WebRequest -UseBasicParsing -Uri 'https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip' -OutFile $zip -TimeoutSec 120
  Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $tmp 'unpacked')
  Copy-Item -LiteralPath (Join-Path $tmp 'unpacked\steamcmd.exe') -Destination $steam -ErrorAction Stop
 }finally{Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue}
}
$installer=Join-Path $PSScriptRoot 'Install-CMDGameServer.ps1'
$loginArgs=@{}
if($SteamUser){$loginArgs=@{SteamUser=$SteamUser;InteractiveSteamLogin=$true}}
Install-Stage 'game-download'
& $installer -Game $names[$GameKey] -ServerId $ServerId -InstallRoot $base -SteamCmdPath $steam -Install -AcceptPublisherTerms @loginArgs
$receipt=Get-Content -LiteralPath (Join-Path $dir 'cmdhosting-steam-validation.json') -Raw -Encoding UTF8|ConvertFrom-Json
if($receipt.schema -ne 'cmd-hosting/steam-validation-v1' -or $receipt.steamValidated -ne $true){throw 'Steam validation receipt missing.'}
$exe=Join-Path $dir $exes[$GameKey]
if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Expected dedicated binary not found.'}
if($GameKey -notin $auto){Write-Host 'Official files installed. Game-specific setup and player capacity still need verification.';return}
$utf8=[Text.UTF8Encoding]::new($false)
$marker=Join-Path $dir '.cmdhosting-initial-install.json'
if(Test-Path -LiteralPath $marker){throw 'Existing install marker cannot be overwritten.'}
[IO.File]::WriteAllText($marker,(@{serverId=$ServerId;gameKey=$GameKey;binaryVerified=$true;contentPrepared=$false}|ConvertTo-Json),$utf8)
if($GameKey -eq 'dayz' -and !(Test-Path -LiteralPath (Join-Path $dir 'serverDZ.cfg'))){
 $cfg='hostname = "CMD Hosting"; password = ""; maxPlayers = '+$Slots+'; verifySignatures = 2; forceSameBuild = 1; class Missions { class DayZ { template = "dayzOffline.chernarusplus"; }; };'
 # Keep each directive on its own line for the content configurator.
 $cfg=$cfg.Replace('; ',';'+[Environment]::NewLine)
 [IO.File]::WriteAllText((Join-Path $dir 'serverDZ.cfg'),$cfg,$utf8)
}
if($GameKey -eq 'dayz' -and (!$MapId -or $MapId -in @('chernarusplus','livonia','sakhal','nasdara'))){
 $official=if($MapId){$MapId}else{'chernarusplus'}
 & (Join-Path $PSScriptRoot 'Install-CMDOfficialDayZMission.ps1') -ServerRoot $dir -MapId $official -Slots $Slots
}
$terrainArgs=''
if($GameKey -eq 'dayz' -and $MapId -in @('namalsk','namalsk-hardcore','deerisle','takistan-plus','lux-redux','the-moon')){
 if(!$SteamUser){throw 'A licensed Steam account is required for DayZ Workshop; choose it before installation.'}
 Install-Stage 'workshop'
 $terrain=& (Join-Path $PSScriptRoot 'Install-CMDDayZTerrain.ps1') -MapId $MapId -ServerRoot $dir -SteamCmdPath $steam -SteamUser $SteamUser
 if($MapId -eq 'the-moon'){
  $terrainArgs=$terrain.LaunchArgs
  $CustomMapValue=$terrain.Mission
 }else{$terrainArgs=$terrain}
}
$mods=@($ModIdList -split ',' | Where-Object {$_})
if($GameKey -eq 'dayz' -and $mods.Count){
 if(!$SteamUser){throw 'DayZ Workshop needs a licensed Steam account.'}
 $extra=@($mods|Where-Object {$terrainArgs -notmatch ('@CMD_'+[regex]::Escape([string]$_)+'(?:;|"$)')})
 if($extra.Count){
  Install-Stage 'workshop'
  $extraArgs=& (Join-Path $PSScriptRoot 'Sync-CMDDayZWorkshop.ps1') -ServerRoot $dir -SteamCmdPath $steam -SteamUser $SteamUser -ModIdList ($extra -join ',') -InteractiveSteamLogin
  $parts=@(@($terrainArgs,$extraArgs)|Where-Object {$_}|ForEach-Object {$_.Trim() -replace '^[-]mod="','' -replace '"$',''})
  $terrainArgs='-mod="'+($parts -join ';')+'"'
 }
}
Install-Stage 'configuration'
$configurator=Join-Path $PSScriptRoot 'Configure-CMDGameContent.ps1'
& $configurator -GameKey $GameKey -ServerId $ServerId -ServerRoot $dir -MapId $MapId -ModIds $mods -CustomMapValue $CustomMapValue -Slots $Slots -Platform $Platform -Apply -PublisherEntitlementApproved:$PublisherEntitlementApproved
if($GameKey -eq 'dayz' -and $terrainArgs){
 $ids=@([regex]::Matches($terrainArgs,'@CMD_([1-9][0-9]{0,12})')|ForEach-Object {$_.Groups[1].Value}|Select-Object -Unique)
 $maintenance=@{schema='cmd-hosting/dayz-workshop-v1';serverId=$ServerId;gameRoot=$dir;steamCmdPath=$steam;steamUser=$SteamUser;modIds=@($ids);intervalMinutes=180}
 [IO.File]::WriteAllText((Join-Path $dir 'cmdhosting-workshop.json'),($maintenance|ConvertTo-Json -Depth 6),$utf8)
 # Owner-confirmed local server creation also enables periodic mod maintenance.
 $maintScript=Join-Path $PSScriptRoot 'Sync-CMDLocalWorlds.ps1'
 try{
  $taskSuffix=([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($base))).Replace('=','').Replace('+','-').Replace('/','_')
  $taskName='CMDHostingWorkshop-'+$taskSuffix
  if(!(Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)){
   $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
   $action=New-ScheduledTaskAction -Execute $ps -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$maintScript+'" -InstallRoot "'+$base+'"')
   $trigger=New-ScheduledTaskTrigger -Once -At ((Get-Date).AddMinutes(5)) -RepetitionInterval (New-TimeSpan -Hours 3) -RepetitionDuration (New-TimeSpan -Days 3650)
   $principal=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
   Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings (New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable) -Description 'Update managed DayZ mods while stopped, never wipe or force restart'|Out-Null
  }
  Write-Host 'Periodic Workshop maintenance configured (three hours; server must be stopped).'
 }catch{Write-Warning ('Automatic maintenance not enabled: '+$_.Exception.Message)}

}
if(!$Start){return}
if(@(Get-Process -Name $running -ErrorAction SilentlyContinue).Count){throw 'Another dedicated game became active; start deferred.'}
$argsLine=switch($GameKey){
 'dayz'{('-config=serverDZ.cfg -port=2302 -profiles=profiles -dologs -adminlog -netlog '+$terrainArgs).Trim()}
 'arma-reforger'{'-config config.json -profile profiles -maxFPS 60'}
 '7dtd'{'-configfile=cmdhosting-serverconfig.xml -dedicated -batchmode -nographics'}
 default{ $launch=Get-Content -LiteralPath (Join-Path $dir 'cmdhosting-launch.json') -Raw -Encoding UTF8|ConvertFrom-Json; @($launch.arguments) -join ' ' }
}
Install-Stage 'startup'
$proc=Start-Process -FilePath $exe -ArgumentList $argsLine -WorkingDirectory $dir -PassThru
Start-Sleep -Seconds 8
$proc.Refresh()
if($proc.HasExited){throw ('Dedicated server exited during startup: '+$proc.ExitCode)}
$runtime=@{schema='cmd-hosting/runtime-start-v1';serverId=$ServerId;gameKey=$GameKey;processId=$proc.Id;startedAt=(Get-Date).ToUniversalTime().ToString('o');processAliveAfter8Seconds=$true;networkVerified=$false;playerJoinVerified=$false}
[IO.File]::WriteAllText((Join-Path $dir 'cmdhosting-runtime-start.json'),($runtime|ConvertTo-Json),$utf8)
Install-Stage 'runtime-verified'
Write-Host 'Dedicated process started. Internet access and player join remain unverified.'
