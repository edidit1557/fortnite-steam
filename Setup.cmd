@echo off
rem Fortnite Steam setup: runs setup.ps1 next to this file
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
echo.
pause
