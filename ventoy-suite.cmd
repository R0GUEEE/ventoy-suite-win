@echo off
setlocal
set "VSW_SCRIPT=%~dp0ventoy-suite.ps1"
where pwsh >nul 2>nul
if %ERRORLEVEL%==0 (
    pwsh -NoProfile -ExecutionPolicy Bypass -File "%VSW_SCRIPT%" %*
) else (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%VSW_SCRIPT%" %*
)
exit /b %ERRORLEVEL%
