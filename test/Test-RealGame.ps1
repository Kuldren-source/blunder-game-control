# Installs SteamCMD the way the app does, then sets up a real Valheim server from its preset
. (Join-Path $PSScriptRoot 'Common.ps1')
$root = 'C:\BGC Real'; Install-Copy $root; [void](Start-Bgc $root); Check 'starts' (Wait-For { Get-Token } 60)
[void](Api '/api/steamcmd' ''); Check 'installs SteamCMD' (Wait-For { $h = Api '/api/helpers'; $h.steam -and -not $h.steamBusy } 240); $h = Api '/api/helpers'
$g = $h.games.valheim; $dir = "$root\valheim"
$r = Api '/api/script' @{ name = $g.name; id = 'valheim'; app = $g.app; steamApp = $g.steamApp; setAppId = $true; exe = $g.exe; args = $g.args }; Check 'writes a start script' ($r.path -and (Test-Path $r.path)) $r.error
Get-Content $r.path | ForEach-Object { Write-Host "    $_" }
$s = Api '/api/settings'; $s.servers = @(@{ id = 'valheim'; name = $g.name; process = $g.process; start = $r.path; ports = $g.ports; queryPort = $g.queryPort; joinPort = $g.joinPort; log = ''; folder = $dir; steamApp = $g.steamApp; backup = 'Valheim'; backupOn = $true; saves = @("$dir\saves"); configs = @(); schema = 'valheim'; staysStopped = $true; morningUpdate = $false; autoUpdate = $false; autoStart = $false; dailyAt = '' })
$x = Api '/api/settings' $s; Check 'adds it' $x.ok $x.error; [void](Api '/api/start/valheim' '')
Check 'downloads and starts' (Wait-For { (Get-Status).servers[0].running } 600)
Check 'makes a world' (Wait-For { @(Get-ChildItem "$dir\saves" -Recurse -Include *.fwl*, *.db* -ErrorAction SilentlyContinue).Count } 240)
Check 'counts players' (Wait-For { $q = (Get-Status).servers[0].players; $null -ne $q -and $q.max -gt 0 } 120)
Check 'knows its build' (Wait-For { (Get-Status).servers[0].build -match '^\d+$' } 60)
[void](Wait-For { -not (Get-Status).servers[0].busy } 60); $t0 = Get-Date
[void](Api '/api/stop/valheim' ''); Check 'stops' (Wait-For { -not (Get-Status).servers[0].running } 70); $sec = ((Get-Date) - $t0).TotalSeconds; Check 'closed by itself, not by force' ($sec -lt 38) "$sec s"; Write-Host "      took $([int]$sec) s"
Get-ChildItem "$dir\saves", "$env:USERPROFILE\AppData\LocalLow\IronGate" -Recurse -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "      $($_.FullName) $($_.Length)" }
Check 'world is saved' (@(Get-ChildItem "$dir\saves" -Recurse -Include *.db* -ErrorAction SilentlyContinue).Count -gt 0)
Show-Logs $root; Get-BgcProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
if ($fails) { Write-Host "$fails failed"; exit 1 }; Write-Host 'All passed'
