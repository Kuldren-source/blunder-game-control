# Closes every running game server so it can save, then restarts the PC.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Panel-Common.ps1')
$cfg  = Read-Settings (Join-Path $here 'servers.json')
function Get-Up { @($cfg.servers | ForEach-Object { Get-Process -Name $_.process -ErrorAction SilentlyContinue }) }
$scripts = @($cfg.servers | Where-Object { $_.start } | ForEach-Object { (Split-Path -Leaf $_.start).ToLower() })
Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object { $_.CommandLine } | ForEach-Object {
    $line = $_.CommandLine.ToLower()
    if (@($scripts | Where-Object { $line.Contains($_) }).Count) { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
Close-Games (Get-Up)
Start-Sleep -Seconds 2
& shutdown.exe /r /t 5 /c "Restarting from Blunder Game Control"
