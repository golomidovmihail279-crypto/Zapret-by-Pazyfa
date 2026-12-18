@echo off
chcp 65001 >nul
setlocal
title Pazyfa GameNet
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Pazyfa-GameNet.ps1"
