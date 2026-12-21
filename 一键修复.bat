@echo off
setlocal
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\fix_toolkit.ps1" %*
if errorlevel 1 pause
