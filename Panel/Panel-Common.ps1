# Shared helpers.
function Get-ServerFolder($s, $root) {
    # where Steam installed this server: the folder in its settings, or the one its start script names
    $try = @()
    if ($s.PSObject.Properties['folder'] -and $s.folder) { $try += $s.folder }
    if ($s.start -and (Test-Path -LiteralPath $s.start)) {
        $m = [regex]::Match([IO.File]::ReadAllText($s.start), '(?i)\+?force_install_dir\s+(?:"([^"]+)"|(\S+))')
        if ($m.Success) { $try += ($m.Groups[1].Value + $m.Groups[2].Value) }
        $try += (Split-Path -Parent $s.start)
    }
    $try += (Join-Path $root $s.id)
    foreach ($f in $try) { if ($f -and (Get-ServerManifest $f)) { return $f } }
    $try[0]
}
function Get-ServerManifest($folder) {
    # 228980 is Steam's shared runtime files, not the game
    @(Get-ChildItem (Join-Path $folder 'steamapps\appmanifest_*.acf') -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'appmanifest_228980.acf' }) | Select-Object -First 1
}
function Get-Build($file) { if (-not $file) { return '' }; $m = [regex]::Match([IO.File]::ReadAllText($file.FullName), '"buildid"\s+"(\d+)"'); if ($m.Success) { $m.Groups[1].Value } else { '' } }
