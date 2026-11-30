#requires -version 5.1
# Install official Workshop terrain and matching author-published mission into a NEW DayZ instance.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateSet('namalsk','namalsk-hardcore','deerisle','takistan-plus','lux-redux')][string]$MapId,
 [Parameter(Mandatory=$true)][string]$ServerRoot,
 [Parameter(Mandatory=$true)][string]$SteamCmdPath,
 [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$')][string]$SteamUser
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($ServerRoot)
if(!(Test-Path -LiteralPath (Join-Path $root 'DayZServer_x64.exe') -PathType Leaf)){throw 'DayZ dedicated server missing.'}
if(Get-Process -Name DayZServer_x64 -ErrorAction SilentlyContinue){throw 'Stop DayZ before installing terrain.'}
$namalsk='https://codeload.github.com/SumrakDZN/Namalsk-Server/zip/fa68ed3eafce5cdd24925aacbc589d0f0f5a79a7'
$maps=@{
 namalsk=@{ids=@('2289456201','2289461232');mission='regular.namalsk';zip=$namalsk;source='Mission Files\regular.namalsk'}
 'namalsk-hardcore'=@{ids=@('2289456201','2289461232');mission='hardcore.namalsk';zip=$namalsk;source='Mission Files\hardcore.namalsk'}
 deerisle=@{ids=@('1559212036','1602372402');mission='empty.deerisle';zip='https://codeload.github.com/johnmclane666/Deerisle-Stable/zip/2936ad2d930b62e9142aa8b3f4bcae2a42451d6a';source='V5.9\empty.deerisle'}
 'takistan-plus'=@{ids=@('1559212036','2545327648','2563233742');mission='Offline.TakistanPlus';zip='https://codeload.github.com/CypeR79/DayZ-Projects/zip/1cba2b3e39063e33347dfd6c6d48ccb89cbf427c';source='TakistanPlus\mission'}
 'lux-redux'=@{ids=@('1559212036','2545327648','3371742728');mission='dayzOffline.Lux';zip='';source=''}
}
$m=$maps[$MapId]
$missionRoot=Join-Path $root 'mpmissions'
$target=Join-Path $missionRoot $m.mission
if(Test-Path -LiteralPath $target){throw 'Mission already exists; refusing overwrite.'}
$steamDir=Split-Path -Parent $SteamCmdPath
$keys=Join-Path $root 'keys'
New-Item -ItemType Directory -Force -Path $keys,$missionRoot|Out-Null
$loaded=@()
foreach($id in $m.ids){
 # SteamCMD prompts locally for password/Steam Guard if required. Never capture/store a password.
 & $SteamCmdPath '+@ShutdownOnFailedCommand' '1' '+force_install_dir' $root '+login' $SteamUser '+workshop_download_item' '221100' $id 'validate' '+quit' | Out-Host
 if($LASTEXITCODE -ne 0){throw ('Workshop download failed: '+$id)}
 $src=$null
 foreach($candidate in @((Join-Path $root ('steamapps\workshop\content\221100\'+$id)),(Join-Path $steamDir ('steamapps\workshop\content\221100\'+$id)))){
  if((Test-Path -LiteralPath $candidate -PathType Container) -and @(Get-ChildItem -LiteralPath $candidate -Recurse -Filter '*.pbo' -File).Count){$src=$candidate;break}
 }
 if(!$src){throw ('Workshop files not verified: '+$id)}
 $mod=Join-Path $root ('@CMD_'+$id)
 if(Test-Path -LiteralPath $mod){throw 'Mod directory already exists; refusing overwrite.'}
 Copy-Item -LiteralPath $src -Destination $mod -Recurse
 Get-ChildItem -LiteralPath $mod -Recurse -Filter '*.bikey' -File|ForEach-Object{
  $dst=Join-Path $keys $_.Name
  if(!(Test-Path -LiteralPath $dst)){Copy-Item -LiteralPath $_.FullName -Destination $dst}
 }
 $loaded+=('@CMD_'+$id)
}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('cmd-mission-'+[guid]::NewGuid().ToString('N'))
try{
 if($m.zip){
  New-Item -ItemType Directory -Path $temp|Out-Null
  $zip=Join-Path $temp 'mission.zip'
  Invoke-WebRequest -UseBasicParsing -Uri $m.zip -OutFile $zip -TimeoutSec 120
  Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $temp 'unpacked')
  $top=@(Get-ChildItem -LiteralPath (Join-Path $temp 'unpacked') -Directory)
  if($top.Count -ne 1){throw 'Unexpected author archive layout.'}
  $source=Join-Path $top[0].FullName $m.source
 }else{$source=Join-Path $root '@CMD_3371742728\mpmissions\dayzOffline.Lux'}
 foreach($f in @('init.c','db\types.xml')){
  if(!(Test-Path -LiteralPath (Join-Path $source $f) -PathType Leaf)){throw ('Author mission missing '+$f)}
 }
 Copy-Item -LiteralPath $source -Destination $target -Recurse
}finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
# Emit only the launch arguments on the success stream.
return ('-mod="'+($loaded -join ';')+'"')
