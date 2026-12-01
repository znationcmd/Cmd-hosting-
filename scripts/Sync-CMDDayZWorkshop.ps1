#requires -version 5.1
# Install/update only specified DayZ Workshop mods while no DayZ server is running.
[CmdletBinding()]
param(
 [Parameter(Mandatory=$true)][string]$ServerRoot,
 [Parameter(Mandatory=$true)][string]$SteamCmdPath,
 [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_][A-Za-z0-9_.-]{1,63}$')][string]$SteamUser,
 [Parameter(Mandatory=$true)][ValidatePattern('^[1-9][0-9]{0,12}(,[1-9][0-9]{0,12})*$')][string]$ModIdList,
 [switch]$InteractiveSteamLogin
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath($ServerRoot).TrimEnd('\')
$steam=[IO.Path]::GetFullPath($SteamCmdPath)
if(!(Test-Path -LiteralPath (Join-Path $root 'DayZServer_x64.exe') -PathType Leaf)){throw 'DayZ server missing.'}
if([IO.Path]::GetFileName($steam) -ine 'steamcmd.exe' -or !(Test-Path -LiteralPath $steam -PathType Leaf)){throw 'SteamCMD missing.'}
if(Get-Process -Name DayZServer_x64 -ErrorAction SilentlyContinue){throw 'DayZ active: update deferred.'}
$ids=@($ModIdList.Split(',')|Select-Object -Unique)
if($ids.Count -gt 100){throw 'Too many Workshop IDs.'}
$lock=[IO.File]::Open((Join-Path $root '.cmdhosting-workshop.lock'),'OpenOrCreate','ReadWrite','None')
try{
 $keys=Join-Path $root 'keys'
 New-Item -ItemType Directory -Force -Path $keys|Out-Null
 foreach($id in $ids){
  if(Get-Process -Name DayZServer_x64 -ErrorAction SilentlyContinue){throw 'DayZ started; update deferred.'}
  $cli=@('+@ShutdownOnFailedCommand','1','+force_install_dir',('"' + $root + '"'),'+login',$SteamUser,'+workshop_download_item','221100',$id,'validate','+quit')
  if(!$InteractiveSteamLogin){$cli=@('+@NoPromptForPassword','1')+$cli}
  $proc=Start-Process -FilePath $steam -ArgumentList $cli -WorkingDirectory (Split-Path -Parent $steam) -WindowStyle Normal -Wait -PassThru
  if($proc.ExitCode -ne 0){throw ('Steam Workshop download failed: '+$id+'; local Steam login may be required.')}
  $source=$null
  foreach($p in @((Join-Path $root ('steamapps\workshop\content\221100\'+$id)),(Join-Path (Split-Path -Parent $steam) ('steamapps\workshop\content\221100\'+$id)))){
   if((Test-Path -LiteralPath $p -PathType Container) -and @(Get-ChildItem -LiteralPath $p -Recurse -Filter '*.pbo' -File).Count){$source=[IO.Path]::GetFullPath($p);break}
  }
  if(!$source){throw ('Verified mod files missing: '+$id)}
  $target=Join-Path $root ('@CMD_'+$id)
  $managed=Join-Path $root ('.cmdhosting-mod-'+$id+'.json')
  if(Test-Path -LiteralPath $target){
   if(!(Test-Path -LiteralPath $managed -PathType Leaf)){throw ('Unmanaged mod folder will not be overwritten: '+$id)}
   $proof=Get-Content -LiteralPath $managed -Raw|ConvertFrom-Json
   if($proof.id -ne $id -or $proof.source -ne $source){throw 'Managed mod source mismatch.'}
   $entry=Get-Item -LiteralPath $target -Force
   if(($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0){throw 'Managed mod junction expected.'}
   if([IO.Path]::GetFullPath([string](@($entry.Target)[0])).TrimEnd('\') -ine $source.TrimEnd('\')){throw 'Managed junction target mismatch.'}
  }else{
   if(Test-Path -LiteralPath $managed){throw 'Inconsistent managed mod registry.'}
   New-Item -ItemType Junction -Path $target -Target $source|Out-Null
   [IO.File]::WriteAllText($managed,(@{id=$id;source=$source}|ConvertTo-Json),([Text.UTF8Encoding]::new($false)))
  }
  Get-ChildItem -LiteralPath $source -Recurse -Filter '*.bikey' -File|ForEach-Object{
   $key=Join-Path $keys $_.Name
   if(!(Test-Path -LiteralPath $key)){Copy-Item -LiteralPath $_.FullName -Destination $key}
   elseif((Get-FileHash -LiteralPath $_.FullName).Hash -ne (Get-FileHash -LiteralPath $key).Hash){throw ('Signing key conflict, owner review required: '+$_.Name)}
  }
 }
 return ('-mod="'+(($ids|ForEach-Object {'@CMD_'+$_}) -join ';')+'"')
}finally{$lock.Dispose()}
