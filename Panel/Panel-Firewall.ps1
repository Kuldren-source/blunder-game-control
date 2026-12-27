# Points existing Windows Firewall rules at a game server's new folder after a move. Runs with your permission, and only
# edits rules for programs that were inside the old folder. It never adds a rule or opens anything new.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$fw = New-Object -ComObject HNetCfg.FwPolicy2; $bad = 0
foreach ($p in @(([IO.File]::ReadAllText((Join-Path $here 'move-firewall.json')) | ConvertFrom-Json).pairs)) {
    if ($p.from -notmatch '^[A-Za-z]:\\[^\\]+' -or $p.to -notmatch '^[A-Za-z]:\\[^\\]+') { continue }
    foreach ($r in @($fw.Rules | Where-Object { $_.ApplicationName -and $_.ApplicationName.ToLower().StartsWith($p.from.ToLower() + '\') })) {
        $new = $p.to + $r.ApplicationName.Substring($p.from.Length)
        try { if (Test-Path -LiteralPath $new) { $r.ApplicationName = $new } } catch { $bad++ }
    }
}
exit $bad
