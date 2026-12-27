# Asks Steam for the newest public build of each installed server. Writes updates.json for the panel.
param([string]$SteamCmd = 'C:\SteamCMD\steamcmd.exe')
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$cfg  = Get-Content (Join-Path $here 'servers.json') -Raw | ConvertFrom-Json
. (Join-Path $here 'Panel-Common.ps1')
$ids  = @(foreach ($s in $cfg.servers) { $m = Get-ServerManifest (Get-ServerFolder $s $root); if ($m) { $m.BaseName.Substring(12) } }) | Select-Object -Unique
$found = @{}
# wait for any running SteamCMD (a server updating itself) to finish first
$until = (Get-Date).AddMinutes(10)
while ((Get-Process -Name steamcmd -ErrorAction SilentlyContinue) -and (Get-Date) -lt $until) { Start-Sleep -Seconds 5 }
if (@($ids).Count -and (Test-Path $SteamCmd)) {
    $a = @('+login', 'anonymous', '+app_info_update', '1'); foreach ($i in $ids) { $a += '+app_info_print', $i }; $a += '+quit'
    $text = (& $SteamCmd $a 2>&1 | ForEach-Object { [string]$_ }) -join "`n"
    foreach ($i in $ids) {
        $at = [regex]::Match($text, '(?m)^\s*"' + $i + '"\s*$'); if (-not $at.Success) { continue }
        $part = $text.Substring($at.Index); $next = [regex]::Match($part.Substring(5), '(?m)^"\d+"\s*$'); if ($next.Success) { $part = $part.Substring(0, $next.Index + 5) }
        $m = [regex]::Match($part, '"branches"\s*\{\s*"public"\s*\{[^}]*?"buildid"\s+"(\d+)"'); if ($m.Success) { $found[$i] = $m.Groups[1].Value }
    }
}
# SteamCMD sometimes answers with nothing; a public mirror of the same data fills the gaps
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
foreach ($i in $ids) {
    if ($found.ContainsKey($i)) { continue }
    try { $b = (Invoke-RestMethod "https://api.steamcmd.net/v1/info/$i" -TimeoutSec 20).data."$i".depots.branches.public.buildid; if ($b -match '^\d+$') { $found[$i] = [string]$b } } catch { }
}
if ($found.Count) { [IO.File]::WriteAllText((Join-Path $here 'updates.json'), (ConvertTo-Json @{ at = (Get-Date).ToString('s'); apps = $found } -Compress), (New-Object Text.UTF8Encoding($false))) }
