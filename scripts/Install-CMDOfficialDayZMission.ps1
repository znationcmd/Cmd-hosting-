#requires -version 5.1
# Fill missing official Bohemia mission files in a new, isolated DayZ server.
param([Parameter(Mandatory=$true)][string]$ServerRoot,
 [ValidateSet('chernarusplus','livonia','sakhal','nasdara')][string]$MapId='chernarusplus',
 [ValidateRange(4,100)][ValidateScript({$_ % 2 -eq 0})][int]$Slots=4)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($ServerRoot)
if(!(Test-Path -LiteralPath (Join-Path $root 'DayZServer_x64.exe') -PathType Leaf)){throw 'DayZ dedicated server missing.'}
if(Get-Process -Name DayZServer_x64 -ErrorAction SilentlyContinue){throw 'DayZ active; mission preparation refused.'}
$mission=@{chernarusplus='dayzOffline.chernarusplus';livonia='dayzOffline.enoch';sakhal='dayzOffline.sakhal';nasdara='dayzOffline.nasdara'}[$MapId]
$target=Join-Path (Join-Path $root 'mpmissions') $mission
$required=@('init.c','db\types.xml','db\events.xml')
$missing=@($required|Where-Object {!(Test-Path -LiteralPath (Join-Path $target $_) -PathType Leaf)})
if($missing.Count){
 if(Test-Path -LiteralPath $target){throw 'Existing incomplete mission must be reviewed; no automatic overwrite.'}
 $temp=Join-Path ([IO.Path]::GetTempPath()) ('cmd-official-mission-'+[guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $temp|Out-Null
 try{
  $zip=Join-Path $temp 'mission.zip'
  Invoke-WebRequest -UseBasicParsing -Uri 'https://codeload.github.com/BohemiaInteractive/DayZ-Central-Economy/zip/69c98ce6d86f05aa1c19484007e450b0a4718957' -OutFile $zip -TimeoutSec 120
  Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $temp 'unpacked')
  $top=@(Get-ChildItem -LiteralPath (Join-Path $temp 'unpacked') -Directory)
  if($top.Count -ne 1){throw 'Unexpected official repository layout.'}
  $src=Join-Path $top[0].FullName $mission
  foreach($file in $required){if(!(Test-Path -LiteralPath (Join-Path $src $file) -PathType Leaf)){throw ('Official mission missing '+$file)}}
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target)|Out-Null
  Copy-Item -LiteralPath $src -Destination $target -Recurse
 }finally{Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}
}
$cfg=Join-Path $root 'serverDZ.cfg'
if(!(Test-Path -LiteralPath $cfg)){
 $body=@(
 'hostname = "CMD Hosting";','password = "";',('maxPlayers = '+$Slots+';'),'verifySignatures = 2;','forceSameBuild = 1;','steamQueryPort = 27016;',
 ('class Missions { class DayZ { template = "'+$mission+'"; }; };')
 ) -join [Environment]::NewLine
 [IO.File]::WriteAllText($cfg,$body,([Text.UTF8Encoding]::new($false)))
}
Write-Host ('Official mission ready: '+$mission)
