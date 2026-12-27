# Reads and changes the Windows Task Scheduler jobs that matter to BGC: PC restarts, backups, and scripts in the games folder.
# Changing one can need permission. Windows then asks, and nothing changes unless you click Yes.
param([ValidateSet('list', 'apply')][string]$Mode = 'list', [switch]$Ask, [switch]$Raised)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path; $root = Split-Path -Parent $here
$inv = [Globalization.CultureInfo]::InvariantCulture; $enc = New-Object Text.UTF8Encoding($false)
. (Join-Path $here 'Panel-Common.ps1')
$gamesDir = $root.ToLower(); try { $gamesDir = (Get-GamesDir (Read-Settings (Join-Path $here 'servers.json')) $root).ToLower() } catch { }
$listFile = Join-Path $here 'win-tasks.json'; $askFile = Join-Path $here 'win-change.json'; $doneFile = Join-Path $here 'win-result.json'
function Save-Json($file, $data) { Save-Text $file (ConvertTo-Json $data -Depth 6) }
function Get-Kind($t) {
    if ($t.TaskPath -like '\Microsoft\*') { return '' }
    $a = (@($t.Actions) | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' '
    if ($a -match '(?i)shutdown(\.exe)?["\s]+.*[/-]r|Restart-Computer') { return 'Restarts the PC' }
    if ($a -match '(?i)backup') { return 'Backs up' }
    if ($a -match '(?i)Midday-Update') { return 'Updates and restarts games' }
    if ($a.ToLower().Contains($root.ToLower() + '\') -or $a.ToLower().Contains($gamesDir + '\')) { $m = [regex]::Match($a, '([^\\"]+\.(ps1|bat|cmd|exe))["\s]*[^\\]*$'); return 'Runs ' + $m.Groups[1].Value }
    ''
}
function Test-Timed($g) { $g.StartBoundary -and "$($g.CimClass.CimClassName)" -match 'Daily|Weekly' }
function Get-List {
    foreach ($t in Get-ScheduledTask) {
        $k = Get-Kind $t; if (-not $k) { continue }
        $g = @(@($t.Triggers) | Where-Object { Test-Timed $_ }); if (-not $g.Count) { continue }
        @{ path = $t.TaskPath + $t.TaskName; name = $t.TaskName; kind = $k; on = ("$($t.State)" -ne 'Disabled'); times = @($g | ForEach-Object { ([DateTime]$_.StartBoundary).ToString('HH:mm', $inv) }); weekly = [bool]@($g | Where-Object { "$($_.CimClass.CimClassName)" -match 'Weekly' }).Count }
    }
}
function Save-List([string[]]$gone) {
    # jobs only an administrator can see stay listed from the last time you gave permission
    $l = @(Get-List)
    if (-not $Raised -and (Test-Path $listFile)) { try { foreach ($o in @(([IO.File]::ReadAllText($listFile) | ConvertFrom-Json).tasks)) { if ($o -and $gone -notcontains $o.path -and -not @($l | Where-Object { $_.path -eq $o.path }).Count) { $l += $o } } } catch { } }
    Save-Json $listFile @{ at = (Get-Date -Format 's'); tasks = @($l) }
}
function Set-One($c) {
    $i = $c.path.LastIndexOf('\'); $p = $c.path.Substring(0, $i + 1); $n = $c.path.Substring($i + 1)
    $t = Get-ScheduledTask | Where-Object { $_.TaskPath -eq $p -and $_.TaskName -eq $n } | Select-Object -First 1
    if (-not $t) { if ($Raised) { return 'gone' }; return 'denied' }
    if (-not (Get-Kind $t)) { return 'BGC does not manage that one' }
    $all = @($t.Triggers); $g = @($all | Where-Object { Test-Timed $_ }); $new = @($c.times); $moved = $false
    if ($new.Count -ne $g.Count) { return 'it changed in Windows since this page loaded, so nothing was changed' }
    for ($k = 0; $k -lt $g.Count; $k++) {
        $was = [DateTime]$g[$k].StartBoundary
        if ($new[$k] -match '^([01]\d|2[0-3]):[0-5]\d$' -and $was.ToString('HH:mm', $inv) -ne $new[$k]) { $g[$k].StartBoundary = $was.ToString('yyyy-MM-dd', $inv) + 'T' + $new[$k] + ':00'; $moved = $true }
    }
    try {
        if ($moved) { [void](Set-ScheduledTask -TaskPath $p -TaskName $n -Trigger $all -ErrorAction Stop) }
        $on = "$($t.State)" -ne 'Disabled'
        if ($on -and -not $c.on) { [void](Disable-ScheduledTask -TaskPath $p -TaskName $n -ErrorAction Stop) } elseif (-not $on -and $c.on) { [void](Enable-ScheduledTask -TaskPath $p -TaskName $n -ErrorAction Stop) }
        'ok'
    } catch { if ($_.Exception.Message -match '(?i)denied|0x80070005') { 'denied' } else { $_.Exception.Message.Trim() } }
}
function Start-Raised($m) {
    $a = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $MyInvocation.ScriptName + '" -Raised -Mode ' + $m
    try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList $a -Wait; $true } catch { $false }
}
if ($Mode -eq 'list') { if ($Ask -and -not $Raised) { if (-not (Start-Raised 'list')) { Save-Json $doneFile @{ at = (Get-Date).Ticks.ToString(); msg = 'Windows did not get a Yes, so nothing was changed.' } } } else { Save-List @() }; exit 0 }

$want = @(([IO.File]::ReadAllText($askFile) | ConvertFrom-Json).changes); $bad = @(); $locked = @(); $gone = @(); $ok = 0
foreach ($c in $want) { $r = Set-One $c; $nm = $c.path.Substring($c.path.LastIndexOf('\') + 1)
    if ($r -eq 'ok') { $ok++; Add-Content (Join-Path $here 'actions.log') ("{0}  Windows: {1} set to {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $nm, $(if ($c.on) { @($c.times) -join ', ' } else { 'off' })) }
    elseif ($r -eq 'denied' -and -not $Raised) { $locked += $c } elseif ($r -eq 'gone') { $gone += $c.path; $bad += "$nm is no longer in Windows" } elseif ($r -eq 'denied') { $bad += "$nm is locked, even with permission" } else { $bad += "${nm}: $r" } }
if ($locked.Count) {
    # finish the rest with permission; that copy writes the result
    Save-Json $askFile @{ changes = @($locked) }
    if (Start-Raised 'apply') { exit 0 }
    $bad += 'Windows did not get a Yes, so ' + $(if ($ok) { 'some changes were' } else { 'nothing was' }) + $(if ($ok) { ' not made.' } else { ' changed.' })
}
Save-List $gone
Save-Json $doneFile @{ at = (Get-Date).Ticks.ToString(); msg = ($bad -join '. ') }
