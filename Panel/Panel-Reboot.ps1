# Closes every running game server so it can save, then restarts the PC.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg  = Get-Content (Join-Path $here 'servers.json') -Raw | ConvertFrom-Json
function Get-Up { @($cfg.servers | ForEach-Object { Get-Process -Name $_.process -ErrorAction SilentlyContinue }) }
$scripts = @($cfg.servers | Where-Object { $_.start } | ForEach-Object { (Split-Path -Leaf $_.start).ToLower() })
Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object { $_.CommandLine } | ForEach-Object {
    $line = $_.CommandLine.ToLower()
    if (@($scripts | Where-Object { $line.Contains($_) }).Count) { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
foreach ($p in Get-Up) { & taskkill.exe /pid $p.Id 2>&1 | Out-Null }
$until = (Get-Date).AddSeconds(30)
while (@(Get-Up).Count -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 500 }
foreach ($p in Get-Up) { & taskkill.exe /f /pid $p.Id 2>&1 | Out-Null }
Start-Sleep -Seconds 2
& shutdown.exe /r /t 5 /c "Restarting from Blunder Game Control"
