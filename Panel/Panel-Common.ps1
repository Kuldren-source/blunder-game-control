# Shared helpers.
$steamCmd = 'C:\SteamCMD\steamcmd.exe'
function Save-Text($file, [string]$text) {
    # write a new copy, then swap it in, so a crash or power cut can never leave half a file
    $new = "$file.new"; [IO.File]::WriteAllText($new, $text, (New-Object Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $file) { [IO.File]::Replace($new, $file, [NullString]::Value) } else { [IO.File]::Move($new, $file) }
}
function Read-Settings($file) {
    # falls back to the last good copy if the file is damaged
    foreach ($f in $file, "$file.bak") { try { $c = [IO.File]::ReadAllText($f) | ConvertFrom-Json; if ($c -and $c.PSObject.Properties['servers']) { return $c } } catch { } }
    throw "Cannot read $file"
}
function Close-Games($list) {
    # Asks each server to shut down the way Ctrl+C in its window would, so it saves. Anything still up after 40 seconds is ended.
    $list = @($list | Where-Object { $_ }); if (-not $list.Count) { return }
    if (-not ('Bgc.Con' -as [type])) {
        Add-Type -Namespace Bgc -Name Con -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool FreeConsole(); [DllImport("kernel32.dll")] public static extern bool AttachConsole(uint id); [DllImport("kernel32.dll")] public static extern bool SetConsoleCtrlHandler(IntPtr h, bool add); [DllImport("kernel32.dll")] public static extern bool GenerateConsoleCtrlEvent(uint e, uint group);'
    }
    [void][Bgc.Con]::SetConsoleCtrlHandler([IntPtr]::Zero, $true)      # this script must not stop itself
    foreach ($p in $list) {
        [void][Bgc.Con]::FreeConsole()
        if ([Bgc.Con]::AttachConsole([uint32]$p.Id)) { [void][Bgc.Con]::GenerateConsoleCtrlEvent(0, 0); Start-Sleep -Milliseconds 300; [void][Bgc.Con]::FreeConsole() }
        else { try { [void]$p.CloseMainWindow() } catch { } }          # no console: close its window instead
    }
    $until = (Get-Date).AddSeconds(40)
    while (@($list | Where-Object { -not $_.HasExited }).Count -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 500 }
    foreach ($p in $list) { if (-not $p.HasExited) { & "$env:SystemRoot\System32\taskkill.exe" /f /pid $p.Id 2>&1 | Out-Null } }
    Start-Sleep -Seconds 1
    # programs started from here copy this setting, and a game that ignores Ctrl+C could never be closed cleanly again
    [void][Bgc.Con]::SetConsoleCtrlHandler([IntPtr]::Zero, $false)
}
function Get-GamesDir($cfg, $root) {
    # the folder new servers go in. Older setups kept them next to the Panel folder
    if ($cfg.PSObject.Properties['gamesRoot'] -and $cfg.gamesRoot) { return ([string]$cfg.gamesRoot).TrimEnd('\') }
    $root
}
function Get-Flag($s, $games) { $d = $games; if ($s.start) { $d = Split-Path -Parent $s.start }; Join-Path $d ($s.id + '.paused') }
function Test-Dir([string]$p) {
    # '' if a folder is a sensible place for game servers, or the reason it is not
    if ($p -notmatch '^[A-Za-z]:\\[^\\]' -or $p -match '\\\.\.?(\\|$)' -or $p -match '\\\\') { return 'Pick a folder on a drive in this PC, like D:\GameServers.' }
    if ($p.Substring(2) -match '[%&|<>^!"*?:/]') { return 'That folder has a character start scripts cannot use. Letters, numbers, spaces and dashes are fine.' }
    if ($p.Length -gt 100) { return 'That folder name is too long. Pick a shorter one.' }
    foreach ($w in $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData) { if ($w -and ($p + '\').ToLower().StartsWith($w.ToLower() + '\')) { return 'Windows protects that folder. Pick one like D:\GameServers.' } }
    try { $d = New-Object IO.DriveInfo($p.Substring(0, 1)); if (-not $d.IsReady -or $d.DriveType -ne 'Fixed') { return 'Pick a drive that is built into this PC. Network and removable drives can stop servers mid-game.' } } catch { return 'That drive is not there.' }
    ''
}
function Test-Movable($cfg, $s, [string]$from, [string]$root) {
    # refuses to move a folder that holds more than this one server
    $f = ($from.TrimEnd('\') + '\').ToLower(); $no = 'its folder holds other things too, so BGC will not move it. Check Server folder in its options.'
    if ($f -notmatch '^[a-z]:\\[^\\]') { return $no }
    $keep = @($root, (Get-GamesDir $cfg $root), $env:SystemRoot, $env:ProgramFiles, $env:USERPROFILE, (Split-Path -Parent $steamCmd)) + @($cfg.servers | Where-Object { $_.id -ne $s.id -and $_.folder } | ForEach-Object { $_.folder })
    foreach ($k in $keep) { if ($k -and (($k.TrimEnd('\') + '\').ToLower().StartsWith($f))) { return $no } }
    ''
}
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
