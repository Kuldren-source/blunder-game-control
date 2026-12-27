# Looks through the backup folder for the panel. Runs on its own because that folder can be
# a cloud or network drive that stalls, and the panel must never wait for it.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg  = [IO.File]::ReadAllText((Join-Path $here 'servers.json')) | ConvertFrom-Json
$inv  = [Globalization.CultureInfo]::InvariantCulture; $enc = New-Object Text.UTF8Encoding($false)
$ok = Test-Path $cfg.backup.root; $files = @()
foreach ($s in $cfg.servers) {
    $dir = Join-Path $cfg.backup.root $s.backup
    if ($ok -and (Test-Path $dir)) {
        foreach ($f in Get-ChildItem $dir -Filter '*.zip' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) { $files += @{ id = $s.id; name = $f.Name; time = $f.LastWriteTime.ToString('s'); size = [double]$f.Length; path = $f.FullName } }
    }
}
$out = Join-Path $here 'backup-list.json'
[IO.File]::WriteAllText("$out.new", (ConvertTo-Json @{ root = $cfg.backup.root; ok = $ok; files = @($files | ForEach-Object { @{ id = $_.id; name = $_.name; time = $_.time; size = $_.size } }) } -Depth 4), $enc)
Move-Item "$out.new" $out -Force
# how big the saves inside each older backup were, so the size chart can start before today
$sf = Join-Path $here 'zip-sizes.csv'; $known = @{}
if (Test-Path $sf) { foreach ($l in [IO.File]::ReadAllLines($sf)) { $known[$l.Split(',')[1]] = 1 } }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
foreach ($f in $files) {
    if ($known.ContainsKey($f.name)) { continue }
    $b = 0.0; try { $z = [IO.Compression.ZipFile]::OpenRead($f.path); try { foreach ($e in $z.Entries) { $b += $e.Length } } finally { $z.Dispose() } } catch { continue }
    [IO.File]::AppendAllText($sf, [string]::Format($inv, "{0},{1},{2},{3:0}`r`n", $f.id, $f.name, $f.time, $b))
}
