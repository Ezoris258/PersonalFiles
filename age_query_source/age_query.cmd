rem powered by jjr
rem Get-CimInstance Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -match 'AQ_WORKER_5E7C9D1A|age_query\.(ps1|cmd|bat)' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'VbsGuard' -ErrorAction SilentlyContinue; $null = $true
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
