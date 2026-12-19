@echo off
setlocal
set "AQ_SCRIPT=%~dp0age_query.ps1"
where pwsh.exe >nul 2>nul
if errorlevel 1 goto use_windows_powershell
start "" pwsh.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%AQ_SCRIPT%"
exit /b 0

:use_windows_powershell
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%AQ_SCRIPT%"
exit /b 0
