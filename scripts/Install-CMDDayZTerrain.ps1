#requires -version 5.1
# Install official Workshop terrain and matching author-published mission into a NEW DayZ instance.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][ValidateSet('namalsk','namalsk-hardcore','deerisle','takistan-plus','lux-redux','the-moon')][string]$MapId,
 [Parameter(Mandatory=$true)][string]$ServerRoot,
 [Parameter(Mandatory=$true)][string]$SteamCmdPath,
 [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$')][string]$SteamUser,
 [switch]$NonInteractive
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
if($MapId -eq 'the-moon'){
 $sync=Join-Path $PSScriptRoot 'Sync-CMDDayZWorkshop.ps1'
 $launchArgs=& $sync -ServerRoot $root -SteamCmdPath $SteamCmdPath -SteamUser $SteamUser -ModIdList '3853328683' -InteractiveSteamLogin:(!$NonInteractive)
 $receipt=Get-Content -LiteralPath (Join-Path $root '.cmdhosting-mod-3853328683.json') -Raw | ConvertFrom-Json
 $temp=Join-Path ([IO.Path]::GetTempPath()) ('cmd-moon-'+[guid]::NewGuid().ToString('N'))
 function Find-MoonMission([string]$searchRoot){
  Get-ChildItem -LiteralPath $searchRoot -Recurse -Directory | Where-Object {
   $_.Name -match '^[A-Za-z0-9_-]+[.]moon$' -and
   (Test-Path -LiteralPath (Join-Path $_.FullName 'init.c') -PathType Leaf) -and
   (Test-Path -LiteralPath (Join-Path $_.FullName 'db\types.xml') -PathType Leaf)
  }
 }
 try{
  $candidates=@(Find-MoonMission $receipt.source)
  if(!$candidates.Count){
   $api='https://api.github.com'
   $repositories=Invoke-RestMethod -Uri ($api+'/users/BATTLESQUATCH/repos?per_page=100') -TimeoutSec 20
   foreach($metadata in $repositories){
    $repo=[string]$metadata.name
    if($repo -notmatch '^(the[-_])?moon([-_](mission(s|[-_]files)?|server([-_]files)?))?$' -or
       $metadata.full_name -ine ('BATTLESQUATCH/'+$repo) -or $metadata.fork -or $metadata.private){continue}
    $branch=[uri]::EscapeDataString([string]$metadata.default_branch)
    $commit=Invoke-RestMethod -Uri ($api+'/repos/BATTLESQUATCH/'+$repo+'/commits/'+$branch) -TimeoutSec 20
    if([string]$commit.sha -notmatch '^[a-f0-9]{40}$'){throw 'Invalid GitHub mission revision.'}
    New-Item -ItemType Directory -Force -Path $temp | Out-Null
    $zip=Join-Path $temp ($repo+'.zip')
    $extracted=Join-Path $temp $repo
    Invoke-WebRequest -UseBasicParsing -Uri ('https://codeload.github.com/BATTLESQUATCH/'+$repo+'/zip/'+$commit.sha) -OutFile $zip -TimeoutSec 90
    Expand-Archive -LiteralPath $zip -DestinationPath $extracted
    $candidates+=@(Find-MoonMission $extracted)
   }
  }
  if($candidates.Count -ne 1){
   [Console]::WriteLine('CMD_LOCAL_STAGE:moon-mission-unavailable')
   throw ('The Moon: expected one valid mission in Steam Workshop or the author GitHub; found '+$candidates.Count+'.')
  }
  $source=$candidates[0]
  if((Get-Item -LiteralPath (Join-Path $source.FullName 'init.c')).Length -eq 0){throw 'The Moon mission init.c is empty.'}
  [xml]$types=Get-Content -LiteralPath (Join-Path $source.FullName 'db\types.xml') -Raw
  if(!$types.DocumentElement -or $types.DocumentElement.Name -cne 'types'){throw 'The Moon mission types.xml is invalid.'}
  $missionRoot=Join-Path $root 'mpmissions'
  $target=Join-Path $missionRoot $source.Name
  if(Test-Path -LiteralPath $target){throw 'Mission already exists; refusing overwrite.'}
  New-Item -ItemType Directory -Force -Path $missionRoot | Out-Null
  $staged=Join-Path $missionRoot ('.cmd-moon-'+[guid]::NewGuid().ToString('N'))
  try{
   Copy-Item -LiteralPath $source.FullName -Destination $staged -Recurse
   [IO.Directory]::Move($staged,$target)
  }finally{if(Test-Path -LiteralPath $staged){Remove-Item -LiteralPath $staged -Recurse -Force}}
  return @{LaunchArgs=$launchArgs;Mission=$source.Name}
 }finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
}
$m=$maps[$MapId]
$missionRoot=Join-Path $root 'mpmissions'
$target=Join-Path $missionRoot $m.mission
if(Test-Path -LiteralPath $target){throw 'Mission already exists; refusing overwrite.'}
$sync=Join-Path $PSScriptRoot 'Sync-CMDDayZWorkshop.ps1'
if(!(Test-Path -LiteralPath $sync -PathType Leaf)){throw 'Workshop sync installer missing.'}
$launchArgs=& $sync -ServerRoot $root -SteamCmdPath $SteamCmdPath -SteamUser $SteamUser -ModIdList ($m.ids -join ',') -InteractiveSteamLogin:(!$NonInteractive)
New-Item -ItemType Directory -Force -Path $missionRoot|Out-Null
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
return $launchArgs
