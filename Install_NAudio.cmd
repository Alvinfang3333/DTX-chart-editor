@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Modules\Install-NAudio.ps1"
if errorlevel 1 (
 echo NAudio installation failed. You can still edit DTX files without playback.
 pause
 exit /b 1
)
echo NAudio installation completed.
pause
