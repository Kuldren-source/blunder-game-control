# Puts "Blunder Game Control" on the desktop. Right-click it to pin it to Start or the taskbar.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$file = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Blunder Game Control.lnk'
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($file)
$s.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$s.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $here 'Open-Panel.ps1') + '"'
$s.WorkingDirectory = $here
$s.IconLocation = (Join-Path $here 'panel.ico') + ',0'
$s.WindowStyle = 7
$s.Description = 'Blunder game server control panel'
$s.Save()
# the icon this app used before it was renamed
$old = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Blunder Control.lnk'
if ((Test-Path $file) -and (Test-Path $old)) { Remove-Item $old }
if (Test-Path $file) { 'Added Blunder Game Control to the desktop' } else { 'FAILED to add the desktop icon' }
