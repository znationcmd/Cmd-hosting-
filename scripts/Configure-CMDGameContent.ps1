#requires -version 5.1
# CMD Hosting first-install content. Never touches existing rentals or saves.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateSet('dayz','ark-asa','arma-reforger','7dtd','palworld')][string]$GameKey,
 [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9_-]{2,63}$')][string]$ServerId,
 [Parameter(Mandatory=$true)][string]$ServerRoot,
 [string]$MapId='', [string[]]$ModIds=@(), [int]$Slots=10,
 [switch]$Apply,[switch]$PublisherEntitlementApproved,
 [ValidateSet('pc','crossplay')][string]$Platform='pc',
 [string]$CustomMapValue=''
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($ServerRoot).TrimEnd('\')
if($root -notmatch '^[A-Za-z]:\\' -or $root -match '^[A-Za-z]:\\$' -or !(Test-Path -LiteralPath $root -PathType Container)){throw 'Invalid isolated server directory.'}
if($root -match '(?i)^[a-z]:\\(Windows|Users|Program Files( \(x86\))?|ProgramData)(\\|$)'){throw 'Protected system path.'}
if($Slots -lt 4 -or $Slots -gt 200 -or ($Slots % 2 -ne 0)){throw 'Invalid slot count.'}
if($GameKey -eq '7dtd' -and $Platform -eq 'crossplay' -and $Slots -gt 8){throw '7DTD crossplay supports at most 8 players.'}
if($GameKey -eq 'dayz' -and $Platform -ne 'pc'){throw 'DayZ PC is not a console server.'}
$slug=@{dayz='dayz';'ark-asa'='ark-asa';'arma-reforger'='arma-reforger';'7dtd'='7dtd';palworld='palworld'}[$GameKey]
if((Split-Path -Leaf $root) -ine $slug -or (Split-Path -Leaf (Split-Path -Parent $root)) -ine $ServerId){throw 'Directory is not owned by this rental.'}
$marker=Join-Path $root '.cmdhosting-initial-install.json'
if(!(Test-Path -LiteralPath $marker -PathType Leaf)){throw 'New-rental verified install marker is missing.'}
$claim=Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json
if([string]$claim.serverId -cne $ServerId -or [string]$claim.gameKey -cne $GameKey -or $claim.binaryVerified -ne $true){throw 'Unverified install marker.'}
if($claim.contentPrepared -eq $true){throw 'This rental is already configured: backups/update workflow required.'}
$expected=@{dayz='DayZServer_x64.exe';'ark-asa'='ShooterGame\Binaries\Win64\ArkAscendedServer.exe';
 'arma-reforger'='ArmaReforgerServer.exe';'7dtd'='7DaysToDieServer.exe';palworld='PalServer.exe'}[$GameKey]
if(!(Test-Path -LiteralPath (Join-Path $root $expected) -PathType Leaf)){throw 'Game binary missing.'}
foreach($part in @($root,(Split-Path -Parent $root),(Split-Path -Parent (Split-Path -Parent $root)))){
 if(((Get-Item -LiteralPath $part -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Symlink or junction in rental path.'}
}
$maps=@{
 dayz=@{chernarusplus='dayzOffline.chernarusplus';livonia='dayzOffline.enoch';sakhal='dayzOffline.sakhal';nasdara='dayzOffline.nasdara';namalsk='regular.namalsk';'namalsk-hardcore'='hardcore.namalsk';deerisle='empty.deerisle';'takistan-plus'='Offline.TakistanPlus';'lux-redux'='dayzOffline.Lux'}
 'ark-asa'=@{'the-island'='TheIsland_WP';'the-center'='TheCenter_WP';'scorched-earth'='ScorchedEarth_WP';
  aberration='Aberration_WP';extinction='Extinction_WP';ragnarok='Ragnarok_WP';
  valguero='Valguero_WP';astraeos='Astraeos_WP';'lost-colony'='LostColony_WP';dragontopia='Dragontopia_WP'}
 'arma-reforger'=@{'everon-conflict'='{ECC61978EDCC2B5A}Missions/23_Campaign.conf';
  'everon-gm'='{59AD59368755F41A}Missions/21_GM_Eden.conf';
  'arland-gm'='{2BBBE828037C6F4B}Missions/22_GM_Arland.conf';'kolguyev-gm'='{F45C6C15D31252E6}Missions/27_GM_Cain.conf';'everon-north-conflict'='{C700DB41F0C546E1}Missions/23_Campaign_NorthCentral.conf'}
 '7dtd'=@{navezgane='Navezgane';'random-world'='RWG'}
 palworld=@{'existing-world'='existing-world'}
}
$defaults=@{dayz='chernarusplus';'ark-asa'='the-island';'arma-reforger'='everon-conflict';'7dtd'='navezgane';palworld='existing-world'}
if(!$MapId){$MapId=$defaults[$GameKey]}
if($GameKey -eq 'dayz' -and $MapId -eq 'the-moon'){
 if($CustomMapValue -notmatch '^[A-Za-z0-9_-]+[.]moon$'){throw 'Verified The Moon mission name is required.'}
 $mapValue=$CustomMapValue
}elseif($MapId -eq 'community'){
 if(!$ModIds.Count){throw 'Community map requires its publisher mod IDs.'}
 if($GameKey -eq 'arma-reforger' -and $CustomMapValue -match '^\{[0-9A-Fa-f]{16}\}Missions/[A-Za-z0-9_./ -]+\.conf$' -and $CustomMapValue -notmatch '\.\.'){$mapValue=$CustomMapValue}
 elseif($GameKey -eq 'ark-asa' -and $CustomMapValue -match '^[A-Za-z0-9_]{2,100}$'){$mapValue=$CustomMapValue}
 else{throw 'Invalid publisher scenario or map launch name.'}
}else{
 if(!$maps[$GameKey].ContainsKey($MapId)){throw 'Wrong map for selected game.'}
 $mapValue=[string]$maps[$GameKey][$MapId]
}
if(@('sakhal','nasdara','lost-colony','astraeos','dragontopia') -contains $MapId -and !$PublisherEntitlementApproved){throw 'Publisher map entitlement not confirmed.'}
$mods=@($ModIds|Where-Object {$null -ne $_}|Select-Object -Unique)
if($mods.Count -gt 100){throw 'Too many mods.'}
foreach($id in $mods){
 if($GameKey -eq 'arma-reforger'){
  if([string]$id -notmatch '^[a-fA-F0-9]{16}$'){throw 'Invalid Bohemia mod GUID.'}
 }elseif($GameKey -eq 'dayz' -or $GameKey -eq 'ark-asa'){
  if([string]$id -notmatch '^[1-9][0-9]{0,12}$'){throw 'Invalid publisher mod ID.'}
 }else{throw 'No approved mod downloader available for this game.'}
}
if($MapId -eq 'astraeos' -and !$PublisherEntitlementApproved){throw 'Confirm the official Astraeos DLC entitlement.'}
$utf8=[Text.UTF8Encoding]::new($false)
function Save-NewJson([string]$filename,[object]$value){
 $dest=Join-Path $root $filename
 if(Test-Path -LiteralPath $dest){throw 'Existing content file must not be overwritten.'}
 [IO.File]::WriteAllText($dest,(ConvertTo-Json -InputObject $value -Depth 24)+[Environment]::NewLine,$utf8)
}
function Backup([string]$file){
 if(((Get-Item -LiteralPath $file -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Linked game config refused.'}
 $dest=$file+'.before-cmdhosting-'+(Get-Date -Format 'yyyyMMddHHmmssfff')+'.bak'
 Copy-Item -LiteralPath $file -Destination $dest -ErrorAction Stop
}
$plan=[ordered]@{schema='cmd-hosting/game-content-v1';gameKey=$GameKey;serverId=$ServerId;
 mapId=$MapId;mapValue=$mapValue;modIds=@($mods);
 mode=$(if($Apply){'apply'}else{'dry-run'});gameStarted=$false;
 modsVerified=$false;contentPrepared=$false;worldSavesPreserved=$true}
if(!$Apply){$plan|ConvertTo-Json -Depth 12;return}
if($GameKey -eq 'dayz'){
 $mission=Join-Path (Join-Path $root 'mpmissions') $mapValue
 if(!(Test-Path -LiteralPath $mission -PathType Container)){throw 'Mission missing; install authorized map/DLC first.'}
 foreach($relative in @('init.c','db\types.xml')){
  $required=Join-Path $mission $relative
  if(!(Test-Path -LiteralPath $required -PathType Leaf) -or (Get-Item -LiteralPath $required).Length -le 0){throw ('Incomplete DayZ map: missing '+$relative)}
 }
 try{[xml]$loot=Get-Content -LiteralPath (Join-Path $mission 'db\types.xml') -Raw -Encoding UTF8;if(!$loot.DocumentElement){throw 'Empty loot XML'}}catch{throw 'DayZ types.xml invalid.'}
 $cfg=Join-Path $root 'serverDZ.cfg'
 if(!(Test-Path -LiteralPath $cfg -PathType Leaf)){throw 'DayZ serverDZ.cfg missing.'}
 $body=Get-Content -LiteralPath $cfg -Raw -Encoding UTF8
 $rx='(?im)(template\s*=\s*")[^"]+("\s*;)'
 if([regex]::Matches($body,$rx).Count -ne 1){throw 'DayZ mission template must appear exactly once.'}
 Backup $cfg
 $updated=[regex]::Replace($body,$rx,('$1'+$mapValue+'$2'))
 $slotRx='(?im)^(\s*maxPlayers\s*=\s*)\d+(\s*;)'
 $slotCount=[regex]::Matches($updated,$slotRx).Count
 if($slotCount -gt 1){throw 'DayZ maxPlayers ambiguous.'}
 if($slotCount -eq 1){
  $updated=[regex]::Replace($updated,$slotRx,[System.Text.RegularExpressions.MatchEvaluator]{param($m) $m.Groups[1].Value+[string]$Slots+$m.Groups[2].Value})
 }else{
  if($updated -match '(?i)\bmaxPlayers\s*='){throw 'DayZ maxPlayers malformed.'}
  $updated=('maxPlayers = '+$Slots+';')+[Environment]::NewLine+$updated
 }
 [IO.File]::WriteAllText($cfg,$updated,$utf8)
}elseif($GameKey -eq 'arma-reforger'){
 $cfg=Join-Path $root 'config.json'
 if(Test-Path -LiteralPath $cfg -PathType Leaf){
  $doc=Get-Content -LiteralPath $cfg -Raw -Encoding UTF8|ConvertFrom-Json
  if(!$doc.PSObject.Properties['game']){throw 'Missing game object.'}
  Backup $cfg
 }else{
  $doc=[pscustomobject]@{bindAddress='0.0.0.0';bindPort=2001;publicPort=2001;game=[pscustomobject]@{name=('CMD Hosting - '+$ServerId);password='';visible=$true;gameProperties=[pscustomobject]@{serverMaxViewDistance=1600;serverMinGrassDistance=50;networkViewDistance=1000;battlEye=$true};mods=@()}}
 }
 $doc.game|Add-Member -Force -NotePropertyName maxPlayers -NotePropertyValue $Slots
 $supported=if($Platform -eq 'crossplay'){@('PLATFORM_PC','PLATFORM_XBL','PLATFORM_PSN')}else{@('PLATFORM_PC')}
 $doc.game|Add-Member -Force -NotePropertyName supportedPlatforms -NotePropertyValue @($supported)
 $doc.game|Add-Member -Force -NotePropertyName crossPlatform -NotePropertyValue ($Platform -eq 'crossplay')
 $doc.game|Add-Member -Force -NotePropertyName scenarioId -NotePropertyValue $mapValue
 $existing=@()
 if($doc.game.PSObject.Properties['mods']){$existing=@($doc.game.mods|Where-Object {$_})}
 foreach($id in $mods){
  if(@($existing|Where-Object {$_.modId -ieq $id}).Count -eq 0){$existing+=@{modId=([string]$id).ToUpperInvariant()}}
 }
 $doc.game|Add-Member -Force -NotePropertyName mods -NotePropertyValue $existing
 [IO.File]::WriteAllText($cfg,(ConvertTo-Json -InputObject $doc -Depth 40)+[Environment]::NewLine,$utf8)
}elseif($GameKey -eq '7dtd'){
 $cfg=Join-Path $root 'serverconfig.xml'
 $out=Join-Path $root 'cmdhosting-serverconfig.xml'
 if(!(Test-Path -LiteralPath $cfg -PathType Leaf) -or (Test-Path -LiteralPath $out)){throw '7DTD config missing or already configured.'}
 [xml]$doc=Get-Content -LiteralPath $cfg -Raw -Encoding UTF8
 $props=@($doc.ServerSettings.property|Where-Object {$_.name -eq 'GameWorld'})
 if($props.Count -ne 1){throw 'GameWorld property missing or ambiguous.'}
 $props[0].SetAttribute('value',$mapValue)
 $changes=@{ServerMaxPlayerCount=[string]$Slots;ServerAllowCrossplay=$(if($Platform -eq 'crossplay'){'true'}else{'false'});EACEnabled='true';IgnoreEOSSanctions='false'}
 foreach($name in $changes.Keys){
  $matches=@($doc.ServerSettings.property|Where-Object {$_.name -eq $name})
  if($matches.Count -gt 1){throw ('Duplicate setting '+$name)}
  if($matches.Count -eq 1){$entry=$matches[0]}else{$entry=$doc.CreateElement('property');$entry.SetAttribute('name',$name);[void]$doc.ServerSettings.AppendChild($entry)}
  $entry.SetAttribute('value',$changes[$name])
 }
 $doc.Save($out)
}elseif($GameKey -eq 'ark-asa'){
 $argsList=@(($mapValue+'?listen?SessionName=CMD-'+$ServerId+'?Port=7777?QueryPort=27015'),('-WinLiveMaxPlayers='+$Slots),'-log')
 if($Platform -eq 'pc'){$argsList+='-ServerPlatform=PC'}else{$argsList+='-ServerPlatform=ALL'}
 if($mods.Count){$argsList+=('-mods='+($mods -join ','))}
 Save-NewJson 'cmdhosting-launch.json' ([ordered]@{
  executable='ShooterGame\Binaries\Win64\ArkAscendedServer.exe';gameKey=$GameKey;map=$mapValue;
  arguments=@($argsList);modProvider='curseforge-asa';publisherDownloadPending=$mods.Count -gt 0;
  startupVerified=$false;portsAssigned=$false})
}elseif($GameKey -eq 'palworld'){
 $default=Join-Path $root 'DefaultPalWorldSettings.ini'
 if(!(Test-Path -LiteralPath $default -PathType Leaf)){throw 'Official Palworld settings template missing.'}
 $configDir=Join-Path $root 'Pal\Saved\Config\WindowsServer'
 $cfg=Join-Path $configDir 'PalWorldSettings.ini'
 if(Test-Path -LiteralPath $cfg){throw 'Existing Palworld configuration must not be overwritten.'}
 $body=Get-Content -LiteralPath $default -Raw -Encoding UTF8
 $rx='(?i)\bServerPlayerMaxNum=\d+'
 if([regex]::Matches($body,$rx).Count -ne 1){throw 'Palworld player setting missing or ambiguous.'}
 $body=[regex]::Replace($body,$rx,('ServerPlayerMaxNum='+$Slots))
 $platformRx='(?i)\bCrossplayPlatforms=\([^)]*\)'
 if([regex]::Matches($body,$platformRx).Count -ne 1){throw 'Palworld crossplay setting missing or ambiguous.'}
 $platformValue=if($Platform -eq 'crossplay'){'CrossplayPlatforms=(Steam,Xbox,PS5,Mac)'}else{'CrossplayPlatforms=(Steam)'}
 $body=[regex]::Replace($body,$platformRx,$platformValue)
 New-Item -ItemType Directory -Force -Path $configDir|Out-Null
 [IO.File]::WriteAllText($cfg,$body,$utf8)
 Save-NewJson 'cmdhosting-launch.json' ([ordered]@{
  executable='PalServer.exe';gameKey=$GameKey;world='new-or-existing-world';arguments=@('-port=8211',('-players='+$Slots));startupVerified=$false;portsAssigned=$false})
}
Save-NewJson 'cmdhosting-content-pending.json' ([ordered]@{schema='cmd-hosting/content-activation-v1';
 gameKey=$GameKey;serverId=$ServerId;mapId=$MapId;modIds=@($mods);
 modsVerified=$false;serverStarted=$false;createdAt=(Get-Date).ToUniversalTime().ToString('o')})
$claim|Add-Member -Force -NotePropertyName contentPrepared -NotePropertyValue $true
$claim|Add-Member -Force -NotePropertyName selectedMap -NotePropertyValue $MapId
[IO.File]::WriteAllText($marker,(ConvertTo-Json -InputObject $claim -Depth 10)+[Environment]::NewLine,$utf8)
$plan.contentPrepared=$true
$plan|ConvertTo-Json -Depth 12
