# Runs one start / stop / restart / apply for the panel. Usage: Panel-Action.ps1 -Id vrising -Action restart
# update = stop it, let SteamCMD install the newest version, start it again if it was running.
# apply = stop the server, write the settings saved in the panel, start it again if it was running.
param([string]$Id, [ValidateSet('start','stop','restart','apply','update')][string]$Action)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$cfg  = Get-Content (Join-Path $here 'servers.json') -Raw | ConvertFrom-Json
$s    = $cfg.servers | Where-Object { $_.id -eq $Id }
$log  = Join-Path $here 'actions.log'
. (Join-Path $here 'Panel-Common.ps1')
function Say($m) { Add-Content -Path $log -Value ("{0}  {1}: {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $s.name, $m) }
if (-not $s -or (-not $s.start -and $Action -notin 'apply', 'update')) { exit 1 }
$flag   = Join-Path $root ($s.id + '.paused')
$script = ''; if ($s.start) { $script = Split-Path -Leaf $s.start }

function Get-Server { @(Get-Process -Name $s.process -ErrorAction SilentlyContinue) }
function Get-Loop {
    if (-not $script) { return @() }
    @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object { $_.CommandLine -and $_.CommandLine.ToLower().Contains($script.ToLower()) })
}
function Stop-Server {
    $p = Get-Server
    if (-not $p.Count) { return }
    # ask nicely so it can save, then force anything still up
    foreach ($x in $p) { & taskkill.exe /pid $x.Id 2>&1 | Out-Null }
    $until = (Get-Date).AddSeconds(25)
    while ((Get-Server).Count -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 500 }
    foreach ($x in (Get-Server)) { & taskkill.exe /f /pid $x.Id 2>&1 | Out-Null }
    Start-Sleep -Seconds 1
}
function Start-Loop { Start-Process -FilePath 'cmd.exe' -ArgumentList ('/c ""' + $s.start + '""') -WindowStyle Minimized }

function Write-Pending {
    # Files the panel queued: pending\<id>.json holds { files: [ { path, text, after } ] }
    $pend = Join-Path $here ('pending\' + $s.id + '.json')
    if (-not (Test-Path $pend)) { return }
    $job = [IO.File]::ReadAllText($pend) | ConvertFrom-Json
    foreach ($f in $job.files) {
        try {
            $dir = Join-Path $here ('config-backups\' + $s.id)
            if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            if (Test-Path -LiteralPath $f.path) { Copy-Item -LiteralPath $f.path (Join-Path $dir ((Get-Date -Format 'yyyyMMdd-HHmmss') + '_' + (Split-Path -Leaf $f.path))) }
            [IO.File]::WriteAllText($f.path, $f.text, (New-Object Text.UTF8Encoding($false)))
            Say ('settings saved to ' + (Split-Path -Leaf $f.path))
            if ($f.after -and (Test-Path -LiteralPath $f.after)) {
                $x = Start-Process $f.after -ArgumentList ('"' + $f.path + '"') -WorkingDirectory (Split-Path -Parent $f.after) -WindowStyle Hidden -PassThru
                if (-not $x.WaitForExit(60000)) { $x.Kill(); Say 'the settings updater did not finish' }
            }
        } catch { Say ('could NOT save ' + $f.path + ': ' + $_.Exception.Message) }
    }
    Remove-Item $pend -Force
}

if ($Action -eq 'update') {
    $steam = 'C:\SteamCMD\steamcmd.exe'
    $folder = Get-ServerFolder $s $root; $mf = Get-ServerManifest $folder
    if (-not $mf) { Say 'cannot update: no Steam install found. Set its server folder in the panel.'; exit 1 }
    if (-not (Test-Path $steam)) { Say 'cannot update: SteamCMD is missing from C:\SteamCMD'; exit 1 }
    $app = $mf.BaseName.Substring(12); $was = Get-Build $mf
    $wasUp = (Get-Server).Count -gt 0; $loops = Get-Loop
    if ($wasUp -and -not $script) { Say 'close the server first, then update'; exit 1 }
    Say 'updating'
    $loops | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($wasUp) { Stop-Server }
    if ((Get-Server).Count) { Say 'could NOT stop it, so it was not updated'; exit 1 }
    $until = (Get-Date).AddMinutes(15); while ((Get-Process -Name steamcmd -ErrorAction SilentlyContinue) -and (Get-Date) -lt $until) { Start-Sleep -Seconds 3 }
    $out = ''
    for ($n = 0; $n -lt 2; $n++) {           # SteamCMD sometimes needs a second try after updating itself
        $out = (& $steam '+force_install_dir' $folder '+login' 'anonymous' '+app_update' $app 'validate' '+quit' 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
        if ($out -match "Success! App '$app'") { break }
    }
    $new = Get-Build (Get-ServerManifest $folder)
    if ($out -notmatch "Success! App '$app'") { $why = ([regex]::Match($out, "(?m)^.*(ERROR|FAILED).*$")).Value.Trim(); Say "update FAILED. $why" }
    elseif ($new -eq $was) { Say 'already up to date' } else { Say "updated to build $new" }
    if (-not ($wasUp -or $loops.Count)) { exit 0 }
    $Action = 'start'
}
if ($Action -eq 'apply') {
    $wasUp = (Get-Server).Count -gt 0
    $loops = Get-Loop
    if ($wasUp -and -not $script) { Say 'close the server first, then save again'; exit 1 }
    # end the start script first so it cannot relaunch the game before the files are written
    $loops | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($wasUp) { Say 'restarting with new settings'; Stop-Server }
    if ((Get-Server).Count) { Say 'could NOT stop it, so nothing was changed'; exit 1 }
    Write-Pending
    if (-not ($wasUp -or $loops.Count)) { exit 0 }
    $Action = 'start'
}
if ($Action -eq 'stop') {
    Set-Content -Path $flag -Value 'paused'
    Get-Loop | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Stop-Server
    if ((Get-Server).Count) { Say 'stop FAILED, still running' } else { Say 'stopped' }
}
else {
    if (Test-Path $flag) { Remove-Item $flag -Force }
    if ($Action -eq 'restart') { Say 'restarting'; Stop-Server
        if ((Get-Server).Count) { Say 'could NOT stop it. It may be running as administrator. Restart cancelled.'; exit 1 } }
    if ((Get-Loop).Count) { if ($Action -eq 'start') { Say 'start script already running' } }
    elseif ((Get-Server).Count) { Say 'already running' }
    else { Start-Loop }
    $until = (Get-Date).AddMinutes(10)   # first launch may include an update download
    while (-not (Get-Server).Count -and (Get-Date) -lt $until) { Start-Sleep -Seconds 1 }
    if ((Get-Server).Count) { Say 'running' } else { Say 'did NOT come up within 10 minutes' }
}
