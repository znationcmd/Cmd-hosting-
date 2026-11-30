#requires -version 5.1
# Scheduled owner-local maintenance. Never restarts a running server or alters a save.
param([Parameter(Mandatory=$true)][string]$InstallRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
if($root -notmatch '^[A-Za-z]:\\' -or $root -match '(?i)^[A-Za-z]:\\(Windows|Users|Program Files( \(x86\))?|ProgramData)(\\|$)'){throw 'Invalid install root.'}
if(!(Test-Path -LiteralPath $root -PathType Container)){exit 0}
if(Get-Process -Name DayZServer_x64 -ErrorAction SilentlyContinue){exit 0}
$sync=Join-Path $PSScriptRoot 'Sync-CMDDayZWorkshop.ps1'
foreach($rental in @(Get-ChildItem -LiteralPath $root -Directory|Where-Object {($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0}|Select-Object -First 100)){
 $folder=Join-Path $rental.FullName 'dayz'
 $config=Join-Path $folder 'cmdhosting-workshop.json'
 if(!(Test-Path -LiteralPath $config -PathType Leaf)){continue}
 if(((Get-Item -LiteralPath $folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){continue}
 try{
  $cfg=Get-Content -LiteralPath $config -Raw|ConvertFrom-Json
  if($cfg.schema -ne 'cmd-hosting/dayz-workshop-v1' -or $cfg.serverId -ne $rental.Name -or $cfg.gameRoot -ne $folder){continue}
  $ids=@($cfg.modIds)
  if(!$ids.Count -or $ids.Count -gt 100){continue}
  $state=Join-Path $folder '.cmdhosting-modsync-state.json'
  if(Test-Path -LiteralPath $state){
   $last=Get-Content -LiteralPath $state -Raw|ConvertFrom-Json
   if(((Get-Date).ToUniversalTime()-[datetime]$last.lastAttempt).TotalMinutes -lt 180){continue}
  }
  $result=@{lastAttempt=(Get-Date).ToUniversalTime().ToString('o');state='attempted';serverRestarted=$false;runtimeVerified=$false}
  try{
   $null=& $sync -ServerRoot $folder -SteamCmdPath ([string]$cfg.steamCmdPath) -SteamUser ([string]$cfg.steamUser) -ModIdList ($ids -join ',')
   $result.state='downloaded_on_disk'
  }catch{$result.state='deferred_or_failed';$result.error=$_.Exception.Message}
  $tmp=$state+'.tmp'
  [IO.File]::WriteAllText($tmp,($result|ConvertTo-Json),([Text.UTF8Encoding]::new($false)))
  Move-Item -LiteralPath $tmp -Destination $state -Force
 }catch{Write-Warning ('Managed DayZ maintenance skipped: '+$_.Exception.Message)}
}
