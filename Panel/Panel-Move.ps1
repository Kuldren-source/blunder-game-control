# Moves one or more game servers to another folder or drive. BGC queues the job in move-job.json.
# For each server: close it so it saves, copy it, check the copy, point the settings and start script at it, remove the old one, start it again.
# The original is not touched until the copy checks out, so a failed or interrupted move leaves the server where it was.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path; $root = Split-Path -Parent $here
. (Join-Path $here 'Panel-Common.ps1')
$cfgFile = Join-Path $here 'servers.json'; $stateFile = Join-Path $here 'move-state.json'
$job = [IO.File]::ReadAllText((Join-Path $here 'move-job.json')) | ConvertFrom-Json
$to = ([string]$job.to).TrimEnd('\'); $moved = @(); $notes = @()
function Say($n, $m) { Add-Content (Join-Path $here 'actions.log') ("{0}  {1}: {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $n, $m) }
function Show($state, $name, $step, $pct, $msg) { try { Save-Text $stateFile (ConvertTo-Json @{ pid = $PID; state = $state; name = $name; step = $step; pct = [int]$pct; msg = $msg; at = (Get-Date -Format 's') } -Compress) } catch { } }
function Get-Tree($dir) { $n = 0; $b = 0.0; if (Test-Path -LiteralPath $dir) { foreach ($f in (New-Object IO.DirectoryInfo($dir)).EnumerateFiles('*', 'AllDirectories')) { $n++; $b += $f.Length } }; @{ n = $n; b = $b } }
function Set-Path([string]$text, [string]$old, [string]$new) {
    # swaps a folder at the start of any path in the text; "C:\Games\vein" must not match "C:\Games\vein2"
    [regex]::Replace($text, [regex]::Escape($old) + '(?=$|[\\"''\s;)])', { param($m) $new }, 'IgnoreCase')
}
function Save-Cfg($c) { Copy-Item $cfgFile "$cfgFile.bak" -Force; Save-Text $cfgFile (ConvertTo-Json $c -Depth 8) }
function Move-Tree($from, $dest, $name) {
    if (Test-Path -LiteralPath $dest) { if (@(Get-ChildItem -LiteralPath $dest -Force).Count) { throw "$dest already has files in it" }; Remove-Item -LiteralPath $dest -Force }
    if ([IO.Path]::GetPathRoot($from) -eq [IO.Path]::GetPathRoot($dest)) {
        Show 'working' $name 'Moving' 50 ''
        for ($i = 0; ; $i++) { try { [IO.Directory]::Move($from, $dest); break } catch { if ($i -ge 5) { throw 'a file in its folder is in use. Close anything that has it open and try again' }; Start-Sleep -Seconds 2 } }
        return
    }
    $size = Get-Tree $from; $free = (New-Object IO.DriveInfo($dest.Substring(0, 1))).AvailableFreeSpace
    if ($free -lt $size.b * 1.02 + 1GB) { throw ('not enough room. It needs {0:0.0} GB and the drive has {1:0.0} GB free' -f ($size.b / 1GB + 1), ($free / 1GB)) }
    $part = "$dest.moving"; if (Test-Path -LiteralPath $part) { Remove-Item -LiteralPath $part -Recurse -Force }      # left over from an interrupted try
    try {
        $p = Start-Process "$env:SystemRoot\System32\robocopy.exe" -ArgumentList ('"' + $from + '" "' + $part + '" /E /COPY:DAT /DCOPY:DAT /XJ /R:3 /W:2 /MT:8 /NFL /NDL /NJH /NJS /NP') -WindowStyle Hidden -PassThru; [void]$p.Handle
        while (-not $p.WaitForExit(2500)) { try { $b = (Get-Tree $part).b } catch { continue }; Show 'working' $name 'Copying' ([Math]::Min(99.0, 100 * $b / [Math]::Max(1.0, $size.b))) ('{0:0.0} of {1:0.0} GB' -f ($b / 1GB), ($size.b / 1GB)) }
        if ($p.ExitCode -ge 8) { throw 'some files could not be copied. One may be in use' }
        Show 'working' $name 'Checking the copy' 99 ''
        $a = Get-Tree $from; $b = Get-Tree $part
        if ($a.n -ne $b.n -or $a.b -ne $b.b) { throw 'the copy did not match the original' }
        [IO.Directory]::Move($part, $dest)
    } catch { Remove-Item -LiteralPath $part -Recurse -Force -ErrorAction SilentlyContinue; throw }
}
function Remove-Old($dir) {
    for ($i = 0; $i -lt 5 -and (Test-Path -LiteralPath $dir); $i++) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue; if (Test-Path -LiteralPath $dir) { Start-Sleep -Seconds 2 } }
    if (Test-Path -LiteralPath $dir) { $script:notes += "Some old files are still in $dir. You can delete that folder." }
}
$failed = ''
try {
    if (-not (Test-Path -LiteralPath $to)) { [void](New-Item -ItemType Directory -Path $to -Force -ErrorAction Stop) }
    foreach ($id in @($job.ids)) {
        $cfg = Read-Settings $cfgFile; $s = $cfg.servers | Where-Object { $_.id -eq $id }; if (-not $s) { continue }
        Show 'working' $s.name 'Closing the server' 0 ''
        $from = [string](Get-ServerFolder $s (Get-GamesDir $cfg $root)); $from = $from.TrimEnd('\'); $has = Test-Path -LiteralPath $from
        $dest = Join-Path $to (Split-Path -Leaf $from); $script = ''; if ($s.start) { $script = Split-Path -Leaf $s.start }
        $why = Test-Movable $cfg $s $from $root; if ($why) { throw "$($s.name): $why" }
        $loops = @(); if ($script) { $loops = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object { $_.CommandLine -and $_.CommandLine.ToLower().Contains($script.ToLower()) }) }
        $up = @(Get-Process -Name $s.process -ErrorAction SilentlyContinue).Count -gt 0 -or $loops.Count -gt 0
        $loops | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        $until = (Get-Date).AddMinutes(15); while ((Get-Process -Name steamcmd -ErrorAction SilentlyContinue) -and (Get-Date) -lt $until) { Start-Sleep -Seconds 3 }
        Close-Games @(Get-Process -Name $s.process -ErrorAction SilentlyContinue)
        $did = $false; $newStart = ''
        try {
            if (@(Get-Process -Name $s.process -ErrorAction SilentlyContinue).Count) { throw 'it would not close' }
            $same = $from -eq $dest
            if ($has -and -not $same) { Say $s.name "moving to $dest"; Move-Tree $from $dest $s.name; $did = $true }
            # the start script moves too, next to the server's new folder
            $newStart = [string]$s.start
            if ($s.start -and (Test-Path -LiteralPath $s.start)) {
                $newStart = Join-Path $to $script; $oldDir = (Split-Path -Parent $s.start).TrimEnd('\')
                if ($newStart -ne $s.start) {
                    if (Test-Path -LiteralPath $newStart) { throw "$newStart already exists" }
                    $t = [IO.File]::ReadAllText($s.start, [Text.Encoding]::Default); $ours = $t.Contains('Paused from Blunder Game Control')
                    $t = Set-Path (Set-Path $t $from $dest) "$oldDir\$id.paused" "$to\$id.paused"
                    [IO.File]::WriteAllText($newStart, $t, [Text.Encoding]::Default)
                }
            }
            $oldStart = [string]$s.start; $s.start = $newStart; $s.folder = $dest
            $s.log = Set-Path ([string]$s.log) $from $dest; $s.saves = @($s.saves | ForEach-Object { Set-Path ([string]$_) $from $dest })
            foreach ($c in @($s.configs)) { if ($c) { $c.path = Set-Path ([string]$c.path) $from $dest; if ($c.PSObject.Properties['after'] -and $c.after) { $c.after = Set-Path ([string]$c.after) $from $dest } } }
            Save-Cfg $cfg
        } catch {
            $m = $_.Exception.Message
            if ($did) {
                # the files are at the new place but the settings could not be changed: put them back
                try { if (Test-Path -LiteralPath $from) { Remove-Item -LiteralPath $dest -Recurse -Force } else { [IO.Directory]::Move($dest, $from) } } catch { $m += ". Its files are in $dest" }
            }
            if ($newStart -and $newStart -ne $s.start -and (Test-Path -LiteralPath $newStart) -and $m -notlike '*already exists') { Remove-Item -LiteralPath $newStart -Force -ErrorAction SilentlyContinue }
            if ($up -and $s.start) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'Panel-Action.ps1') -Id $id -Action start | Out-Null }
            throw "$($s.name) was not moved: $m"
        }
        if ($did) { Remove-Old $from; $moved += @{ from = $from; to = $dest } }
        if ($oldStart -and $oldStart -ne $newStart) {
            $of = Join-Path (Split-Path -Parent $oldStart) "$id.paused"; if (Test-Path -LiteralPath $of) { Move-Item -LiteralPath $of (Join-Path $to "$id.paused") -Force }
            # a script you made may be used by something else, so leave a pointer to the new one
            if ($ours) { Remove-Item -LiteralPath $oldStart -Force -ErrorAction SilentlyContinue } else { [IO.File]::WriteAllText($oldStart, "@echo off`r`nREM This server moved. BGC uses the script below now.`r`ncall `"$newStart`"`r`n", [Text.Encoding]::Default) }
        }
        Say $s.name "now in $dest"
        if ($up -and $s.start) { Show 'working' $s.name 'Starting it again' 100 ''; & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'Panel-Action.ps1') -Id $id -Action start | Out-Null }
    }
    if ($job.all) {
        $cfg = Read-Settings $cfgFile; $old = Get-GamesDir $cfg $root; $b = ([string]$cfg.backup.root).TrimEnd('\')
        if ($b -like "$old\*" -and $b -notlike "$root\Panel*" -and (Test-Path -LiteralPath $b)) {
            $nb = Join-Path $to (Split-Path -Leaf $b)
            try { if ($nb -ne $b) { Move-Tree $b $nb 'Backups'; $cfg.backup.root = $nb; Save-Cfg $cfg; Remove-Old $b } } catch { $notes += "Backups stayed in ${b}: $($_.Exception.Message)." }
        }
        $cfg | Add-Member -NotePropertyName gamesRoot -NotePropertyValue $to -Force; Save-Cfg $cfg
    }
} catch { $failed = $_.Exception.Message }
# Windows Firewall lets programs in by their full path, so friends could not join until those rules follow the move
try {
    $fw = New-Object -ComObject HNetCfg.FwPolicy2
    $hit = @($moved | Where-Object { $f = $_.from; @($fw.Rules | Where-Object { $_.ApplicationName -and $_.ApplicationName.ToLower().StartsWith($f.ToLower() + '\') }).Count })
    if ($hit.Count) {
        Show 'working' 'Windows Firewall' 'Click Yes if Windows asks' 100 ''
        Save-Text (Join-Path $here 'move-firewall.json') (ConvertTo-Json @{ pairs = @($hit) } -Depth 4)
        $ok = $false; try { $p = Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $here 'Panel-Firewall.ps1') + '"'); [void]$p.Handle; $ok = $p.WaitForExit(120000) -and $p.ExitCode -eq 0 } catch { }
        if (-not $ok) { $notes += 'Windows Firewall still points at the old folder, so friends may not get in. If Windows asks about the game, choose Allow.' }
    }
} catch { }
if ($failed) { Say 'Move' $failed; Show 'failed' '' '' 0 ((@($failed.TrimEnd('.') + '.') + $notes) -join ' ') }
else { Show 'done' '' '' 100 ((@("Moved to $to.") + $notes) -join ' ') }
Remove-Item (Join-Path $here 'move-job.json') -Force -ErrorAction SilentlyContinue
