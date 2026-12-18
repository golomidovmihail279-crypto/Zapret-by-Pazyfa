@echo off
chcp 65001 >nul
setlocal
title Pazyfa GameNet Diagnostics

echo ==========================================
echo       Pazyfa GameNet Diagnostics
echo ==========================================
echo.
set "TARGET="
set /p "TARGET=IP or hostname of the game server: "

if not defined TARGET (
    echo No server was specified.
    pause
    exit /b 1
)

rem If Windows blocks the downloaded script, inspect it and use Unblock-File as described in the guide.
powershell.exe -NoProfile -File "%~dp0tools\GameNetDiagnostics.ps1" -Target "%TARGET%" -MonitorSeconds 60 -TraceRoute
echo.
echo Diagnostics finished. Check the reports folder.
pause
