@echo off
REM Opens Blunder Game Control. "quiet" starts it in the system tray with no window.
if /i "%~1"=="quiet" (
  start "" /min powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0Panel\Panel-Tray.ps1"
) else (
  start "" /min powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0Panel\Open-Panel.ps1"
)
