@echo off
title DDC GAS CONTROL v2 - Local Server
echo Dang khoi dong DDC GAS CONTROL v2 tai http://localhost:8080 ...
start "" "http://localhost:8080/"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1" -Port 8080
pause
