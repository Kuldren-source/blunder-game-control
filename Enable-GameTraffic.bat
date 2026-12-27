@echo off
title Traffic per game
REM Installs a small background task that counts network bytes per game server.
REM It needs administrator rights to read Windows' network counters. It only sees sizes, never contents.
REM To undo: delete the "Blunder Traffic" task in Task Scheduler and C:\Program Files\BlunderPanel.
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
set "BGC_PANEL=%~dp0Panel"
schtasks /end /tn "Blunder Traffic" >nul 2>&1
if not exist "%ProgramFiles%\BlunderPanel" mkdir "%ProgramFiles%\BlunderPanel"
copy /y "%BGC_PANEL%\Panel-Traffic.ps1" "%ProgramFiles%\BlunderPanel\Panel-Traffic.ps1" >nul
powershell -NoProfile -Command "$a=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"'+$env:ProgramFiles+'\BlunderPanel\Panel-Traffic.ps1\" -Panel \"'+$env:BGC_PANEL+'\"'); $t=New-ScheduledTaskTrigger -AtLogOn; $p=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -RunLevel Highest -LogonType Interactive; $s=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1); Register-ScheduledTask -TaskName 'Blunder Traffic' -Action $a -Trigger $t -Principal $p -Settings $s -Force | Out-Null; Start-ScheduledTask -TaskName 'Blunder Traffic'; 'Traffic per game is on.'"
timeout /t 5
