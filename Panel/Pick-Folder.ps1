# Shows the Windows folder picker for BGC and writes the choice to picked.json
param([string]$Start = '')
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Panel-Common.ps1')
Add-Type -AssemblyName System.Windows.Forms
$top = New-Object Windows.Forms.Form -Property @{ TopMost = $true; ShowInTaskbar = $false; Opacity = 0; StartPosition = 'CenterScreen'; Width = 1; Height = 1 }; $top.Show(); $top.Activate()
$d = New-Object Windows.Forms.FolderBrowserDialog -Property @{ Description = 'Pick a folder for your game servers. You can make a new one here.'; ShowNewFolderButton = $true }
if ($Start -and (Test-Path -LiteralPath $Start)) { $d.SelectedPath = $Start }
$path = ''; if ($d.ShowDialog($top) -eq 'OK') { $path = $d.SelectedPath }
$top.Dispose(); Save-Text (Join-Path $here 'picked.json') (ConvertTo-Json @{ path = $path } -Compress)
