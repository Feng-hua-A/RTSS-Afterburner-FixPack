@echo off
setlocal
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\emergency_unlock.ps1" %*
if errorlevel 1 pause
