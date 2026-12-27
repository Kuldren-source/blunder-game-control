# Closes BGC: its window, tray icon and background scripts. Game servers keep running. The uninstaller uses this.
$me = (Split-Path -Parent $MyInvocation.MyCommand.Path).ToLower() + '\'
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.ToLower().Contains($me) } | Sort-Object { $_.CommandLine -notlike '*Panel-Tray*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | Where-Object { $_.CommandLine -like '*BlunderControl\window*' -and $_.CommandLine -notlike '*--type=*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
