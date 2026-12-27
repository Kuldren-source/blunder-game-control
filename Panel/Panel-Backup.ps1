# Backs up one game (-Id vrising) or every game that has backups on (-Id all).
# Folders, location and how many copies to keep are set in BGC.
param([string]$Id = 'all')
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Panel-Common.ps1')
$cfg  = Read-Settings (Join-Path $here 'servers.json')
$log  = Join-Path $here 'actions.log'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$lock = New-Object Threading.Mutex($false, 'BlunderPanelBackup')
try { [void]$lock.WaitOne(1800000) } catch { }
function Test-Zip($file, $count, $bytes) {
    # open the finished copy and read every file inside, so a damaged backup is caught now and not on restore day
    $z = [IO.Compression.ZipFile]::OpenRead($file); $n = 0; $sum = 0.0; $buf = New-Object byte[] 1048576
    try { foreach ($e in $z.Entries) { if ($e.FullName -match '[\\/]$') { continue }; $n++; $st = $e.Open(); $got = 0.0; try { while (($k = $st.Read($buf, 0, $buf.Length)) -gt 0) { $got += $k } } finally { $st.Close() }; if ($got -ne $e.Length) { return $false }; $sum += $got } } finally { $z.Dispose() }
    $n -eq $count -and $sum -eq $bytes
}
function Say($n, $m) { Write-Host "$n $m"; Add-Content -Path $log -Value ("{0}  {1}: {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $n, $m) }

$bad = 0
foreach ($s in $cfg.servers) {
    if ($Id -eq 'all') { if (-not $s.backupOn) { continue } } elseif ($s.id -ne $Id) { continue }
    $paths = @($s.saves | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    if (-not $paths.Count) { if ($Id -ne 'all') { Say $s.name 'no save files found to back up'; $bad++ }; continue }
    $work = Join-Path ([IO.Path]::GetTempPath()) ('panel-backup-' + $s.id)
    try {
        if (Test-Path $work) { Remove-Item $work -Recurse -Force }
        New-Item -ItemType Directory -Path "$work\files" -Force | Out-Null
        $skipped = $false
        # copy first, then zip the copy: the game can keep running
        foreach ($p in $paths) {
            $leaf = Split-Path -Leaf $p
            if (Test-Path -LiteralPath $p -PathType Container) {
                robocopy $p "$work\files\$leaf" /E /XF LOCK /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
                if ($LASTEXITCODE -ge 8) { $skipped = $true }
            } else { Copy-Item -LiteralPath $p "$work\files\$leaf" -Force }
        }
        $dir = Join-Path $cfg.backup.root $s.backup
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop | Out-Null }
        $name = '{0}_{1}.zip' -f $s.backup, (Get-Date -Format 'yyyy-MM-dd_HHmmss')
        $src = @(Get-ChildItem "$work\files" -Recurse -File -Force); $raw = [double]($src | Measure-Object Length -Sum).Sum
        if (-not $src.Count) { throw 'nothing was copied' }
        [IO.Compression.ZipFile]::CreateFromDirectory("$work\files", "$work\$name", 'Optimal', $false)
        Copy-Item "$work\$name" (Join-Path $dir $name) -Force -ErrorAction Stop
        if (-not (Test-Zip (Join-Path $dir $name) $src.Count $raw)) { throw 'the finished backup did not check out' }
        $ok = 1; if ($skipped) { $ok = 0 }
        Add-Content (Join-Path $here 'backup-info.csv') ('{0},{1},{2},{3},{4},{5},{6}' -f (Get-Date -Format 's'), $s.id, $name, (Get-Item "$work\$name").Length, [long]$raw, $src.Count, $ok)
        $mb = [Math]::Round((Get-Item "$work\$name").Length / 1MB, 1)
        # only prune once the new copy is safely there
        Get-ChildItem -LiteralPath $dir -Filter ($s.backup + '_*.zip') | Sort-Object LastWriteTime -Descending | Select-Object -Skip ([Math]::Max(1, [int]$cfg.backup.keep)) | Remove-Item -Force
        if ($skipped) { Say $s.name "backed up, $mb MB, but some locked files were skipped"; $bad++ } else { Say $s.name "backed up and checked, $mb MB" }
    } catch { Say $s.name ('backup FAILED: ' + $_.Exception.Message); $bad++ }
    finally { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }
}
try { $lock.ReleaseMutex() } catch { }
exit $bad
