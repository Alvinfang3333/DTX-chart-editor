@echo off
setlocal
cd /d "%~dp0"
if not exist "%~dp0App\DTXChartEditor.ps1" (
  echo Missing main file: App\DTXChartEditor.ps1
  pause
  exit /b 1
)
set "DTX_EDITOR_HIDE_CONSOLE=1"
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0App\Start-Editor.ps1"
set "err=%ERRORLEVEL%"
if not "%err%"=="0" (
  echo Editor exited with error %err%. Check Logs\Launcher.log
  pause
)
exit /b %err%
