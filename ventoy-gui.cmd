@echo off
setlocal
set "VSW_GUI=%~dp0ventoy-gui.ps1"
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File "%VSW_GUI%" %*
exit /b %ERRORLEVEL%
