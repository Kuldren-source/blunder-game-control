@echo off
title Use the phone app anywhere
REM Gives the PHONE page of the panel its own web address through Tailscale Funnel, so a paired phone works
REM from any network with no app on the phone and no router changes. Run with "off" to turn it off.
REM Only the phone page is shared. The full panel, settings and passwords stay on this PC.
set MODE=%~1
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '%MODE%' -Verb RunAs"
  exit /b
)
set TS=%ProgramFiles%\Tailscale\tailscale.exe
if /i "%MODE%"=="off" goto off

if not exist "%~dp0Panel\phone-access.txt" call "%~dp0Enable-PhoneAccess.bat"
if not exist "%~dp0Panel\phone-access.txt" goto bad

if exist "%TS%" goto signin
echo.
echo Step 1 of 3: installing Tailscale. Windows may ask you to accept its terms.
winget install --id Tailscale.Tailscale -e
if not exist "%TS%" (
  echo Could not install it from here. Get it from https://tailscale.com/download, then run this again.
  pause
  exit /b 1
)
:signin
echo.
echo Step 2 of 3: sign in. A web page opens. Use any account it offers.
"%TS%" up
if errorlevel 1 goto bad
echo.
echo Step 3 of 3: turning on the web address.
echo If a link shows up below, open it, allow Funnel, and come back here.
"%TS%" funnel --bg 8788
if errorlevel 1 goto bad
"%TS%" funnel status --json > "%~dp0Panel\anywhere.json"
echo.
echo Done. Go back to the panel and scan the QR code. A brand new address can take a few minutes to start working.
timeout /t 20
exit /b
:off
if exist "%TS%" "%TS%" funnel --https=443 off
del "%~dp0Panel\anywhere.json" >nul 2>&1
echo Phones now work on your home network only.
timeout /t 5
exit /b
:bad
echo.
echo That did not finish. Nothing was shared. You can run it again.
pause
exit /b 1
