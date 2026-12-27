# Turns "start with Windows" on or off for BGC: one shortcut in your own Startup folder, nothing else.
param([switch]$Off)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path; $root = Split-Path -Parent $here
$file = Join-Path ([Environment]::GetFolderPath('Startup')) 'Start-Panel.lnk'
if ($Off) { if (Test-Path $file) { Remove-Item $file -Force }; exit 0 }
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($file)
$s.TargetPath = Join-Path $root 'Start-Panel.bat'; $s.Arguments = 'quiet'; $s.WorkingDirectory = $root; $s.WindowStyle = 7
$s.IconLocation = (Join-Path $here 'panel.ico') + ',0'; $s.Description = 'Blunder Game Control'; $s.Save()
