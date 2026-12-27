@echo off
title Phone access
REM Lets phones on your home network, or connected to it by VPN, open the phone version of BGC.
REM Nothing is opened to the internet, and no router change is needed.
REM To undo, run as administrator:  netsh http delete urlacl url=http://+:8788/
REM and delete the "Blunder Game Control phone" rule in Windows Firewall.
net session >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
netsh http delete urlacl url=http://+:8788/ >nul 2>&1
netsh http add urlacl url=http://+:8788/ user="%USERDOMAIN%\%USERNAME%"
if errorlevel 1 goto bad
powershell -NoProfile -Command "Remove-NetFirewallRule -DisplayName 'Blunder Control phone','Blunder Game Control phone' -ErrorAction SilentlyContinue; New-NetFirewallRule -DisplayName 'Blunder Game Control phone' -Direction Inbound -Protocol TCP -LocalPort 8788 -RemoteAddress LocalSubnet,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,100.64.0.0/10 -Action Allow | Out-Null"
if errorlevel 1 goto bad
echo ready> "%~dp0Panel\phone-access.txt"
echo Phone access is ready. Go back to BGC.
timeout /t 5
exit /b
:bad
echo Something went wrong. Phone access was not turned on.
pause
