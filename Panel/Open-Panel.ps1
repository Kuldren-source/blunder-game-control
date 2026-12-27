# The desktop icon runs this: opens the window, starting the tray icon and the panel first if needed.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
& (Join-Path $here 'Panel-Tray.ps1') -Open
