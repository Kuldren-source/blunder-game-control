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
