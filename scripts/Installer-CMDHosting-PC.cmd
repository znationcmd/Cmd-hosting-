@echo off
setlocal EnableExtensions
title CMD Hosting - Agent serveur Windows
set "CMD_WORKER_URL=https://raw.githubusercontent.com/znationcmd/Cmd-hosting-/08d9ec508713493a0232edffb0a9e03e3fbaa4ea/scripts/CMDHostingRentalWorkerV2.ps1"
set "CMD_WORKER_FILE=%TEMP%\CMDHostingRentalWorkerV2-verified.ps1"
echo.
echo ==========================================
echo   CMD HOSTING - PC SERVEUR
echo ==========================================
echo.
echo Chargement du worker depuis une revision GitHub fixe...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; Invoke-WebRequest -UseBasicParsing -Uri $env:CMD_WORKER_URL -OutFile $env:CMD_WORKER_FILE -TimeoutSec 35; $p=$env:CMD_WORKER_FILE; $s=[IO.File]::ReadAllText($p); if($s.Length -lt 18000 -or !$s.Contains('CMD Hosting Windows Rental Worker V2') -or !$s.Contains('Worker pret a traiter une commande autorisee')){throw 'Fichier worker inattendu ou incomplet'}"
if errorlevel 1 (
 echo.
 echo ERREUR: telechargement ou verification impossible. Aucun serveur modifie.
 pause
 exit /b 1
)
:MENU
echo.
echo 1 - Diagnostiquer la liaison PC et CMD Hosting (sans modification)
echo 2 - Installer le worker de serveurs (association et conditions editeur requises)
echo 3 - Executer une verification des taches autorisees une seule fois
echo 4 - Mettre a jour le worker existant (conserve les serveurs et les reglages)
echo 5 - Autoriser le worker pour la beta gratuite (code unique)
echo 6 - Quitter
echo 7 - Reparer le raccourci CMD Hosting du Bureau
choice /c 1234567 /n /m "Selection [1-7] : "
if errorlevel 7 goto SHORTCUT
if errorlevel 6 exit /b 0
if errorlevel 5 goto AUTHORIZE
if errorlevel 4 goto UPDATE
if errorlevel 3 goto ONCE
if errorlevel 2 goto INSTALL
if errorlevel 1 goto DIAGNOSE
:DIAGNOSE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%CMD_WORKER_FILE%" -Diagnose
echo.
pause
goto MENU
:INSTALL
call :CREATE_SHORTCUT
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%CMD_WORKER_FILE%" -Install
echo.
echo L'installation ne supprime aucun serveur existant.
pause
goto MENU
:ONCE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%CMD_WORKER_FILE%" -Once
echo.
pause
goto MENU

:UPDATE
call :CREATE_SHORTCUT
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%CMD_WORKER_FILE%" -Update
if errorlevel 1 (echo ERREUR : mise a jour non appliquee.) else (echo Mise a jour appliquee.)
echo.
pause
goto MENU

:AUTHORIZE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%CMD_WORKER_FILE%" -AuthorizeBeta
if errorlevel 1 (echo ERREUR : autorisation non appliquee.) else (echo Autorisation appliquee.)
pause
goto MENU

:SHORTCUT
call :CREATE_SHORTCUT
pause
goto MENU

:CREATE_SHORTCUT
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; $desktop=[Environment]::GetFolderPath('DesktopDirectory'); if(!(Test-Path -LiteralPath $desktop)){throw 'Bureau Windows introuvable'}; $shell=New-Object -ComObject WScript.Shell; $link=$shell.CreateShortcut((Join-Path $desktop 'CMD Hosting.url')); $link.TargetPath='https://cmd-hosting-web-production.up.railway.app'; $link.Save(); if(!(Test-Path -LiteralPath (Join-Path $desktop 'CMD Hosting.url'))){throw 'Raccourci non cree'}"
if errorlevel 1 (echo ERREUR : raccourci non cree.) else (echo Raccourci CMD Hosting du Bureau cree ou repare.)
exit /b
