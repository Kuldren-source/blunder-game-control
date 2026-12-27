# Blunder Game Control (BGC). Serves http://localhost:8787 on this PC only.
# No installs needed: plain Windows PowerShell. Settings live in servers.json.
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$cfgFile = Join-Path $here 'servers.json'
. (Join-Path $here 'Panel-Common.ps1')
if (-not (Test-Path -LiteralPath $cfgFile) -and -not (Test-Path -LiteralPath "$cfgFile.bak")) {
    # first run: no servers yet. The installer leaves the folder you picked in games-folder.txt
    $gd = $root; $gf = Join-Path $here 'games-folder.txt'
    if (Test-Path $gf) { $x = ([IO.File]::ReadAllText($gf)).Trim().TrimEnd('\'); if (-not (Test-Dir $x)) { $gd = $x } }
    Save-Text $cfgFile (ConvertTo-Json ([ordered]@{ port = 8787; closeToTray = $true; uploadMbps = 0; gamesRoot = $gd
        backup = [ordered]@{ root = (Join-Path $gd 'Backups'); keep = 14; staleHours = 36; everyHours = 0 }
        schedule = [ordered]@{ backupAt = ''; pcAt = ''; waitEmpty = $true }; servers = @() }) -Depth 8)
}
$about = @{ version = ''; build = ''; note = ''; link = ''; repo = '' }
try { $j = [IO.File]::ReadAllText((Join-Path $here 'about.json')) | ConvertFrom-Json; foreach ($k in 'version', 'build', 'note', 'link', 'repo') { $about[$k] = [string]$j.$k } } catch { }
function Read-Config {
    # adds settings that newer versions need, without touching what is already there
    $c = Read-Settings $cfgFile
    if (-not $c.PSObject.Properties['gamesRoot'] -or -not $c.gamesRoot) { $c | Add-Member -NotePropertyName gamesRoot -NotePropertyValue $root -Force }
    $script:gamesDir = Get-GamesDir $c $root
    $known = @{ vrising = 'vrising\logs\VRisingServer.log'; enshrouded = 'enshrouded\logs\enshrouded_server.log'; conan = 'conan\ConanSandbox\Saved\Logs\ConanSandbox.log'; windrose = 'windrose\R5\Saved\Logs\R5.log'; vein = 'vein\Vein\Saved\Logs\Vein.log'; palworld = ''; valheim = '' }
    if (-not $c.PSObject.Properties['closeToTray']) { $c | Add-Member -NotePropertyName closeToTray -NotePropertyValue $true }
    if (-not $c.PSObject.Properties['uploadMbps']) { $c | Add-Member -NotePropertyName uploadMbps -NotePropertyValue 0 }
    if (-not $c.PSObject.Properties['schedule']) { $c | Add-Member -NotePropertyName schedule -NotePropertyValue ([pscustomobject]@{ backupAt = ''; pcAt = ''; waitEmpty = $true }) }
    foreach ($s in $c.servers) {
        if (-not $s.PSObject.Properties['log']) { $l = ''; if ($known[$s.id]) { $l = Join-Path $gamesDir $known[$s.id] }; $s | Add-Member -NotePropertyName log -NotePropertyValue $l }
        if (-not $s.PSObject.Properties['joinPort']) { $jp = @{ vrising = 9876; enshrouded = 15637; conan = 7777; vein = 7779; valheim = 2456; palworld = 8211 }[$s.id]; $s | Add-Member -NotePropertyName joinPort -NotePropertyValue ([int]$jp) }
        if (-not $s.PSObject.Properties['autoUpdate']) { $s | Add-Member -NotePropertyName autoUpdate -NotePropertyValue $false }
        if (-not $s.PSObject.Properties['dailyAt']) { $s | Add-Member -NotePropertyName dailyAt -NotePropertyValue '' }
        if (-not $s.PSObject.Properties['folder']) { $s | Add-Member -NotePropertyName folder -NotePropertyValue '' }
        if (-not $s.folder -or -not (Get-ServerManifest $s.folder)) { $s.folder = [string](Get-ServerFolder $s $gamesDir) }
    }
    $c
}
$cfg  = Read-Config
$html = [IO.File]::ReadAllText((Join-Path $here 'panel.html'))
$histFile = Join-Path $here 'history.csv'
$inv  = [Globalization.CultureInfo]::InvariantCulture
$token = [Guid]::NewGuid().ToString('N')
$html = $html.Replace('__TOKEN__', $token).Replace('"__ABOUT__"', (ConvertTo-Json $about -Compress).Replace('<', '\u003c'))

# which files this copy is running, so it can restart itself when a newer version is put in place
$own = @('Blunder-Panel.ps1', 'Panel-Common.ps1', 'Panel-Scan.ps1', 'about.json', 'panel.html', 'phone.html' | ForEach-Object { Join-Path $here $_ })
function Get-Stamp { ($own | ForEach-Object { if (Test-Path $_) { (Get-Item $_).LastWriteTimeUtc.Ticks } }) -join '-' }
$stamp0 = Get-Stamp; $newStamp = ''
$listener = New-Object Net.HttpListener
$listener.Prefixes.Add("http://localhost:$($cfg.port)/")
for ($try = 0; $try -lt 8; $try++) {              # an older copy may need a moment to let go
    try { $listener.Start(); break } catch { $listener = New-Object Net.HttpListener; $listener.Prefixes.Add("http://localhost:$($cfg.port)/"); Start-Sleep -Milliseconds 500 }
}
if (-not $listener.IsListening) { exit 0 }       # already running

# ---------- system stats ----------
$cores = [Environment]::ProcessorCount
$cpuCounter = $null
try { $cpuCounter = New-Object Diagnostics.PerformanceCounter('Processor','% Processor Time','_Total'); [void]$cpuCounter.NextValue() } catch { }
$onWin = [Environment]::OSVersion.Platform -eq 'Win32NT'

function Get-Nic {
    $up = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {
        $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -ne 'Loopback' -and
        @($_.GetIPProperties().GatewayAddresses | Where-Object { $_.Address.ToString() -ne '0.0.0.0' }).Count }
    $up | Select-Object -First 1
}
function Get-Memory {
    if ($onWin) {
        $o = Get-CimInstance Win32_OperatingSystem
        return @{ total = [double]$o.TotalVisibleMemorySize * 1024; free = [double]$o.FreePhysicalMemory * 1024; boot = $o.LastBootUpTime }
    }
    @{ total = 64GB; free = 40GB; boot = (Get-Date).AddHours(-17) }
}

# ---------- player counts (Steam server query) ----------
function Get-Players([int]$port) {
    $u = New-Object Net.Sockets.UdpClient
    try {
        $u.Client.ReceiveTimeout = 400
        $u.Connect('127.0.0.1', $port)
        $req = [byte[]](0xFF,0xFF,0xFF,0xFF,0x54) + [Text.Encoding]::ASCII.GetBytes('Source Engine Query') + [byte[]](0)
        [void]$u.Send($req, $req.Length)
        $ep = New-Object Net.IPEndPoint([Net.IPAddress]::Any, 0)
        $r = $u.Receive([ref]$ep)
        if ($r.Length -ge 9 -and $r[4] -eq 0x41) {        # challenge
            $req2 = $req + $r[5..8]
            [void]$u.Send($req2, $req2.Length)
            $r = $u.Receive([ref]$ep)
        }
        if ($r[4] -ne 0x49) { return $null }
        $i = 6
        for ($n = 0; $n -lt 4; $n++) { while ($r[$i] -ne 0) { $i++ }; $i++ }
        $i += 2
        return @{ now = [int]$r[$i]; max = [int]$r[$i + 1] }
    } catch { return $null } finally { $u.Close() }
}

# ---------- state ----------
$state   = @{}
$players = @{}
$last    = @{ cpu = @{}; t = $null; rx = 0.0; tx = 0.0 }
$sys     = @{ cpu = 0.0; memUsed = 0.0; memTotal = 0.0; rxRate = 0.0; txRate = 0.0; nic = ''; nicSpeed = 0; boot = ''; diskFree = 0.0; diskTotal = 0.0 }
$history = New-Object Collections.ArrayList     # last 24 h, one row a minute
$daily   = @{}                                   # yyyy-MM-dd -> rx, tx bytes
$minute  = @{ game = @{}; rx = 0.0; tx = 0.0; cpu = 0.0; n = 0; at = Get-Date }
$backups = @{ score = $null; at = [DateTime]::MinValue; ok = $false; items = @() }
$jobs    = @{}
$backupJobs = @{}                                # id (or all) -> process
$traffic = @{ ok = $false; run = ''; seen = @{}; rate = @{}; minute = @{}; at = $null }
$dailyGame = @{}                                 # yyyy-MM-dd -> id -> rx, tx
$enc = New-Object Text.UTF8Encoding($false)

function Add-Day($day, [double]$rx, [double]$tx) {
    if (-not $daily.ContainsKey($day)) { $daily[$day] = @{ rx = 0.0; tx = 0.0 } }
    $daily[$day].rx += $rx; $daily[$day].tx += $tx
}
function Add-GameDay($day, $id, [double]$rx, [double]$tx) {
    if (-not $dailyGame.ContainsKey($day)) { $dailyGame[$day] = @{} }
    if (-not $dailyGame[$day].ContainsKey($id)) { $dailyGame[$day][$id] = @(0.0, 0.0) }
    $dailyGame[$day][$id][0] += $rx; $dailyGame[$day][$id][1] += $tx
}
function Read-Games([string]$txt) {              # "vrising=123/456;conan=1/2"
    $g = @{}
    foreach ($part in $txt.Split(';')) {
        $m = [regex]::Match($part, '^([a-z0-9]+)=(\d+)/(\d+)$')
        if ($m.Success) { $g[$m.Groups[1].Value] = @([double]$m.Groups[2].Value, [double]$m.Groups[3].Value) }
    }
    $g
}
# history.csv: time,rxBytes,txBytes,cpu%,memUsedBytes,players,perGame   (keeps 60 days)
if (Test-Path $histFile) {
    $cut = (Get-Date).AddDays(-60); $dayAgo = (Get-Date).AddHours(-24); $keep = New-Object Collections.ArrayList
    foreach ($line in [IO.File]::ReadAllLines($histFile)) {
        $f = $line.Split(',')
        if ($f.Length -lt 6) { continue }
        $t = [DateTime]::MinValue
        if (-not [DateTime]::TryParseExact($f[0], 'yyyy-MM-ddTHH:mm:ss', $inv, 'None', [ref]$t) -or $t -lt $cut) { continue }
        [void]$keep.Add($line)
        $rx = [double]::Parse($f[1], $inv); $tx = [double]::Parse($f[2], $inv)
        Add-Day $f[0].Substring(0, 10) $rx $tx
        $g = @{}; if ($f.Length -ge 7) { $g = Read-Games $f[6]; foreach ($k in $g.Keys) { Add-GameDay $f[0].Substring(0, 10) $k $g[$k][0] $g[$k][1] } }
        if ($t -ge $dayAgo) { [void]$history.Add(@{ t = $f[0]; rx = $rx; tx = $tx; cpu = [double]::Parse($f[3], $inv); mem = [double]::Parse($f[4], $inv); p = [int]$f[5]; g = $g }) }
    }
    [IO.File]::WriteAllLines($histFile, [string[]]$keep.ToArray())
}

# ---------- who is on ----------
$conn = @{}        # server|address -> live connection
$online = @{}      # server -> name key -> @{ name; since; ip }
$left = New-Object Collections.ArrayList
$logPos = @{}
# Valve's public Steam relay ranges, so relayed players are not shown as if that were their own address
$relays = '155.133.224.0/19', '162.254.192.0/21', '146.66.152.0/21', '185.25.180.0/22', '208.64.200.0/22', '208.78.164.0/22', '103.10.124.0/23', '103.28.54.0/23', '192.69.96.0/22', '205.196.6.0/24'
function Get-Number([string]$ip) { $b = ([Net.IPAddress]$ip).GetAddressBytes(); [Array]::Reverse($b); [BitConverter]::ToUInt32($b, 0) }
$relayNets = @($relays | ForEach-Object { $p = $_.Split('/'); @{ from = (Get-Number $p[0]); size = [Math]::Pow(2, 32 - [int]$p[1]) } })
function Test-Private([string]$ip) { $ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|127\.|::1$|fe80:|f[cd][0-9a-f]{2}:)' }
function Get-Place([string]$ip) {
    if (Test-Private $ip) { return 'home' }
    if ($ip -match '^\d+\.\d+\.\d+\.\d+$') { $n = Get-Number $ip; foreach ($r in $relayNets) { if ($n -ge $r.from -and $n -lt $r.from + $r.size) { return 'relay' } } }
    'internet'
}
function Update-Sessions($j, $at, $dt) {
    $here2 = @{}
    foreach ($c in @($j.c)) {
        if (-not $c) { continue }
        $k = $c.s + '|' + $c.ip; $here2[$k] = 1
        if (-not $conn.ContainsKey($k)) { $conn[$k] = @{ s = $c.s; ip = $c.ip; rx = [double]$c.rx; tx = [double]$c.tx; rrx = 0.0; rtx = 0.0; avg = 0.0; first = [DateTime]$c.first; live = $false; place = (Get-Place $c.ip) }; continue }
        $e = $conn[$k]; if ($dt -le 0) { continue }
        $a = [Math]::Max(0, $c.rx - $e.rx); $b = [Math]::Max(0, $c.tx - $e.tx)
        $e.rrx = $a / $dt; $e.rtx = $b / $dt; $e.avg = 0.7 * $e.avg + 0.3 * ($a + $b) / $dt; $e.rx = [double]$c.rx; $e.tx = [double]$c.tx
        # someone playing sends a steady stream; server lists and scanners only send a blip
        if (-not $e.live -and $e.avg -gt 600) { $e.live = $true }
        elseif ($e.live -and $e.avg -lt 60) { $e.live = $false }
    }
    foreach ($k in @($conn.Keys)) { if (-not $here2.ContainsKey($k)) { $conn.Remove($k) } }
    foreach ($id in @($online.Keys)) {
        $lv = @($conn.Values | Where-Object { $_.live -and $_.s -eq $id })
        $used = @($online[$id].Values | ForEach-Object { $_.ip })
        foreach ($pl in @($online[$id].Values)) {
            if ($pl.ip) { if (-not ($conn.ContainsKey("$id|$($pl.ip)"))) { $pl.ip = '' }; continue }
            $free = @($lv | Where-Object { $used -notcontains $_.ip })
            $near = @($free | Where-Object { [Math]::Abs(($_.first - $pl.since).TotalSeconds) -lt 90 })
            # only pair a name with an address when there is exactly one possible answer
            if ($near.Count -eq 1 -and @($online[$id].Values | Where-Object { -not $_.ip -and [Math]::Abs(($_.since - $pl.since).TotalSeconds) -lt 90 }).Count -eq 1) { $pl.ip = $near[0].ip; $used += $pl.ip }
            elseif ($free.Count -eq 1 -and $online[$id].Count -eq 1) { $pl.ip = $free[0].ip; $used += $pl.ip }
        }
    }
}
function Join-Player($id, $key, $name, $live) {
    if (-not $online.ContainsKey($id)) { $online[$id] = @{} }
    if (-not $name) { $name = 'Someone' }
    $isNew = -not $online[$id].ContainsKey($key)
    $online[$id][$key] = @{ name = $name; since = (Get-Date); ip = ''; known = $live }
    if ($live -and $isNew) { Send-Event 'players' $id "**$(Protect-Text $name)** joined" 'good' }
}
function Drop-Player($id, $key, $live) {
    if (-not $online.ContainsKey($id) -or -not $online[$id].ContainsKey($key)) { return }
    $p = $online[$id][$key]; $online[$id].Remove($key)
    if (-not $live) { return }
    $mins = ''; if ($p.known) { $mins = ' after ' + (Get-Span ((Get-Date) - $p.since)) }
    [void]$left.Insert(0, @{ s = $id; name = $p.name; at = (Get-Date).ToString('s'); mins = [Math]::Round(((Get-Date) - $p.since).TotalMinutes); known = $p.known }); while ($left.Count -gt 12) { $left.RemoveAt(12) }
    Send-Event 'players' $id "**$(Protect-Text $p.name)** left$mins" 'quiet'
}
function Get-Span($t) { if ($t.TotalHours -ge 1) { '{0}h {1}m' -f [int][Math]::Floor($t.TotalHours), $t.Minutes } else { '{0}m' -f [Math]::Max(1, [int]$t.TotalMinutes) } }
function Read-Log($s, $line, $live) {
    if ($line.Length -gt 1000) { return }
    if ($line.StartsWith('User ''{')) {              # V Rising
        if ($line -match "^User '\{(.+?)\}' '(\d+)', approvedUserIndex: -?\d+, Character: '(.*?)' connected as ID") { Join-Player $s.id $Matches[1] $Matches[3] $live }
        elseif ($line -match "^User '\{(.+?)\}' disconnected") { Drop-Player $s.id $Matches[1] $live }
    }
    elseif ($line -match "\[server\] Player '(.+?)' logged in") { Join-Player $s.id $Matches[1] $Matches[1] $live }        # Enshrouded
    elseif ($line -match "\[server\] Remove Player '(.+?)'") { Drop-Player $s.id $Matches[1] $live }
    elseif ($line -match 'LogNet: Join succeeded: (.+?)\s*$') { $n = $Matches[1]; Join-Player $s.id $n ($n -replace '#\d+$', '') $live }     # Conan and other Unreal games
    elseif ($line -match 'LogNet: Player disconnected: (.+?)\s*$') { Drop-Player $s.id $Matches[1] $live }
}
function Update-Logs {
    foreach ($s in $cfg.servers) {
        if (-not $s.log -or -not (Test-Path -LiteralPath $s.log)) { continue }
        if (-not $state[$s.id].running) { if ($online.ContainsKey($s.id)) { foreach ($k in @($online[$s.id].Keys)) { Drop-Player $s.id $k $true } }; $logPos.Remove($s.id); continue }
        $first = -not $logPos.ContainsKey($s.id)
        try {
            $fs = New-Object IO.FileStream($s.log, 'Open', 'Read', 'ReadWrite, Delete')
            try {
                $from = 0L; if (-not $first) { $from = $logPos[$s.id] }
                if ($fs.Length -lt $from) { $from = 0L; $online.Remove($s.id) }      # the game started a new log
                $size = [int][Math]::Min(32MB, $fs.Length - $from); if ($size -le 0) { $logPos[$s.id] = $from; continue }
                [void]$fs.Seek($from, 'Begin'); $buf = New-Object byte[] $size; $got = $fs.Read($buf, 0, $size)
                $end = [Array]::LastIndexOf($buf, [byte]10, [Math]::Max(0, $got - 1)); if ($end -lt 0) { $logPos[$s.id] = $from; continue }
                $logPos[$s.id] = $from + $end + 1
                foreach ($line in [Text.Encoding]::UTF8.GetString($buf, 0, $end).Split("`n")) {
                    if ($line.Contains('User ''{') -or $line.Contains('[server] ') -or $line.Contains('LogNet: ')) { Read-Log $s $line.TrimEnd("`r") (-not $first) }
                }
            } finally { $fs.Close() }
        } catch { }
    }
}
function Get-PlayerCount($id) {
    if ($players[$id]) { return $players[$id] }
    $n = 0; if ($online.ContainsKey($id)) { $n = $online[$id].Count }
    $l = @($conn.Values | Where-Object { $_.live -and $_.s -eq $id }).Count
    if ($n -gt 0 -or $l -gt 0) { return @{ now = [Math]::Max($n, $l); max = 0 } }
    if ($traffic.ok) { return @{ now = 0; max = 0 } }
    $null
}
function Get-Sessions([bool]$withIp) {
    foreach ($s in $cfg.servers) {
        $used = @{}
        if ($online.ContainsKey($s.id)) {
            foreach ($p in @($online[$s.id].Values)) {
                $o = @{ s = $s.id; name = $p.name; since = ''; rrx = $null; rtx = $null; rx = $null; tx = $null; place = '' }
                if ($p.known) { $o.since = $p.since.ToString('s') }
                if ($p.ip -and $conn.ContainsKey("$($s.id)|$($p.ip)")) { $c = $conn["$($s.id)|$($p.ip)"]; $used[$c.ip] = 1; $o.rrx = $c.rrx; $o.rtx = $c.rtx; $o.rx = $c.rx; $o.tx = $c.tx; $o.place = $c.place; if (-not $o.since) { $o.since = $c.first.ToString('s') }; if ($withIp) { $o.ip = $c.ip } }
                $o
            }
        }
        foreach ($c in @($conn.Values | Where-Object { $_.live -and $_.s -eq $s.id })) {
            if ($used.ContainsKey($c.ip)) { continue }
            $o = @{ s = $s.id; name = ''; since = $c.first.ToString('s'); rrx = $c.rrx; rtx = $c.rtx; rx = $c.rx; tx = $c.tx; place = $c.place }; if ($withIp) { $o.ip = $c.ip }
            $o
        }
    }
}

# ---------- Discord ----------
$dcFile = Join-Path $here 'discord.json'
function Read-Discord {
    $d = $null; if (Test-Path $dcFile) { try { $d = [IO.File]::ReadAllText($dcFile) | ConvertFrom-Json } catch { } }
    if (-not $d) { $d = '{"on":false,"main":"","board":false,"events":{"status":true,"players":true,"updates":true,"backups":true,"health":true},"servers":{}}' | ConvertFrom-Json }
    $d
}
$discord = Read-Discord
$hookRule = '^https://(discord|discordapp)\.com/api/webhooks/\d+/[A-Za-z0-9_\-]+$'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http
$http = New-Object Net.Http.HttpClient; $http.Timeout = [TimeSpan]::FromSeconds(20)
$queue = New-Object Collections.ArrayList; $sending = $null; $holdUntil = [DateTime]::MinValue; $dcNote = ''
$board = @{ id = ''; url = ''; text = ''; next = [DateTime]::MinValue }
$boardFile = Join-Path $here 'discord-board.txt'; if (Test-Path $boardFile) { $q = @(Get-Content $boardFile); if ($q.Count -ge 2) { $board.url = $q[0]; $board.id = $q[1] } }
$colors = @{ good = 3134282; bad = 14433341; warn = 16495381; quiet = 8359053; info = 3378413 }
function Protect-Text([string]$t) { ($t -replace '([\\*_~`|>\[\]()#@<])', '\$1') -replace '[\r\n]', ' ' }
function Add-Message([string]$url, [string]$method, $body, [string]$kind) {
    if ($queue.Count -gt 60) { return }
    $body.allowed_mentions = @{ parse = @() }        # a player name can never ping the channel
    [void]$queue.Add(@{ url = $url; method = $method; body = (ConvertTo-Json $body -Depth 6 -Compress); kind = $kind; tries = 0 })
}
function Get-Hook([string]$id) {
    if (-not $discord.on) { return '' }
    if ($id) { $p = $discord.servers.PSObject.Properties[$id]; if ($p) { if ($p.Value.mode -eq 'off') { return '' }; if ($p.Value.mode -eq 'own') { return [string]$p.Value.url } } }
    [string]$discord.main
}
function Send-Event([string]$kind, [string]$id, [string]$text, [string]$look) {
    if (-not $discord.events.$kind) { return }
    $url = Get-Hook $id; if ($url -notmatch $hookRule) { return }
    $title = [Environment]::MachineName; if ($id) { $title = ($cfg.servers | Where-Object { $_.id -eq $id }).name }
    Add-Message $url 'POST' @{ username = 'Blunder Game Control'; embeds = @(@{ title = $title; description = $text; color = $colors[$look] }) } 'event'
}
function Update-Board {
    if (-not $discord.on -or -not $discord.board -or $discord.main -notmatch $hookRule -or (Get-Date) -lt $board.next) { return }
    $board.next = (Get-Date).AddSeconds(60)
    $lines = @(foreach ($s in $cfg.servers) {
        $e = $state[$s.id]; if (-not $e.running -and -not $s.start) { continue }
        if ($e.running) { $c = Get-PlayerCount $s.id; $t = ':green_circle: **' + $s.name + '**'; if ($c) { $t += '  ' + $c.now; if ($c.max) { $t += '/' + $c.max }; $t += ' on' }
            if ($online.ContainsKey($s.id) -and $online[$s.id].Count) { $t += ': ' + ((@($online[$s.id].Values) | ForEach-Object { Protect-Text $_.name }) -join ', ') }; $t }
        elseif (Test-Path (Get-Flag $s $gamesDir)) { ':white_circle: **' + $s.name + '**  paused' } else { ':red_circle: **' + $s.name + '**  down' }
    }) -join "`n"
    if ($lines -eq $board.text -and $board.url -eq $discord.main -and $board.id) { return }
    $b = @{ username = 'Blunder Game Control'; embeds = @(@{ title = 'Server status'; description = $lines; color = $colors.info; footer = @{ text = 'Changed' }; timestamp = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }) }
    $board.text = $lines
    if ($board.id -and $board.url -eq $discord.main) { Add-Message ($board.url + '/messages/' + $board.id) 'PATCH' $b 'board' }
    else { $board.url = $discord.main; $board.id = ''; Add-Message ($discord.main + '?wait=true') 'POST' $b 'newboard' }
}
function Update-Queue {
    if ($sending) {
        if (-not $sending.task.IsCompleted) { return }
        $m = $sending.msg; $script:sending = $null
        if ($sending -eq $null -and ($m.task.IsFaulted -or $m.task.IsCanceled)) { $m.tries++; $script:dcNote = 'Could not reach Discord.'; if ($m.tries -lt 4) { [void]$queue.Insert(0, $m); $script:holdUntil = (Get-Date).AddSeconds(15 * $m.tries) }; return }
        $r = $m.task.Result; $code = [int]$r.StatusCode; $txt = $r.Content.ReadAsStringAsync().Result; $r.Dispose()
        if ($code -eq 429) { $w = 5.0; try { $w = [double]($txt | ConvertFrom-Json).retry_after } catch { }; $script:holdUntil = (Get-Date).AddSeconds($w + 0.5); [void]$queue.Insert(0, $m) }
        elseif ($code -ge 200 -and $code -lt 300) {
            $script:dcNote = ''
            if ($m.kind -eq 'newboard') { try { $board.id = [string]($txt | ConvertFrom-Json).id; Set-Content $boardFile @($board.url, $board.id) } catch { } }
        }
        elseif ($m.kind -eq 'board' -and $code -eq 404) { $board.id = ''; $board.text = '' }     # someone deleted it; post a new one
        else { $script:dcNote = "Discord said no (error $code). Check the webhook address." }
        return
    }
    if ($queue.Count -and (Get-Date) -ge $holdUntil) {
        $m = $queue[0]; $queue.RemoveAt(0)
        $q = New-Object Net.Http.HttpRequestMessage((New-Object Net.Http.HttpMethod($m.method)), $m.url)
        $q.Content = New-Object Net.Http.StringContent($m.body, [Text.Encoding]::UTF8, 'application/json')
        $m.task = $http.SendAsync($q); $script:sending = @{ msg = $m; task = $m.task }
    }
}
# ---------- public address, invites, PC restart ----------
$public = @{ ip = ''; task = $null; next = [DateTime]::MinValue }
function Update-Public {
    if ($public.task) {
        if (-not $public.task.IsCompleted) { return }
        if (-not $public.task.IsFaulted -and -not $public.task.IsCanceled) { $t = ([string]$public.task.Result).Trim(); if ($t -match '^\d{1,3}(\.\d{1,3}){3}$') { $public.ip = $t } }
        $public.task = $null
    }
    elseif ((Get-Date) -ge $public.next) { $public.next = (Get-Date).AddMinutes(30); if (-not $public.ip) { $public.next = (Get-Date).AddMinutes(2) }; $public.task = $http.GetStringAsync('https://api.ipify.org') }
}
$newer = @{ task = $null; next = (Get-Date).AddMinutes(2); version = '' }
function Update-Newer {
    if ($about.repo -notmatch '^[\w\-]+/[\w\-.]+$') { return }
    if ($newer.task) {
        if (-not $newer.task.IsCompleted) { return }
        if (-not $newer.task.IsFaulted -and -not $newer.task.IsCanceled) { try { $v = [string]($newer.task.Result | ConvertFrom-Json).version; if ($v -match '^\d+\.\d+\.\d+$' -and [version]$v -gt [version]$about.version) { $newer.version = $v } else { $newer.version = '' } } catch { } }
        $newer.task = $null
    }
    elseif ((Get-Date) -ge $newer.next) { $newer.next = (Get-Date).AddHours(24); $newer.task = $http.GetStringAsync("https://raw.githubusercontent.com/$($about.repo)/main/Panel/about.json") }
}
$reboot = @{ at = $null; by = '' }
function Request-Reboot($who) { if ($move.on) { return }; $reboot.at = (Get-Date).AddSeconds(15); $reboot.by = $who }
function Update-Self {
    $now = Get-Stamp
    if ($now -eq $stamp0) { $script:newStamp = ''; return }
    if ($now -ne $newStamp) { $script:newStamp = $now; return }        # wait until the files stop changing
    if (@($jobs.Values | Where-Object { -not $_.proc.HasExited }).Count -or @($backupJobs.Values | Where-Object { -not $_.HasExited }).Count -or $queue.Count -or $sending -or $reboot.at) { return }
    $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($own[0], [ref]$null, [ref]$e)
    if (@($e).Count) { return }                                          # never swap to a broken file
    if ($phoneListener) { try { $phoneListener.Close() } catch { } }
    $listener.Close()
    [void](Start-Hidden $own[0] '')
    exit 0
}
function Update-Reboot {
    if (-not $reboot.at -or (Get-Date) -lt $reboot.at) { return }
    $reboot.at = $null
    $by = 'BGC'; if ($reboot.by) { $by = $reboot.by }
    Add-Content (Join-Path $here 'actions.log') ("{0}  {1}: restarting the PC, asked for from {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), [Environment]::MachineName, $by)
    Send-Event 'status' '' 'Restarting the PC. Servers should be back in a few minutes.' 'warn'
    [void](Start-Hidden (Join-Path $here 'Panel-Reboot.ps1') '')
}
# ---------- moving servers to another folder ----------
$move = @{ on = $false; state = $null; read = [DateTime]::MinValue; cfgAt = [DateTime]::MinValue; proc = $null }; $moveFile = Join-Path $here 'move-state.json'; $pickJob = $null
function Get-Drives { foreach ($d in [IO.DriveInfo]::GetDrives()) { if ($d.DriveType -eq 'Fixed' -and $d.IsReady) { @{ name = $d.Name.Substring(0, 2); free = [double]$d.AvailableFreeSpace; total = [double]$d.TotalSize } } } }
function Update-Move {
    # Panel-Move.ps1 does the work and is the only one that writes settings while it runs
    $f = Get-Item $moveFile -ErrorAction SilentlyContinue
    if (-not $f) { if (-not ($move.proc -and -not $move.proc.HasExited)) { $move.on = $false }; $move.state = $null; return }
    if ($f.LastWriteTimeUtc -ne $move.read) { try { $move.state = [IO.File]::ReadAllText($moveFile) | ConvertFrom-Json; $move.read = $f.LastWriteTimeUtc } catch { return } }
    $was = $move.on; $on = $false
    if ($move.state.state -eq 'working') {
        $p = Get-Process -Id ([int]$move.state.pid) -ErrorAction SilentlyContinue; $on = [bool]($p -and $p.ProcessName -match 'powershell|pwsh')
        if (-not $on) { $move.state = [pscustomobject]@{ state = 'failed'; name = ''; step = ''; pct = 0; msg = 'The move stopped partway, maybe because the PC restarted. Anything not finished is still in its old folder. You can start the move again.'; at = $move.state.at } }
    }
    $move.on = $on; $t = (Get-Item $cfgFile).LastWriteTimeUtc
    if (($on -or $was) -and $t -ne $move.cfgAt) { $move.cfgAt = $t; $script:cfg = Read-Config; Start-Scan; Update-Backups; foreach ($s in $cfg.servers) { Update-Build $s } }
    if ($was -and -not $on) { Update-Sample; Update-Capacity }
}
function Start-Move($m) {
    # returns '' once the move is under way, or the reason it cannot start
    if ($move.on) { return 'A move is already running.' }
    if (Test-Work) { return 'Something is still running. Try again in a minute.' }
    $to = ([string]$m.to).Trim().TrimEnd('\'); $why = Test-Dir $to; if ($why) { return $why }
    $all = [bool]$m.all; $list = @($cfg.servers | Where-Object { $all -or @($m.ids) -contains $_.id })
    if ($all -and $to -eq $gamesDir) { return 'Your servers are already in that folder.' }
    if (-not $all -and -not $list.Count) { return 'Pick a server to move.' }
    $tl = ($to + '\').ToLower()
    foreach ($s in $list) {
        $from = ([string]$s.folder).TrimEnd('\'); $why = Test-Movable $cfg $s $from $root; if ($why) { return "$($s.name): $why" }
        if ($tl.StartsWith($from.ToLower() + '\')) { return "That is inside $($s.name)'s own folder. Pick another one." }
        if (-not $all -and (Join-Path $to (Split-Path -Leaf $from)) -eq $from) { return "$($s.name) is already in that folder." }
    }
    Save-Text (Join-Path $here 'move-job.json') (ConvertTo-Json @{ ids = @($list | ForEach-Object { $_.id }); to = $to; all = $all } -Depth 4)
    Remove-Item $moveFile -Force -ErrorAction SilentlyContinue; $move.state = $null; $move.cfgAt = (Get-Item $cfgFile).LastWriteTimeUtc
    $move.proc = Start-Hidden (Join-Path $here 'Panel-Move.ps1') ''; $move.on = $true
    Save-Text $moveFile (ConvertTo-Json @{ pid = $move.proc.Id; state = 'working'; name = ''; step = 'Getting ready'; pct = 0; msg = ''; at = (Get-Date -Format 's') } -Compress)
    ''
}
# ---------- daily schedule ----------
$schFile = Join-Path $here 'schedule-state.json'; $schDone = @{}
if (Test-Path $schFile) { try { $j = [IO.File]::ReadAllText($schFile) | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $schDone[$p.Name] = [string]$p.Value } } catch { } }
function Get-Clock { Get-Date }
function Set-Done($key, $day) { $schDone[$key] = $day; [IO.File]::WriteAllText($schFile, (ConvertTo-Json $schDone), $enc) }
function Get-Times($c) { $t = @{ backup = [string]$c.schedule.backupAt; pc = [string]$c.schedule.pcAt }; foreach ($s in $c.servers) { $t['g:' + $s.id] = [string]$s.dailyAt }; $t }
function Reset-Schedule($old, $new) {
    # a new time that has already gone by today starts tomorrow
    $now = Get-Clock; $day = $now.ToString('yyyy-MM-dd', $inv)
    foreach ($k in $new.Keys) { if ($new[$k] -and $new[$k] -ne $old[$k]) { if ($new[$k] -le $now.ToString('HH:mm', $inv)) { Set-Done $k $day } else { Set-Done $k '' } } }
}
function Test-Due($key, $at) {
    # due from its time until 3 hours later, once a day
    if (-not $at) { return $false }
    $now = Get-Clock; if ($schDone[$key] -eq $now.ToString('yyyy-MM-dd', $inv)) { return $false }
    $t = $now.Date + [TimeSpan]::Parse($at); $now -ge $t -and $now -lt $t.AddHours(3)
}
function Test-Soon($key, $at) {
    if (-not $at -or $cfg.schedule.waitEmpty) { return $false }
    $now = Get-Clock; $t = $now.Date + [TimeSpan]::Parse($at); $k = 'warn ' + $key; $day = $now.ToString('yyyy-MM-dd', $inv)
    if ($schDone[$k] -eq $day -or $now -lt $t.AddMinutes(-10) -or $now -ge $t) { return $false }
    Set-Done $k $day; $true
}
function Test-Players($id) { if (-not $cfg.schedule.waitEmpty) { return $false }; $p = Get-PlayerCount $id; [bool]($p -and $p.now -gt 0) }
function Test-Work { $move.on -or (@($jobs.Values | Where-Object { -not $_.proc.HasExited }).Count + @($backupJobs.Values | Where-Object { -not $_.HasExited }).Count) -gt 0 }
function Update-Schedule {
    $now = Get-Clock; $day = $now.ToString('yyyy-MM-dd', $inv)
    if ((Test-Due 'backup' $cfg.schedule.backupAt) -and -not (Test-Work)) {
        Set-Done 'backup' $day; $backupJobs['all'] = Start-Hidden (Join-Path $here 'Panel-Backup.ps1') '-Id all'
    }
    foreach ($s in $cfg.servers) {
        $k = 'g:' + $s.id; $e = $state[$s.id]
        if ($e.running -and (Test-Soon $k $s.dailyAt)) { Send-Event 'status' $s.id "$($s.name) restarts in about 10 minutes" 'warn' }
        if (-not (Test-Due $k $s.dailyAt)) { continue }
        # nothing to do if it is off, or it only just started
        if (-not $e.running -or -not $s.start -or ($e.since -and ($now - [DateTime]$e.since).TotalMinutes -lt 30)) { Set-Done $k $day; continue }
        if ((Test-Work) -or (Test-Players $s.id)) { continue }
        Set-Done $k $day
        $jobs[$s.id] = @{ action = 'restart'; proc = (Start-Hidden (Join-Path $here 'Panel-Action.ps1') "-Id $($s.id) -Action restart") }
        Add-Content (Join-Path $here 'actions.log') ("{0}  {1}: restart asked for from the daily schedule" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $s.name)
    }
    $at = $cfg.schedule.pcAt
    if (Test-Soon 'pc' $at) { Send-Event 'status' '' 'The PC restarts in about 10 minutes' 'warn' }
    if ((Test-Due 'pc' $at) -and -not $reboot.at) {
        if (($now - [DateTime]$sys.boot).TotalMinutes -lt 30) { Set-Done 'pc' $day; return }      # it only just started, so never loop
        if ((Test-Work) -or @($cfg.servers | Where-Object { Test-Players $_.id }).Count) { return }
        Set-Done 'pc' $day; Request-Reboot 'the daily schedule'
    }
}
$winJob = $null; $winRead = [DateTime]::MinValue
function Start-WinTasks([string]$more) { if ($winJob -and -not $winJob.HasExited) { return $false }; $script:winJob = Start-Hidden (Join-Path $here 'Panel-Tasks.ps1') $more; $true }
function Get-WindowsTasks {
    # what Windows Task Scheduler already does on this PC. Panel-Tasks.ps1 does the reading and changing
    $r = @{ tasks = @(); at = ''; msg = ''; done = ''; busy = [bool]($winJob -and -not $winJob.HasExited) }
    try { $j = [IO.File]::ReadAllText((Join-Path $here 'win-tasks.json')) | ConvertFrom-Json; $r.at = [string]$j.at; $r.tasks = @($j.tasks | Where-Object { $_ }) } catch { }
    try { $j = [IO.File]::ReadAllText((Join-Path $here 'win-result.json')) | ConvertFrom-Json; $r.msg = [string]$j.msg; $r.done = [string]$j.at } catch { }
    $r
}
# ---------- versions and updates ----------
$updates = @{}; $updJob = $null; $updNext = (Get-Date).AddMinutes(1); $updRead = [DateTime]::MinValue; $updFile = Join-Path $here 'updates.json'; $updAt = ''
function Update-Build($s) {
    if (-not $updates.ContainsKey($s.id)) { $updates[$s.id] = @{ app = ''; build = ''; version = ''; latest = ''; ready = $false; told = ''; tried = '' } }
    $u = $updates[$s.id]; if (-not $s.folder) { return }
    $f = Get-ServerManifest $s.folder
    if (-not $f) { return }
    try { $x = [regex]::Match([IO.File]::ReadAllText($f.FullName), '"buildid"\s+"(\d+)"') } catch { return }
    if (-not $x.Success) { return }
    $b = $x.Groups[1].Value; $u.app = $f.BaseName.Substring(12)
    if ($u.build -ne $b -or -not $u.version) {
        $v = ''
        try {
            if ($s.id -eq 'vrising') { $v = [regex]::Match([IO.File]::ReadAllText((Join-Path $s.folder 'VERSION')), 'v(\d+(\.\d+)+)').Groups[1].Value }
            elseif ($s.id -eq 'windrose') { $v = [regex]::Match([IO.File]::ReadAllText((Join-Path $s.folder 'R5\ServerDescription.json')), '"DeploymentId":\s*"(\d+(\.\d+)+)').Groups[1].Value }
        } catch { }
        $u.version = $v
    }
    if ($u.build -and $u.build -ne $b) { $t = "Updated to build $b"; if ($u.version) { $t = "Updated to $($u.version) (build $b)" }; Send-Event 'updates' $s.id $t 'good' }
    $u.build = $b; $u.ready = [bool]($u.latest -and [long]$u.latest -gt [long]$b)
}
function Update-Latest {
    if ((Test-Path $updFile) -and (Get-Item $updFile).LastWriteTime -ne $updRead) {
        $script:updRead = (Get-Item $updFile).LastWriteTime
        try { $j = [IO.File]::ReadAllText($updFile) | ConvertFrom-Json } catch { return }
        $script:updAt = $j.at
        foreach ($s in $cfg.servers) {
            $u = $updates[$s.id]; if (-not $u -or -not $u.app) { continue }
            $p = $j.apps.PSObject.Properties[$u.app]; if (-not $p) { continue }
            $u.latest = [string]$p.Value; $u.ready = [bool]($u.build -and [long]$u.latest -gt [long]$u.build)
            if ($u.ready -and $u.told -ne $u.latest) { $u.told = $u.latest; Send-Event 'updates' $s.id "Update available (build $($u.latest))" 'info' }
        }
    }
    if ((Get-Date) -ge $updNext) { Start-UpdateCheck }
}
function Start-UpdateCheck { if ($updJob -and -not $updJob.HasExited) { return }; $script:updNext = (Get-Date).AddMinutes(60); $script:updJob = Start-Hidden (Join-Path $here 'Panel-Updates.ps1') '' }
$watch = @{}; $logSeen = -1L; $health = @{ disk = $false; mem = 0; memSent = $false }
function Update-Watch {
    $n = Get-Date
    foreach ($s in $cfg.servers) {
        $e = $state[$s.id]
        if (-not $watch.ContainsKey($s.id)) { $watch[$s.id] = @{ up = $e.running; since = $e.since; downAt = $null; told = $false }; continue }
        $w = $watch[$s.id]; $busy = $move.on -or ($jobs.ContainsKey($s.id) -and -not $jobs[$s.id].proc.HasExited); $paused = Test-Path (Get-Flag $s $gamesDir)
        if ($e.running) {
            if (-not $w.up) { if ($w.told) { Send-Event 'status' $s.id 'Back up' 'good' } else { Send-Event 'status' $s.id 'Running' 'good' } }
            elseif ($w.since -and $e.since -and $w.since -ne $e.since) { Send-Event 'status' $s.id 'Restarted' 'info' }
            $w.up = $true; $w.told = $false; $w.downAt = $null; $w.since = $e.since
        } else {
            if ($w.up) { $w.up = $false; $w.downAt = $n; if ($paused) { Send-Event 'status' $s.id 'Stopped from BGC' 'quiet'; $w.told = $true } }
            elseif ($w.downAt -and -not $w.told -and -not $busy -and -not $paused -and ($n - $w.downAt).TotalSeconds -gt 150) { Send-Event 'status' $s.id 'Down, and it has not come back on its own' 'bad'; $w.told = $true }
        }
        Update-Build $s
        $u = $updates[$s.id]
        # update by itself, but only after five quiet minutes with nobody on
        if ($s.autoUpdate -and $s.start -and $u -and $u.ready -and $e.running -and -not $busy) {
            $c = Get-PlayerCount $s.id
            if ($c -and $c.now -eq 0 -and $w.up) { if (-not $w.quiet) { $w.quiet = $n }; if (($n - $w.quiet).TotalMinutes -ge 5 -and $u.tried -ne $u.latest) { $u.tried = $u.latest; $w.quiet = $null; $jobs[$s.id] = @{ action = 'update'; proc = (Start-Hidden (Join-Path $here 'Panel-Action.ps1') "-Id $($s.id) -Action update") } } } else { $w.quiet = $null }
        }
    }
    # backups report through actions.log, whoever started them
    $al = Join-Path $here 'actions.log'
    if (Test-Path $al) {
        $len = (Get-Item $al).Length
        if ($logSeen -lt 0 -or $len -lt $logSeen) { $script:logSeen = $len }
        elseif ($len -gt $logSeen) {
            $fs = New-Object IO.FileStream($al, 'Open', 'Read', 'ReadWrite'); try { [void]$fs.Seek($logSeen, 'Begin'); $buf = New-Object byte[] ($len - $logSeen); [void]$fs.Read($buf, 0, $buf.Length) } finally { $fs.Close() }
            $script:logSeen = $len
            foreach ($line in [Text.Encoding]::UTF8.GetString($buf).Split("`n")) {
                if ($line -match '^\S+ \S+  (.+?): (backed up.*|backup FAILED.*)$') { $nm = $Matches[1]; $tx = $Matches[2].Trim(); $sv = $cfg.servers | Where-Object { $_.name -eq $nm } | Select-Object -First 1
                    if ($sv) { $look = 'good'; if ($tx -match 'FAILED') { $look = 'bad' } elseif ($tx -match 'skipped') { $look = 'warn' }; Send-Event 'backups' $sv.id (Protect-Text ($tx.Substring(0, 1).ToUpper() + $tx.Substring(1))) $look } }
            }
        }
    } else { $script:logSeen = 0L }
    if ($sys.diskTotal -gt 0) { $low = $sys.diskFree -lt [Math]::Max(15GB, 0.05 * $sys.diskTotal); if ($low -and -not $health.disk) { Send-Event 'health' '' ('Disk space is low: {0:0} GB left' -f ($sys.diskFree / 1GB)) 'warn' }; $health.disk = $low }
    if ($sys.memTotal -gt 0) { if ($sys.memUsed / $sys.memTotal -gt 0.93) { $health.mem++ } else { $health.mem = 0; $health.memSent = $false }; if ($health.mem -ge 20 -and -not $health.memSent) { $health.memSent = $true; Send-Event 'health' '' 'Memory has been nearly full for 5 minutes' 'warn' } }
}

# ---------- phone ----------
$phonePort = 8788; $phoneListener = $null; $phoneWait = $null; $nextPhone = [DateTime]::MinValue
$phFile = Join-Path $here 'phones.json'
$phones = '{"control":true,"list":[]}' | ConvertFrom-Json; if (Test-Path $phFile) { try { $phones = [IO.File]::ReadAllText($phFile) | ConvertFrom-Json } catch { } }
$pair = @{ code = ''; until = [DateTime]::MinValue; tries = 0 }
$phoneHtml = ''; if (Test-Path (Join-Path $here 'phone.html')) { $phoneHtml = [IO.File]::ReadAllText((Join-Path $here 'phone.html')) }
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
function New-Random([int]$n) { $b = New-Object byte[] $n; $rng.GetBytes($b); , $b }
function Get-Hash([string]$t) { $h = [Security.Cryptography.SHA256]::Create(); [BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($t))).Replace('-', '') }
function Save-Phones { Save-Text $phFile (ConvertTo-Json $phones -Depth 4) }
function Start-Phone {
    if ($phoneListener -or (Get-Date) -lt $nextPhone) { return }
    $script:nextPhone = (Get-Date).AddSeconds(10)
    if (-not (Test-Path (Join-Path $here 'phone-access.txt'))) { return }       # written by Enable-PhoneAccess.bat
    $l = New-Object Net.HttpListener; $l.Prefixes.Add("http://+:$phonePort/")
    try { $l.Start(); $script:phoneListener = $l; $script:phoneWait = $l.GetContextAsync() } catch { }
}
function Get-Addresses {
    foreach ($n in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($n.OperationalStatus -ne 'Up') { continue }
        foreach ($u in $n.GetIPProperties().UnicastAddresses) {
            $a = $u.Address.ToString()
            if ($a -match '^100\.' -and (Test-Private $a)) { @{ ip = $a; kind = 'away' } }
            elseif ($a -match '^\d+\.' -and $a -notmatch '^(127|169)\.' -and (Test-Private $a) -and @($n.GetIPProperties().GatewayAddresses).Count) { @{ ip = $a; kind = 'home' } }
        }
    }
}
$anyFile = Join-Path $here 'anywhere.json'; $anywhere = @{ host = ''; read = [DateTime]::MinValue }
function Update-Anywhere {
    # written by Enable-Anywhere.bat from Tailscale's own status
    if (-not (Test-Path $anyFile)) { $anywhere.host = ''; return }
    $t = (Get-Item $anyFile).LastWriteTimeUtc; if ($t -eq $anywhere.read) { return }
    $anywhere.read = $t; $anywhere.host = ''
    try { $j = [IO.File]::ReadAllText($anyFile) | ConvertFrom-Json
        foreach ($p in $j.AllowFunnel.PSObject.Properties) { if ($p.Value -and $p.Name -match '^([a-z0-9\-.]+\.ts\.net):443$') { $anywhere.host = $Matches[1] } } } catch { }
}
$unknown = @{ n = 0; from = (Get-Date) }
function Get-PhoneInfo { Update-Anywhere; @{ anywhere = $anywhere.host; ready = [bool]$phoneListener; port = $phonePort; control = [bool]$phones.control; addresses = @(Get-Addresses); phones = @(@($phones.list) | Where-Object { $_ } | ForEach-Object { @{ id = $_.id; name = $_.name; added = $_.added; last = $_.last } }) } }
function Invoke-Phone($ctx) {
    # This is the only part other devices can reach. It never serves settings, passwords or player addresses.
    $path = $ctx.Request.Url.AbsolutePath; $js = 'application/json; charset=utf-8'; $get = $ctx.Request.HttpMethod -eq 'GET'
    $ctx.Response.Headers.Add('X-Content-Type-Options', 'nosniff'); $ctx.Response.Headers.Add('Referrer-Policy', 'no-referrer')
    $ctx.Response.Headers.Add('Content-Security-Policy', "default-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
    $outside = [bool]($ctx.Request.Headers['Tailscale-Funnel-Request'] -or $ctx.Request.Headers['X-Forwarded-For'])
    if ($outside) { Update-Anywhere; if (-not $anywhere.host) { return (Fail $ctx 404 'Not found') } }
    if (-not (Test-Private $ctx.Request.RemoteEndPoint.Address.ToString().Replace('::ffff:', ''))) { return (Fail $ctx 404 'Not found') }
    if ($get) {
        if ($path -eq '/') { return (Send $ctx 200 'text/html; charset=utf-8' $phoneHtml) }
        if ($path -eq '/manifest.json') { return (Send $ctx 200 'application/manifest+json' '{"name":"Blunder Game Control","short_name":"BGC","start_url":"/","display":"standalone","background_color":"#04101f","theme_color":"#0c2f4d","icons":[{"src":"/icon.png","sizes":"256x256","type":"image/png"}]}') }
        if ($path -eq '/icon.png') { return (Send-File $ctx (Join-Path $here 'icon.png') 'image/png') }
        if ($path -match '^/art/([a-z0-9]+)$') { return (Send-File $ctx (Join-Path $here ('art\' + $Matches[1] + '.jpg')) 'image/jpeg') }
    }
    if ($path -eq '/p/pair' -and -not $get) {
        if (-not $pair.code -or (Get-Date) -ge $pair.until) { return (Fail $ctx 403 'That code is wrong or has run out. Get a new one on the PC.') }
        $b = (Read-Small $ctx) | ConvertFrom-Json
        $ok = $pair.code -and (Get-Date) -lt $pair.until -and ([string]$b.code).ToUpper().Replace('-', '') -ceq $pair.code
        if (-not $ok) { $pair.tries++; if ($pair.tries -ge 8) { $pair.code = '' }; return (Fail $ctx 403 'That code is wrong or has run out. Get a new one on the PC.') }
        $pair.code = ''; $key = [Convert]::ToBase64String((New-Random 32))
        $nm = ([string]$b.name -replace '[^\w \-.]', '').Trim(); if (-not $nm) { $nm = 'Phone' }; if ($nm.Length -gt 30) { $nm = $nm.Substring(0, 30) }
        $phones.list = @(@($phones.list) | Where-Object { $_ }) + ([pscustomobject]@{ id = [Guid]::NewGuid().ToString('N').Substring(0, 8); name = $nm; hash = (Get-Hash $key); added = (Get-Date).ToString('s'); last = (Get-Date).ToString('s') })
        Save-Phones
        return (Send $ctx 200 $js (ConvertTo-Json @{ key = $key } -Compress))
    }
    if (((Get-Date) - $unknown.from).TotalSeconds -gt 60) { $unknown.from = Get-Date; $unknown.n = 0 }
    $k = [string]$ctx.Request.Headers['X-Key']; $me = $null; if ($k.Length -gt 100) { $k = '' }
    if ($k) { $h = Get-Hash $k; $me = @($phones.list) | Where-Object { $_ -and $_.hash -ceq $h } | Select-Object -First 1 }
    if (-not $me) { $unknown.n++; if ($unknown.n -gt 120) { return (Fail $ctx 429 'Too many tries. Wait a minute.') }; return (Fail $ctx 401 'This phone is not paired.') }
    $me.last = (Get-Date).ToString('s')
    if ($get -and $path -eq '/p/status') { return (Send $ctx 200 $js (ConvertTo-Json (Get-PhoneStatus) -Depth 6 -Compress)) }
    if (-not $get -and $path -match '^/p/(start|stop|restart|update|backup)/([a-z0-9]+)$') {
        if (-not $phones.control) { return (Fail $ctx 403 'Phones are set to view only.') }
        return (Start-Action $ctx $Matches[1] $Matches[2] $me.name)
    }
    if (-not $get -and $path -match '^/p/reboot(/cancel)?$') {
        if (-not $phones.control) { return (Fail $ctx 403 'Phones are set to view only.') }
        if ($Matches[1]) { $reboot.at = $null } else { Request-Reboot $me.name }
        return (Send $ctx 200 $js '{"ok":true}')
    }
    Fail $ctx 404 'Not found'
}
function Get-PhoneStatus {
    $f = Get-Status
    @{ publicIp = $f.publicIp; rebootIn = $f.rebootIn; now = $f.now; host = $f.host; control = [bool]$phones.control; log = $f.log
       sys = @{ cpu = $sys.cpu; memUsed = $sys.memUsed; memTotal = $sys.memTotal; diskFree = $sys.diskFree; diskTotal = $sys.diskTotal; rxRate = $sys.rxRate; txRate = $sys.txRate; boot = $sys.boot }
       servers = @($f.servers | Where-Object { $_.running -or $_.canControl }); sessions = @(Get-Sessions $false); trafficOk = $f.trafficOk
       backups = @($f.backups | ForEach-Object { $t = ''; $z = 0; if (@($_.files).Count) { $t = $_.files[0].time; $z = $_.files[0].size }; @{ score = $_.score; id = $_.id; time = $t; size = $z } }) }
}
function Write-Out($ctx, $b) {
    # a phone that dropped off mid-reply gets 5 seconds, not forever
    if (-not $ctx.Response.OutputStream.WriteAsync($b, 0, $b.Length).Wait(5000)) { $ctx.Response.Abort(); throw 'Gone' }
}
function Send-File($ctx, $f, $type) {
    if (-not (Test-Path -LiteralPath $f)) { return (Send $ctx 404 'text/plain' '') }
    $b = [IO.File]::ReadAllBytes($f); $ctx.Response.ContentType = $type; $ctx.Response.Headers.Add('Cache-Control', 'max-age=3600')
    $ctx.Response.ContentLength64 = $b.Length; Write-Out $ctx $b; $ctx.Response.Close()
}
function Start-Action($ctx, $act, $id, $who) {
        if ($move.on) { return (Fail $ctx 409 'Servers are being moved right now. Try again when that is done.') }
    $js = 'application/json; charset=utf-8'
    $s = $cfg.servers | Where-Object { $_.id -eq $id }
    if (-not $s) { return (Fail $ctx 404 'Unknown server.') }
    if ($act -eq 'backup') {
        if ((Test-BackupBusy $id) -or (Test-BackupBusy 'all')) { return (Fail $ctx 409 'A backup is already running.') }
        $backupJobs[$id] = Start-Hidden (Join-Path $here 'Panel-Backup.ps1') "-Id $id"
    } else {
        if ($act -eq 'update') {
            if (-not $updates[$id] -or -not $updates[$id].app) { return (Fail $ctx 404 'No Steam install found for this one. Set its server folder in its settings.') }
            if (-not $s.start -and $state[$id].running) { return (Fail $ctx 409 'Close this server first. It has no start script, so BGC cannot restart it.') }
        }
        elseif (-not $s.start) { return (Fail $ctx 404 'That server has no start script.') }
        if ($jobs.ContainsKey($id) -and -not $jobs[$id].proc.HasExited) { return (Fail $ctx 409 'Already working on that server.') }
        $jobs[$id] = @{ action = $act; proc = (Start-Hidden (Join-Path $here 'Panel-Action.ps1') "-Id $id -Action $act") }
    }
    if ($who) { Add-Content (Join-Path $here 'actions.log') ("{0}  {1}: {2} asked for from {3}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $s.name, $act, $who) }
    Send $ctx 200 $js '{"ok":true}'
}

function Update-Traffic {
    # traffic.json comes from Panel-Traffic.ps1; totals only ever grow within one run
    $file = Join-Path $here 'traffic.json'
    # the file is swapped every 3 seconds, so it can vanish for a moment
    $f = Get-Item $file -ErrorAction SilentlyContinue; if (-not $f -and $traffic.at -and ((Get-Date) - $traffic.at).TotalSeconds -lt 30) { return }
    $traffic.ok = [bool]($f -and ((Get-Date) - $f.LastWriteTime).TotalSeconds -lt 30)
    if (-not $traffic.ok) { $traffic.rate = @{}; $traffic.at = $null; return }
    $j = $null; try { $j = [IO.File]::ReadAllText($file) | ConvertFrom-Json } catch { return }
    $at = [DateTime]$j.at
    if ($traffic.at -and $traffic.run -eq $j.run -and $at -le $traffic.at) { return }
    $dt = 0.0; if ($traffic.at) { $dt = ($at - $traffic.at).TotalSeconds }
    $fresh = $traffic.run -ne $j.run
    $rate = @{}
    foreach ($p in $j.t.PSObject.Properties) {
        $rx = [double]$p.Value[0]; $tx = [double]$p.Value[1]; $id = $p.Name
        $old = @(0.0, 0.0); if (-not $fresh -and $traffic.seen.ContainsKey($id)) { $old = $traffic.seen[$id] }
        elseif ($traffic.run -eq '') { $old = @($rx, $tx) }       # panel just opened: do not count the past twice
        $a = [Math]::Max(0, $rx - $old[0]); $b = [Math]::Max(0, $tx - $old[1])
        if ($dt -gt 0) { $rate[$id] = @(($a / $dt), ($b / $dt)) }
        if (-not $traffic.minute.ContainsKey($id)) { $traffic.minute[$id] = @(0.0, 0.0) }
        $traffic.minute[$id][0] += $a; $traffic.minute[$id][1] += $b
        $traffic.seen[$id] = @($rx, $tx)
    }
    $traffic.run = $j.run; $traffic.at = $at; $traffic.rate = $rate
    Update-Sessions $j $at $dt
}
# ---------- capacity: how many players this PC could carry ----------
# Starting guesses, replaced by this PC's own numbers as people play. CPU is in cores, RAM and disk in GB, upload in Mbps.
# base = the server with nobody on, per = each player, most = cores the game can really use, cap = the game's own player limit
$guess = @{
    vrising    = @{ cpu = 0.6; cpuPer = 0.06; most = 4; ram = 4; ramPer = 0.1;  up = 0.15; cap = 60 }
    windrose   = @{ cpu = 0.5; cpuPer = 0.15; most = 4; ram = 6; ramPer = 1.0;  up = 0.5;  cap = 8 }
    enshrouded = @{ cpu = 0.8; cpuPer = 0.4;  most = 8; ram = 4; ramPer = 0.3;  up = 0.5;  cap = 16 }
    conan      = @{ cpu = 0.8; cpuPer = 0.04; most = 4; ram = 8; ramPer = 0.1;  up = 0.3;  cap = 70 }
    vein       = @{ cpu = 0.6; cpuPer = 0.12; most = 4; ram = 6; ramPer = 0.3;  up = 0.4;  cap = 32 }
    valheim    = @{ cpu = 0.4; cpuPer = 0.12; most = 2; ram = 2; ramPer = 0.15; up = 0.5;  cap = 10 }
    palworld   = @{ cpu = 0.8; cpuPer = 0.1;  most = 4; ram = 8; ramPer = 0.3;  up = 0.4;  cap = 32 }
}
$guessNew = @{ cpu = 0.6; cpuPer = 0.15; most = 3; ram = 4; ramPer = 0.3; up = 0.5; cap = 0 }
$diskPer = 0.5                                   # room for each player's part of the world, and its backups
$learnFile = Join-Path $here 'capacity.json'; $learn = @{}; $learnAt = Get-Date; $capacity = @{ at = [DateTime]::MinValue; data = $null }; $other = @{ cpu = -1.0 }
if (Test-Path $learnFile) { try { $j = [IO.File]::ReadAllText($learnFile) | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $h = @{}; foreach ($q in $p.Value.PSObject.Properties) { $h[$q.Name] = [double]$q.Value }; $learn[$p.Name] = $h } } catch { } }
function Add-Learn($now) {
    # once a minute: what each running game used, and how many were on
    foreach ($s in $cfg.servers) {
        $id = $s.id; $m = $minute.game[$id]; $e = $state[$id]
        if (-not $m -or -not $e.running -or -not $e.since -or ($now - [DateTime]$e.since).TotalMinutes -lt 5) { continue }
        $pl = Get-PlayerCount $id; if (-not $pl) { continue }
        $x = [double]$pl.now; $c = $m.cpu / $m.n / 100 * $cores; $g = $m.mem / $m.n / 1GB; $u = -1
        if ($traffic.ok -and $traffic.minute.ContainsKey($id)) { $u = $traffic.minute[$id][1] * 8 / 1e6 / [Math]::Max(1, ($now - $minute.at).TotalSeconds) }
        if (-not $learn.ContainsKey($id)) { $learn[$id] = @{ n = 0.0; x = 0.0; xx = 0.0; c = 0.0; xc = 0.0; g = 0.0; xg = 0.0; ux = 0.0; u = 0.0; top = 0.0 } }
        $l = $learn[$id]
        if ($l.n -gt 20000) { foreach ($k in 'n', 'x', 'xx', 'c', 'xc', 'g', 'xg', 'ux', 'u') { $l[$k] /= 2 } }     # lean toward recent weeks
        $l.n++; $l.x += $x; $l.xx += $x * $x; $l.c += $c; $l.xc += $x * $c; $l.g += $g; $l.xg += $x * $g
        if ($u -ge 0 -and $x -gt 0) { $l.ux += $x; $l.u += $u }
        if ($x -gt $l.top) { $l.top = $x }
    }
    if (($now - $learnAt).TotalMinutes -ge 5) { $script:learnAt = $now; [IO.File]::WriteAllText($learnFile, (ConvertTo-Json $learn -Depth 4), $enc) }
}
function Get-Cost($id) {
    $q = $guess[$id]; if (-not $q) { $q = $guessNew }; $o = $q.Clone(); $o.basis = 'guess'
    $l = $learn[$id]; if (-not $l -or $l.n -lt 5) { return $o }
    $o.basis = 'idle'; $mx = $l.x / $l.n; $d = $l.n * $l.xx - $l.x * $l.x
    if ($l.x -ge 60 -and $l.top -ge 2 -and $d -gt 0) {
        # enough play to see what one more player adds; kept within 5 times the guess so an odd hour cannot throw it off
        $o.basis = 'real'
        $o.cpuPer = [Math]::Min(5 * $q.cpuPer, [Math]::Max($q.cpuPer / 5, ($l.n * $l.xc - $l.x * $l.c) / $d))
        $o.ramPer = [Math]::Min(5 * $q.ramPer, [Math]::Max($q.ramPer / 5, ($l.n * $l.xg - $l.x * $l.g) / $d))
        if ($l.ux -ge 60) { $o.up = [Math]::Min(5 * $q.up, [Math]::Max($q.up / 5, $l.u / $l.ux)) }
    }
    $o.cpu = [Math]::Max(0.02, $l.c / $l.n - $o.cpuPer * $mx); $o.ram = [Math]::Max(0.1, $l.g / $l.n - $o.ramPer * $mx)
    $o
}
function Get-Mix($games, $room) {
    # every one of these on together, filled evenly until something runs out
    $sum = @{ cpu = 0.0; ram = 0.0; up = 0.0; disk = 0.0 }; $per = @{ cpu = 0.0; ram = 0.0; up = 0.0; disk = 0.0 }
    foreach ($g in $games) { $n = $g.alone; $c = $g.cost; $sum.cpu += $c.cpu; $sum.ram += $c.ram; $per.cpu += $n * $c.cpuPer; $per.ram += $n * $c.ramPer; $per.up += $n * $c.up; $per.disk += $n * $diskPer }
    $f = 1.0; $by = 'game'
    foreach ($k in 'cpu', 'ram', 'up', 'disk') { if ($sum[$k] -gt $room[$k]) { $f = 0.0; $by = $k; break }; if ($per[$k] -gt 0) { $v = ($room[$k] - $sum[$k]) / $per[$k]; if ($v -lt $f) { $f = $v; $by = $k } } }
    $share = @{}; $t = 0; foreach ($g in $games) { $share[$g.id] = [int][Math]::Floor($f * $g.alone + 1e-9); $t += $share[$g.id] }
    $use = @{}; foreach ($k in 'cpu', 'ram', 'up', 'disk') { $use[$k] = $sum[$k] + $f * $per[$k] }
    @{ total = $t; by = $by; share = $share; use = $use; short = ($f -eq 0.0) }
}
function Update-Capacity {
    if (-not $sys.memTotal) { return }
    $capacity.at = Get-Date; $mem = 0.0; $cp = 0.0
    foreach ($e in $state.Values) { $mem += $e.mem; $cp += $e.cpu }
    $o = [Math]::Max(0.0, [double]$sys.cpu - $cp) / 100 * $cores; if ($other.cpu -lt 0) { $other.cpu = $o } else { $other.cpu += 0.1 * ($o - $other.cpu) }
    $line = [double]$cfg.uploadMbps; $set = $line -gt 0; if (-not $set) { $line = $sys.nicSpeed / 1e6 }
    # leave slack: 80% of CPU, 85% of memory, 70% of upload, and a tenth of the disk
    $all = @{ cpu = [double]$cores; ram = $sys.memTotal / 1GB; up = $line; disk = $sys.diskTotal / 1GB }
    $used = @{ cpu = $other.cpu; ram = ([Math]::Max(0.0, [double]$sys.memUsed - $mem) / 1GB); up = 0.0; disk = ($sys.diskTotal - $sys.diskFree) / 1GB }
    $room = @{ cpu = [Math]::Max(0.0, 0.8 * $cores - $used.cpu); ram = [Math]::Max(0, 0.85 * $all.ram - $used.ram); up = 0.7 * $line; disk = [Math]::Max(0.0, [double]($sys.diskFree - 0.1 * $sys.diskTotal) / 1GB) }
    $games = @()
    foreach ($s in $cfg.servers) {
        if (-not $state[$s.id].running -and -not $updates[$s.id].app) { continue }          # not installed
        $c = Get-Cost $s.id; $lim = @{}
        $lim.cpu = [Math]::Floor(([Math]::Min($room.cpu, 0.9 * $c.most) - $c.cpu) / $c.cpuPer); $lim.ram = [Math]::Floor(($room.ram - $c.ram) / $c.ramPer)
        $lim.up = [Math]::Floor($room.up / $c.up); $lim.disk = [Math]::Floor($room.disk / $diskPer)
        $n = 1e6; $by = ''; foreach ($k in 'cpu', 'ram', 'up', 'disk') { $lim[$k] = [int][Math]::Max(0.0, [Math]::Min(99999.0, [double]$lim[$k])); if ($lim[$k] -lt $n) { $n = $lim[$k]; $by = $k } }
        if ($c.cap -gt 0 -and $c.cap -le $n) { $n = $c.cap; $by = 'game' }
        $games += @{ id = $s.id; name = $s.name; alone = [int]$n; by = $by; lim = $lim; cap = $c.cap; basis = $c.basis; cost = $c; running = [bool]$state[$s.id].running }
    }
    $full = Get-Mix $games $room; $now = Get-Mix @($games | Where-Object { $_.running }) $room
    $use = @{}; foreach ($k in 'cpu', 'ram', 'up', 'disk') { $use[$k] = @{ pct = [Math]::Round(100 * ($used[$k] + $full.use[$k]) / [Math]::Max(0.001, $all[$k]), 0) } }
    $capacity.data = @{ total = $full.total; by = $full.by; short = $full.short; now = $now.total; nowBy = $now.by; use = $use; line = $line; lineSet = $set
        games = @($games | ForEach-Object { @{ id = $_.id; name = $_.name; alone = $_.alone; by = $_.by; lim = $_.lim; cap = $_.cap; basis = $_.basis; share = $full.share[$_.id] } }) }
}
# ---------- BGC rating ----------
$benchFile = Join-Path $here 'bench.json'; $bench = @{ read = [DateTime]::MinValue; ghz = 0.0; write = 0.0; at = ''; job = $null; tried = [DateTime]::MinValue }; $rating = @{ data = $null }
function Start-Bench { if ($bench.job -and -not $bench.job.HasExited) { return }; $bench.tried = Get-Date; $bench.job = Start-Hidden (Join-Path $here 'Panel-Bench.ps1') '' }
function Limit([double]$v) { [Math]::Round([Math]::Min(100.0, [Math]::Max(0.0, $v)), 0) }
function Update-Rating {
    if (Test-Path $benchFile) { $t = (Get-Item $benchFile).LastWriteTimeUtc
        if ($t -ne $bench.read) { try { $j = [IO.File]::ReadAllText($benchFile) | ConvertFrom-Json; $bench.ghz = [double]$j.ghz; $bench.write = [double]$j.write; $bench.at = [string]$j.at; $bench.read = $t } catch { } } }
    $old = -not $bench.at -or ((Get-Date) - $bench.read.ToLocalTime()).TotalDays -gt 30
    # tests itself once a month, when nobody is on and the PC has settled
    if ($old -and ((Get-Date) - $bench.tried).TotalHours -gt 6 -and ((Get-Date) - [DateTime]$sys.boot).TotalMinutes -gt 10 -and -not (Test-Work) -and -not @($cfg.servers | Where-Object { $p = Get-PlayerCount $_.id; $p -and $p.now -gt 0 }).Count) { Start-Bench }
    if (-not $bench.ghz -or -not $sys.memTotal) { $rating.data = $null; return }
    $gb = $sys.memTotal / 1GB; $line = [double]$cfg.uploadMbps; $set = $line -gt 0; if (-not $set) { $line = $sys.nicSpeed / 1e6 }
    # CPU: core speed counts a little more than core count, since most game servers lean on one core
    $speed = Limit (40 + 20 * ($bench.ghz - 2.5)); $many = Limit (30 + 25 * [Math]::Log($cores / 4.0, 2))
    $c = Limit (0.55 * $speed + 0.45 * $many)
    $r = Limit (30 + 20 * ([Math]::Log([Math]::Max(1.0, $gb), 2) - 3))
    $d = Limit (35 + 15 * [Math]::Log([Math]::Max(1.0, $bench.write) / 150, 2)); $n = Limit (20 + 35 * ([Math]::Log10([Math]::Max(1.0, $line)) - 1))
    if (-not $set) { $n = [Math]::Min(75.0, $n) }                     # a fast network card does not prove a fast internet line
    $all = [int](Limit (0.35 * $c + 0.30 * $r + 0.15 * $d + 0.20 * $n))
    $tier = 'F'; foreach ($q in @('S+', 97), @('S', 90), @('A', 80), @('B', 65), @('C', 50), @('D', 35)) { if ($all -ge $q[1]) { $tier = $q[0]; break } }
    $rating.data = @{ score = $all; tier = $tier; at = $bench.at; busy = [bool]($bench.job -and -not $bench.job.HasExited); netSet = $set
        parts = @(@{ k = 'CPU'; s = $c; w = 35; d = [string]::Format($inv, '{0:0.0} GHz measured, {1} threads', $bench.ghz, $cores) }, @{ k = 'Memory'; s = $r; w = 30; d = [string]::Format($inv, '{0:0} GB', $gb) }
            @{ k = 'Network'; s = $n; w = 20; d = [string]::Format($inv, '{0:#,0} Mbps upload', $line) }, @{ k = 'Write speed'; s = $d; w = 15; d = [string]::Format($inv, '{0:#,0} MB/s measured', $bench.write) }) }
}
function Update-Sample {
    $now = Get-Date
    $dt = 0.0; if ($last.t) { $dt = ($now - $last.t).TotalSeconds }
    $m = Get-Memory
    $sys.memTotal = $m.total; $sys.memUsed = $m.total - $m.free; $sys.boot = $m.boot.ToString('s')
    if ($cpuCounter) { try { $sys.cpu = [Math]::Round($cpuCounter.NextValue(), 1) } catch { } }
    try { $d = New-Object IO.DriveInfo($gamesDir.Substring(0, 1)); $sys.diskFree = [double]$d.AvailableFreeSpace; $sys.diskTotal = [double]$d.TotalSize } catch { }

    $nic = Get-Nic
    if ($nic) {
        $st = $nic.GetIPv4Statistics(); $rx = [double]$st.BytesReceived; $tx = [double]$st.BytesSent
        if ($dt -gt 0 -and $sys.nic -eq $nic.Name -and $rx -ge $last.rx -and $tx -ge $last.tx) {
            $sys.rxRate = ($rx - $last.rx) / $dt; $sys.txRate = ($tx - $last.tx) / $dt
            $minute.rx += $rx - $last.rx; $minute.tx += $tx - $last.tx
        }
        $last.rx = $rx; $last.tx = $tx; $sys.nic = $nic.Name; $sys.nicSpeed = [double]$nic.Speed
    }
    foreach ($s in $cfg.servers) {
        $p = @(Get-Process -Name $s.process -ErrorAction SilentlyContinue)
        $e = @{ running = $p.Count -gt 0; cpu = 0.0; mem = 0.0; since = '' }
        if ($p.Count) {
            $c = 0.0; $start = $null
            foreach ($x in $p) {
                $e.mem += [double]$x.WorkingSet64
                try { $c += $x.TotalProcessorTime.TotalSeconds; if (-not $start -or $x.StartTime -lt $start) { $start = $x.StartTime } } catch { }
            }
            if ($start) { $e.since = $start.ToString('s') }
            if ($dt -gt 0 -and $last.cpu.ContainsKey($s.id) -and $c -ge $last.cpu[$s.id]) { $e.cpu = [Math]::Round(100 * ($c - $last.cpu[$s.id]) / $dt / $cores, 1) }
            $last.cpu[$s.id] = $c
        } else { $last.cpu.Remove($s.id); $players.Remove($s.id) }
        $state[$s.id] = $e
        if ($e.running) { if (-not $minute.game.ContainsKey($s.id)) { $minute.game[$s.id] = @{ cpu = 0.0; mem = 0.0; n = 0 } }; $x = $minute.game[$s.id]; $x.cpu += $e.cpu; $x.mem += $e.mem; $x.n++ }
    }
    $last.t = $now
    Update-Traffic
    $minute.cpu += $sys.cpu; $minute.n++
    if (($now - $minute.at).TotalSeconds -ge 60) {
        $pc = 0; foreach ($s in $cfg.servers) { if ($state[$s.id].running) { $v = Get-PlayerCount $s.id; if ($v) { $pc += $v.now } } }
        $stamp = $now.ToString('yyyy-MM-ddTHH:mm:ss', $inv); $cpu = [Math]::Round($minute.cpu / $minute.n, 1)
        $g = @{}; $gt = @()
        foreach ($k in @($traffic.minute.Keys)) {
            $v = $traffic.minute[$k]; if ($v[0] + $v[1] -le 0) { continue }
            $g[$k] = $v; Add-GameDay $stamp.Substring(0, 10) $k $v[0] $v[1]
            $gt += [string]::Format($inv, '{0}={1:0}/{2:0}', $k, $v[0], $v[1])
        }
        Add-Learn $now; $minute.game = @{}
        $traffic.minute = @{}
        [void]$history.Add(@{ t = $stamp; rx = $minute.rx; tx = $minute.tx; cpu = $cpu; mem = $sys.memUsed; p = $pc; g = $g })
        while ($history.Count -gt 1440) { $history.RemoveAt(0) }
        Add-Day $stamp.Substring(0, 10) $minute.rx $minute.tx
        $row = [string]::Format($inv, '{0},{1:0},{2:0},{3},{4:0},{5},{6}', $stamp, $minute.rx, $minute.tx, $cpu, $sys.memUsed, $pc, ($gt -join ';'))
        try { [IO.File]::AppendAllText($histFile, $row + "`r`n") } catch { }
        $minute.rx = 0.0; $minute.tx = 0.0; $minute.cpu = 0.0; $minute.n = 0; $minute.at = $now
    }
}
function Update-Players {
    foreach ($s in $cfg.servers) {
        if ($s.queryPort -gt 0 -and $state[$s.id].running) { $players[$s.id] = Get-Players $s.queryPort }
    }
}
# ---------- last time each thing was done, read from actions.log ----------
$done = @{}; $donePos = 0L
function Update-Done {
    $al = Join-Path $here 'actions.log'; if (-not (Test-Path $al)) { return }
    $len = (Get-Item $al).Length; if ($len -lt $donePos) { $script:donePos = 0L }; if ($len -eq $donePos) { return }
    $fs = New-Object IO.FileStream($al, 'Open', 'Read', 'ReadWrite'); try { [void]$fs.Seek($donePos, 'Begin'); $buf = New-Object byte[] ($len - $donePos); [void]$fs.Read($buf, 0, $buf.Length) } finally { $fs.Close() }
    $script:donePos = $len
    foreach ($line in [Text.Encoding]::UTF8.GetString($buf).Split("`n")) {
        $m = [regex]::Match($line, '^(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d)  (.+?): (.+?)\s*$'); if (-not $m.Success) { continue }
        $n = $m.Groups[3].Value; $what = $m.Groups[4].Value; $k = ''
        if ($what -like 'restarting*') { $k = 'restart' } elseif ($what -eq 'stopped') { $k = 'stop' } elseif ($what -eq 'running') { $k = 'start' }
        elseif ($what -like 'updated to*') { $k = 'update' } elseif ($what -like 'backed up*') { $k = 'backup' } elseif ($what -like 'backup FAILED*') { $k = 'backupFail' }
        elseif ($what -match '^(\w+) asked for from (.+)$') { if (-not $done.ContainsKey($n)) { $done[$n] = @{} }; $done[$n]['by_' + $Matches[1]] = $Matches[2] + '|' + $m.Groups[1].Value + 'T' + $m.Groups[2].Value }
        if ($k) { if (-not $done.ContainsKey($n)) { $done[$n] = @{} }; $done[$n][$k] = $m.Groups[1].Value + 'T' + $m.Groups[2].Value }
    }
}
# ---------- save sizes over time ----------
$sizeFile = Join-Path $here 'sizes.csv'; $sizes = @{}
if (Test-Path $sizeFile) { foreach ($line in [IO.File]::ReadAllLines($sizeFile)) { $f = $line.Split(','); if ($f.Length -ge 3) { if (-not $sizes.ContainsKey($f[1])) { $sizes[$f[1]] = New-Object Collections.ArrayList }; [void]$sizes[$f[1]].Add(@{ t = [DateTime]::ParseExact($f[0], 'yyyy-MM-ddTHH:mm:ss', $inv); b = [double]::Parse($f[2], $inv) }) } } }
function Measure-Saves($s) {
    $sum = 0.0; $any = $false
    foreach ($p in @($s.saves)) {
        if (-not $p) { continue }
        if (Test-Path -LiteralPath $p -PathType Leaf) { $any = $true; $sum += (Get-Item -LiteralPath $p).Length }
        elseif (Test-Path -LiteralPath $p) { foreach ($f in (New-Object IO.DirectoryInfo($p)).EnumerateFiles('*', 'AllDirectories')) { $any = $true; $sum += $f.Length } }
    }
    if ($any) { $sum } else { -1 }
}
function Update-Sizes {
    # one game per pass, each measured every 6 hours
    foreach ($s in $cfg.servers) {
        if (-not $sizes.ContainsKey($s.id)) { $sizes[$s.id] = New-Object Collections.ArrayList }
        $l = $sizes[$s.id]; $gap = 6; if ($l.Count -lt 48) { $gap = 1 }       # hourly at first so the chart fills in, then every 6 hours
        if ($l.Count -and ((Get-Date) - $l[$l.Count - 1].t).TotalHours -lt $gap) { continue }
        if ($noSaves.ContainsKey($s.id) -and ((Get-Date) - $noSaves[$s.id]).TotalMinutes -lt 30) { continue }
        $b = -1; try { $b = Measure-Saves $s } catch { }
        if ($b -lt 0) { $noSaves[$s.id] = Get-Date; continue }
        $now = Get-Date; [void]$l.Add(@{ t = $now; b = $b })
        [IO.File]::AppendAllText($sizeFile, [string]::Format($inv, "{0},{1},{2:0}`r`n", $now.ToString('yyyy-MM-ddTHH:mm:ss', $inv), $s.id, $b))
        return
    }
}
$noSaves = @{}
$zipFile = Join-Path $here 'zip-sizes.csv'; $zipRead = [DateTime]::MinValue
function Import-Sizes {
    # older backups already hold past sizes (read by Panel-Scan.ps1), so the chart can start before today
    if (-not (Test-Path $zipFile) -or (Get-Item $zipFile).LastWriteTimeUtc -eq $zipRead) { return }
    if (@($cfg.servers | Where-Object { $sizes.ContainsKey($_.id) -and $sizes[$_.id].Count }).Count -eq 0) { return }
    $script:zipRead = (Get-Item $zipFile).LastWriteTimeUtc; $new = $false; $rows = [IO.File]::ReadAllLines($zipFile)
    foreach ($s in $cfg.servers) {
        if (-not $sizes.ContainsKey($s.id) -or -not $sizes[$s.id].Count) { continue }
        $l = $sizes[$s.id]; $first = $l[0]; $add = @()
        foreach ($row in $rows) {
            $f = $row.Split(','); if ($f.Length -lt 4 -or $f[0] -ne $s.id) { continue }
            $t = [DateTime]$f[2]; $b = [double]::Parse($f[3], $inv)
            # skip any that clearly covered different folders
            if ($t -lt $first.t.AddMinutes(-30) -and $b -gt 0.5 * $first.b -and $b -lt 2 * $first.b) { $add += @{ t = $t; b = $b } }
        }
        if ($add.Count) { $l.InsertRange(0, [object[]]@($add | Sort-Object { $_.t })); $new = $true }
    }
    if (-not $new) { return }
    $out = foreach ($id in $sizes.Keys) { foreach ($p in $sizes[$id]) { [string]::Format($inv, '{0},{1},{2:0}', $p.t.ToString('yyyy-MM-ddTHH:mm:ss', $inv), $id, $p.b) } }
    [IO.File]::WriteAllLines($sizeFile, [string[]]@($out | Sort-Object))
}
function Get-GrowthChart {
    $out = @()
    foreach ($s in $cfg.servers) {
        if (-not $sizes.ContainsKey($s.id) -or -not $sizes[$s.id].Count) { continue }
        $l = @($sizes[$s.id] | Where-Object { ((Get-Date) - $_.t).TotalDays -le 91 }); if (-not $l.Count) { continue }
        $step = [Math]::Max(1, [int][Math]::Ceiling($l.Count / 200)); $t = @(); $b = @()
        for ($i = ($l.Count - 1) % $step; $i -lt $l.Count; $i += $step) { $t += $l[$i].t.ToString('s'); $b += $l[$i].b }
        $out += @{ id = $s.id; name = $s.name; t = @($t); b = @($b); perDay = (Get-Growth $s.id) }
    }
    $out
}
function Get-Growth($id) {
    # straight-line fit over the last 30 days, in bytes a day; needs at least a day of history
    if (-not $sizes.ContainsKey($id)) { return $null }
    $p = @($sizes[$id] | Where-Object { ((Get-Date) - $_.t).TotalDays -le 30 }); if ($p.Count -lt 3) { return $null }
    $t0 = $p[0].t; if (($p[$p.Count - 1].t - $t0).TotalHours -lt 24) { return $null }
    $n = $p.Count; $sx = 0.0; $sy = 0.0; $sxx = 0.0; $sxy = 0.0
    foreach ($q in $p) { $x = ($q.t - $t0).TotalDays; $sx += $x; $sy += $q.b; $sxx += $x * $x; $sxy += $x * $q.b }
    $d = $n * $sxx - $sx * $sx; if ($d -eq 0) { return $null }
    ($n * $sxy - $sx * $sy) / $d
}
function Get-Score($s, $files, $info) {
    # 40 how recent, 30 checked and readable, 15 enough copies, 15 size looks normal
    $why = @(); if (-not $files.Count) { return @{ score = 0; why = @('No backup yet') } }
    $h = ((Get-Date) - [DateTime]$files[0].time).TotalHours; $st = [Math]::Max(1, [double]$cfg.backup.staleHours); $score = 40.0
    if ($h -gt $st) { $score = [Math]::Max(0, 40 * (1 - ($h - $st) / (2 * $st))); $why += 'Out of date' }
    $i = $info[$files[0].name]
    if (-not $i) { $score += 15; $why += 'Made before backups were checked' } elseif ($i.ok) { $score += 30 } else { $why += 'Some files were locked and skipped' }
    $want = [Math]::Max(1, [int]$cfg.backup.keep); $score += 15 * [Math]::Min(1, $files.Count / $want); if ($files.Count -lt $want) { $why += "$($files.Count) of $want copies" }
    if ($files.Count -gt 1) { $avg = ($files | Select-Object -Skip 1 | ForEach-Object { $_.size } | Measure-Object -Average).Average; if ($files[0].size -lt 0.5 * $avg) { $why = @('Much smaller than the last ones') + $why; $score = [Math]::Min($score, 60) } else { $score += 15 } } else { $score += 15 }
    $dn = $done[$s.name]; if ($dn -and $dn.backupFail -and $dn.backupFail -gt [string]$files[0].time) { $score = [Math]::Min($score, 45); $why = @('The last try failed') + $why }
    @{ score = [int][Math]::Round($score); why = $why }
}
$scan = @{ job = $null; at = [DateTime]::MinValue; read = [DateTime]::MinValue; ok = $true; root = ''; files = @{}; slow = $false }; $scanFile = Join-Path $here 'backup-list.json'
function Start-Scan {
    if ($scan.job -and -not $scan.job.HasExited) {
        $scan.slow = ((Get-Date) - $scan.at).TotalSeconds -gt 90
        if (((Get-Date) - $scan.at).TotalMinutes -lt 10) { return }; try { $scan.job.Kill() } catch { }
    }
    $scan.slow = $false; $scan.at = Get-Date; $scan.job = Start-Hidden (Join-Path $here 'Panel-Scan.ps1') ''
}
function Read-Scan {
    if (-not (Test-Path $scanFile)) { return $false }
    $t = (Get-Item $scanFile).LastWriteTimeUtc; if ($t -eq $scan.read) { return $false }
    try { $j = [IO.File]::ReadAllText($scanFile) | ConvertFrom-Json } catch { return $false }
    $scan.read = $t; $scan.ok = [bool]$j.ok; $scan.root = [string]$j.root; $scan.files = @{}
    foreach ($f in @($j.files)) { if (-not $f) { continue }; if (-not $scan.files.ContainsKey($f.id)) { $scan.files[$f.id] = New-Object Collections.ArrayList }; [void]$scan.files[$f.id].Add(@{ name = $f.name; time = [string](Get-Date $f.time -Format 's'); size = [double]$f.size }) }
    $true
}
function Update-Backups {
    Update-Done
    $backups.at = Get-Date
    [void](Read-Scan); $backups.ok = $scan.ok
    $info = @{}; $bf = Join-Path $here 'backup-info.csv'
    if (Test-Path $bf) { foreach ($line in [IO.File]::ReadAllLines($bf)) { $f = $line.Split(','); if ($f.Length -ge 7) { $info[$f[2]] = @{ raw = [double]$f[4]; ok = $f[6].Trim() -eq '1' } } } }
    $out = @(); $total = 0.0; $counted = 0
    foreach ($s in $cfg.servers) {
        $files = @()
        if ($scan.files.ContainsKey($s.id) -and $scan.root -eq $cfg.backup.root) { $files = @($scan.files[$s.id]) }
        $l = @(); if ($sizes.ContainsKey($s.id)) { $l = @($sizes[$s.id]) }
        $has = $l.Count -gt 0; $on = [bool]$s.backupOn; $sc = $null
        if ($has -or $files.Count) { $sc = Get-Score $s $files $info; if ($on) { $total += $sc.score; $counted++ } }
        $step = [Math]::Max(1, [int][Math]::Ceiling($l.Count / 60)); $pts = @(); for ($i = 0; $i -lt $l.Count; $i += $step) { $pts += $l[$i].b }
        $item = @{ id = $s.id; name = $s.name; files = $files; on = $on; hasSaves = $has; score = $null; why = @(); growth = (Get-Growth $s.id); points = @($pts); raw = $null }
        if ($sc) { $item.score = $sc.score; $item.why = @($sc.why) }; if ($has) { $item.raw = $l[$l.Count - 1].b }
        $out += $item
    }
    $backups.items = $out; $backups.score = $null; if ($counted) { $backups.score = [int][Math]::Round($total / $counted) }
}
function Test-BackupBusy($id) { $backupJobs.ContainsKey($id) -and -not $backupJobs[$id].HasExited }
function Get-Tail($file, $n) { if (Test-Path $file) { @(Get-Content $file -Tail $n | ForEach-Object { [string]$_ }) } else { @() } }

function Get-Status {
    $list = @()
    foreach ($s in $cfg.servers) {
        $e = $state[$s.id]; $pl = Get-PlayerCount $s.id
        $busy = $jobs.ContainsKey($s.id) -and -not $jobs[$s.id].proc.HasExited
        $act = ''; if ($busy) { $act = $jobs[$s.id].action }
        $list += @{ id = $s.id; name = $s.name; ports = $s.ports; running = $e.running; cpu = $e.cpu; mem = $e.mem; since = $e.since
            players = $pl; hasQuery = $s.queryPort -gt 0; paused = (Test-Path (Get-Flag $s $gamesDir))
            rate = $traffic.rate[$s.id]; art = (Test-Path (Join-Path $here ('art\' + $s.id + '.jpg')))
            joinPort = [int]$s.joinPort; build = $updates[$s.id].build; done = $done[$s.name]; dailyAt = [string]$s.dailyAt; canUpdate = [bool]$updates[$s.id].app; version = $updates[$s.id].version; latest = $updates[$s.id].latest; updateReady = [bool]$updates[$s.id].ready; canControl = [bool]$s.start; hasConfig = @(@($s.configs) | Where-Object { $_ }).Count -gt 0; backupBusy = ((Test-BackupBusy $s.id) -or (Test-BackupBusy 'all'))
             staysStopped = [bool]$s.staysStopped; busy = $busy; action = $act }
    }
    $days = @()
    for ($i = 13; $i -ge 0; $i--) {
        $k = (Get-Date).AddDays(-$i).ToString('yyyy-MM-dd', $inv); $v = $daily[$k]
        if ($v) { $days += @{ d = $k; rx = $v.rx; tx = $v.tx; g = $dailyGame[$k] } } else { $days += @{ d = $k; rx = 0; tx = 0; g = $null } }
    }
    $rb = $null; if ($reboot.at) { $rb = [Math]::Max(0, [int]($reboot.at - (Get-Date)).TotalSeconds) }
    @{ move = $move.state; moving = $move.on; gamesRoot = $gamesDir; newer = $newer.version; rating = $rating.data; schedule = $cfg.schedule; capacity = $capacity.data; backupScore = $backups.score; stamp = $stamp0; updAt = $updAt; checking = [bool]($updJob -and -not $updJob.HasExited); publicIp = $public.ip; rebootIn = $rb; discordOn = [bool]$discord.on; sessions = @(Get-Sessions $true); left = @($left.ToArray()); discordNote = $dcNote; now = (Get-Date).ToString('s'); host = [Environment]::MachineName; sys = $sys; servers = $list; days = $days
       backupRunning = [bool](Test-BackupBusy 'all'); trafficOk = [bool]$traffic.ok; backupsOk = $backups.ok; backupsSlow = $scan.slow; backupRoot = $cfg.backup.root
       backups = @($backups.items); stale = $cfg.backup.staleHours; keep = $cfg.backup.keep; every = $cfg.backup.everyHours; log = @(Get-Tail (Join-Path $here 'actions.log') 12) }
}
function Start-Hidden([string]$file, [string]$more) {
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $file + '" ' + $more
    if ($onWin) { Start-Process powershell.exe -ArgumentList $a -WindowStyle Hidden -PassThru } else { Start-Process pwsh -ArgumentList $a -PassThru }
}
function Send($ctx, [int]$code, [string]$type, [string]$body) {
    $b = [Text.Encoding]::UTF8.GetBytes($body)
    $ctx.Response.StatusCode = $code
    $ctx.Response.ContentType = $type
    $ctx.Response.Headers.Add('Cache-Control', 'no-store')
    $ctx.Response.Headers.Add('X-Frame-Options', 'DENY')
    $ctx.Response.ContentLength64 = $b.Length
    Write-Out $ctx $b
    $ctx.Response.Close()
}
function Get-Buckets {
    # 24 hours in 10 minute steps; b = 0 is the oldest
    $end = Get-Date; $map = @{}
    foreach ($h in $history) {
        $b = 143 - [int][Math]::Floor(($end - [DateTime]::ParseExact($h.t, 'yyyy-MM-ddTHH:mm:ss', $inv)).TotalMinutes / 10)
        if ($b -lt 0 -or $b -gt 143) { continue }
        if (-not $map.ContainsKey($b)) { $map[$b] = @{ b = $b; n = 0; rx = 0.0; tx = 0.0; p = 0; g = @{} } }
        $m = $map[$b]; $m.n++; $m.rx += $h.rx; $m.tx += $h.tx; if ($h.p -gt $m.p) { $m.p = $h.p }
        foreach ($k in $h.g.Keys) { if (-not $m.g.ContainsKey($k)) { $m.g[$k] = @(0.0, 0.0) }; $m.g[$k][0] += $h.g[$k][0]; $m.g[$k][1] += $h.g[$k][1] }
    }
    $map.Keys | Sort-Object | ForEach-Object { $map[$_] }
}
function Read-Small($ctx) {
    # for requests from the internet: tiny bodies only, and nobody gets to hold the panel up by sending slowly
    $n = $ctx.Request.ContentLength64; if ($n -lt 1 -or $n -gt 2048) { throw 'Bad size' }
    $buf = New-Object byte[] $n; $at = 0; $until = (Get-Date).AddSeconds(3)
    while ($at -lt $n) {
        $t = $ctx.Request.InputStream.ReadAsync($buf, $at, [int]($n - $at)); $ms = [int]($until - (Get-Date)).TotalMilliseconds
        if ($ms -le 0 -or -not $t.Wait($ms)) { throw 'Too slow' }
        if ($t.Result -le 0) { throw 'Cut off' }; $at += $t.Result
    }
    [Text.Encoding]::UTF8.GetString($buf)
}
function Read-Body($ctx) {
    if ($ctx.Request.ContentLength64 -gt 8MB) { throw 'Too large' }
    $rd = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
    try { $rd.ReadToEnd() } finally { $rd.Close() }
}
function Fail($ctx, [int]$code, [string]$msg) { Send $ctx $code 'application/json; charset=utf-8' (ConvertTo-Json @{ error = $msg } -Compress) }
function Get-ConfigFiles($s) {
    # wildcards in a path pick the newest match (Windrose keeps worlds in a folder with a random name)
    $i = 0
    foreach ($c in @($s.configs)) {
        if (-not $c -or -not $c.path) { continue }
        $p = $c.path
        if ($p -match '[\*\?]') { $hit = Get-Item $p -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($hit) { $p = $hit.FullName } }
        @{ i = $i; label = $c.label; path = $p; format = $c.format; after = $c.after; exists = (Test-Path -LiteralPath $p -PathType Leaf) }
        $i++
    }
}
function Save-Config($new) {
    $new | Add-Member -NotePropertyName gamesRoot -NotePropertyValue $gamesDir -Force      # only a move or /api/gamesdir changes this
    if (Test-Path $cfgFile) { Copy-Item $cfgFile ($cfgFile + '.bak') -Force }
    $was = Get-Times $cfg
    Save-Text $cfgFile (ConvertTo-Json $new -Depth 8)
    $script:cfg = Read-Config
    Update-Rating
    Reset-Schedule $was (Get-Times $cfg)
    Start-Scan; Update-Sample; Update-Backups
    foreach ($s in $cfg.servers) { Update-Build $s }
    Update-Capacity; Start-UpdateCheck
    [void](Start-Hidden (Join-Path $here 'Panel-Art.ps1') '')
}
function Test-Settings($n) {
    if (-not $n.backup.root -or $n.backup.root -notmatch '^([A-Za-z]:\\|\\\\)') { return 'Backup folder must be a full path, like D:\Backups.' }
    if ([int]$n.backup.keep -lt 1 -or [int]$n.backup.keep -gt 100) { return 'Copies to keep must be 1 to 100.' }
    if ([int]$n.backup.everyHours -lt 0 -or [int]$n.backup.staleHours -lt 1) { return 'Check the backup hours.' }
    if ([double]$n.uploadMbps -lt 0 -or [double]$n.uploadMbps -gt 100000) { return 'Upload speed must be in Mbps, like 500.' }
    foreach ($t in @($n.schedule.backupAt, $n.schedule.pcAt) + @($n.servers | ForEach-Object { $_.dailyAt })) { if ($t -and $t -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { return 'Times must look like 05:00.' } }
    $seen = @{}
    foreach ($s in $n.servers) {
        if ($s.id -notmatch '^[a-z0-9]{1,30}$') { return 'Bad server id.' }
        if ($seen.ContainsKey($s.id)) { return 'Two servers have the same id.' }; $seen[$s.id] = 1
        if (-not $s.name) { return 'Every server needs a name.' }
        if ($s.process -notmatch '^[\w\-. ]{3,}\*?$') { return "$($s.name): the program name needs at least 3 letters, without .exe." }
        if ($s.backup -notmatch '^[\w\- ]+$') { return "$($s.name): the backup folder name can only use letters, numbers, spaces and dashes." }
        if ($s.start -and ($s.start -notmatch '^[A-Za-z]:\\.+\.(bat|cmd)$' -or $s.start -match '["%&|<>^]')) { return "$($s.name): the start script must be the full path of a .bat file." }
        if ($s.start -and -not (Test-Path -LiteralPath $s.start)) { return "$($s.name): cannot find $($s.start)." }
        if ([int]$s.joinPort -lt 0 -or [int]$s.joinPort -gt 65535) { return "$($s.name): bad connect port." }
        if ([int]$s.queryPort -lt 0 -or [int]$s.queryPort -gt 65535) { return "$($s.name): bad query port." }
    }
    ''
}
$games = $null; try { $games = [IO.File]::ReadAllText((Join-Path $here 'games.json')) | ConvertFrom-Json } catch { }
$steamJob = $null; $startLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Start-Panel.lnk'
function New-StartScript($m) {
    # Writes Start-<Name>.bat with the same update-and-restart loop as the other servers
    $short = ($m.name -replace '[^A-Za-z0-9]', '')
    if (-not $short) { throw 'Give the server a name first.' }
    if ([string]$m.app -notmatch '^\d{3,9}$') { throw 'The Steam server app ID is a number.' }
    if ($m.exe -notmatch '^[\w\-. \\]+\.exe$' -or $m.exe -match '\.\.') { throw 'The program should look like Folder\Server.exe, inside the server folder.' }
    if ($m.args -match '[%&|<>^\r\n]') { throw 'Launch options cannot use % & | < > or ^.' }
    $id = $short.ToLower(); if ([string]$m.id -match '^[a-z0-9]{1,30}$') { $id = [string]$m.id }
    $base = $gamesDir; if ($m.base) { $base = ([string]$m.base).Trim().TrimEnd('\'); $why = Test-Dir $base; if ($why) { throw $why } }
    try { if (-not (Test-Path -LiteralPath $base)) { [void](New-Item -ItemType Directory -Path $base -Force -ErrorAction Stop) } } catch { throw "Could not make $base. Pick another folder." }
    $dir = Join-Path $base $id; $bat = Join-Path $base "Start-$short.bat"
    if ($dir -match '[%&|<>^!]') { throw 'The folder BGC is in has a character start scripts cannot use. Move it somewhere like C:\GameServers.' }
    if (Test-Path $bat) { throw "Start-$short.bat already exists. Pick it under 'I have a start script'." }
    $exe = Split-Path -Leaf $m.exe; $sub = Split-Path -Parent $m.exe; $work = $dir; if ($sub) { $work = Join-Path $dir $sub }
    $lines = '@echo off', "title $short Server", "set STEAMCMD=$steamCmd"
    if ($m.setAppId -and [string]$m.steamApp -match '^\d{3,9}$') { $lines += "set SteamAppId=$($m.steamApp)" }
    $lines += ':loop',
        "if exist `"$base\$id.paused`" (echo Paused from Blunder Game Control. & timeout /t 10 & exit /b)",
        'echo Checking for updates...', "%STEAMCMD% +force_install_dir `"$dir`" +login anonymous +app_update $($m.app) validate +quit",
        'echo Starting...', "cd /d `"$work`"", 'if not exist logs mkdir logs', "`"$exe`" $($m.args)", 'echo Server exited, restarting in 10s...', 'timeout /t 10 /nobreak', 'goto loop'
    [IO.File]::WriteAllText($bat, (($lines -join "`r`n") + "`r`n"), [Text.Encoding]::Default)
    $bat
}
function Invoke-Request($ctx) {
    $path = $ctx.Request.Url.AbsolutePath; $js = 'application/json; charset=utf-8'; $get = $ctx.Request.HttpMethod -eq 'GET'
    if ($get) {
        if ($path -eq '/') { return (Send $ctx 200 'text/html; charset=utf-8' $html) }
        if ($path -match '^/art/([a-z0-9]+)$') {
            return (Send-File $ctx (Join-Path $here ('art\' + $Matches[1] + '.jpg')) 'image/jpeg')
        }
        if ($path -eq '/api/status') { return (Send $ctx 200 $js (ConvertTo-Json (Get-Status) -Depth 7 -Compress)) }
        if ($path -eq '/api/growth') { return (Send $ctx 200 $js (ConvertTo-Json @{ games = @(Get-GrowthChart) } -Depth 5 -Compress)) }
        if ($path -eq '/api/history') { return (Send $ctx 200 $js (ConvertTo-Json @{ rows = @(Get-Buckets) } -Depth 5 -Compress)) }
    }
    # everything below can read passwords or change things, so it needs the token from the page itself
    if ($ctx.Request.Headers['X-Panel'] -ne $token) { return (Fail $ctx 403 'Reload the page and try again.') }
    if ($get) {
        if ($path -eq '/api/schedule') { return (Send $ctx 200 $js (ConvertTo-Json (Get-WindowsTasks) -Depth 5 -Compress)) }
        if ($path -eq '/api/settings') { return (Send $ctx 200 $js (ConvertTo-Json $cfg -Depth 8 -Compress)) }
        if ($path -eq '/api/browse') { $r = ''; $b = [bool]($pickJob -and -not $pickJob.HasExited); if (-not $b) { try { $r = [string]([IO.File]::ReadAllText((Join-Path $here 'picked.json')) | ConvertFrom-Json).path } catch { } }; return (Send $ctx 200 $js (ConvertTo-Json @{ busy = $b; path = $r } -Compress)) }
        if ($path -eq '/api/helpers') {
            $pr = @(Get-Process | Where-Object { $_.WorkingSet64 -gt 80MB } | Select-Object -ExpandProperty ProcessName -Unique | Sort-Object | ForEach-Object { [string]$_ })
            $ba = @(@($gamesDir, $root) | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter 'Start-*.bat' } | Where-Object { $_.Name -ne 'Start-Panel.bat' } | ForEach-Object { [string]$_.FullName })
            return (Send $ctx 200 $js (ConvertTo-Json @{ processes = $pr; scripts = $ba; root = $gamesDir; drives = @(Get-Drives); games = $games; steam = (Test-Path $steamCmd); steamBusy = [bool]($steamJob -and -not $steamJob.HasExited); morning = (Test-Path (Join-Path $root 'Midday-Update.ps1')); startup = (Test-Path $startLnk) } -Depth 6 -Compress))
        }
        if ($path -eq '/api/discord') { return (Send $ctx 200 $js (ConvertTo-Json $discord -Depth 6 -Compress)) }
        if ($path -eq '/api/phone') { return (Send $ctx 200 $js (ConvertTo-Json (Get-PhoneInfo) -Depth 5 -Compress)) }
        if ($path -match '^/api/config/([a-z0-9]+)$') {
            $id = $Matches[1]; $s = $cfg.servers | Where-Object { $_.id -eq $id }
            if (-not $s) { return (Fail $ctx 404 'Unknown server.') }
            $files = @(Get-ConfigFiles $s | ForEach-Object { $t = ''; if ($_.exists) { $t = [IO.File]::ReadAllText($_.path) }; @{ i = $_.i; label = $_.label; path = $_.path; format = $_.format; exists = $_.exists; text = $t } })
            return (Send $ctx 200 $js (ConvertTo-Json @{ files = $files } -Depth 4 -Compress))
        }
        return (Send $ctx 404 'text/plain' 'Not found')
    }
    if ($ctx.Request.HttpMethod -ne 'POST') { return (Send $ctx 405 'text/plain' '') }
    if ($move.on -and $path -match '^/api/(backup|config|settings|script|start|stop|restart|update|tray|reboot|gamesdir)(/|$)') { return (Fail $ctx 409 'Servers are being moved right now. Try again when that is done.') }
    if ($path -eq '/api/browse') {
        if (-not ($pickJob -and -not $pickJob.HasExited)) { Remove-Item (Join-Path $here 'picked.json') -Force -ErrorAction SilentlyContinue; $st = [string]((Read-Body $ctx) | ConvertFrom-Json).start; $a = ''; if ($st -and -not (Test-Dir $st)) { $a = '-Start "' + $st + '"' }; $script:pickJob = Start-Hidden (Join-Path $here 'Pick-Folder.ps1') $a }
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/move') { $why = Start-Move ((Read-Body $ctx) | ConvertFrom-Json); if ($why) { return (Fail $ctx 400 $why) }; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/move/clear') { if (-not $move.on) { Remove-Item $moveFile -Force -ErrorAction SilentlyContinue; $move.state = $null }; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -match '^/api/backup/([a-z0-9]+)$') {
        $id = $Matches[1]
        if ($id -ne 'all' -and -not ($cfg.servers | Where-Object { $_.id -eq $id })) { return (Fail $ctx 404 'Unknown server.') }
        if ((Test-BackupBusy $id) -or (Test-BackupBusy 'all')) { return (Fail $ctx 409 'A backup is already running.') }
        $backupJobs[$id] = Start-Hidden (Join-Path $here 'Panel-Backup.ps1') "-Id $id"
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -match '^/api/config/([a-z0-9]+)$') {
        $id = $Matches[1]; $s = $cfg.servers | Where-Object { $_.id -eq $id }
        if (-not $s) { return (Fail $ctx 404 'Unknown server.') }
        if ($jobs.ContainsKey($id) -and -not $jobs[$id].proc.HasExited) { return (Fail $ctx 409 'Already working on that server.') }
        if (-not $s.start -and $state[$id].running) { return (Fail $ctx 409 'Close this server first. It has no start script, so BGC cannot restart it.') }
        $body = (Read-Body $ctx) | ConvertFrom-Json
        $known = @(Get-ConfigFiles $s); $out = @()
        foreach ($f in $body.files) {
            $k = $known | Where-Object { $_.i -eq [int]$f.i }        # only files listed for this server can be written
            if (-not $k -or -not $k.exists) { return (Fail $ctx 400 'That settings file is missing.') }
            if ($k.format -eq 'json') { try { [void]($f.text | ConvertFrom-Json) } catch { return (Fail $ctx 400 'Those settings would not be valid. Nothing was saved.') } }
            $out += @{ path = $k.path; text = [string]$f.text; after = $k.after }
        }
        $pd = Join-Path $here 'pending'; if (-not (Test-Path $pd)) { New-Item -ItemType Directory -Path $pd | Out-Null }
        [IO.File]::WriteAllText((Join-Path $pd "$id.json"), (ConvertTo-Json @{ files = @($out) } -Depth 4), $enc)
        $jobs[$id] = @{ action = 'apply'; proc = (Start-Hidden (Join-Path $here 'Panel-Action.ps1') "-Id $id -Action apply") }
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/settings') {
        $n = (Read-Body $ctx) | ConvertFrom-Json
        $n.port = $cfg.port
        $why = Test-Settings $n
        if ($why) { return (Fail $ctx 400 $why) }
        Save-Config $n
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/script') {
        try { $bat = New-StartScript ((Read-Body $ctx) | ConvertFrom-Json) } catch { return (Fail $ctx 400 $_.Exception.Message) }
        return (Send $ctx 200 $js (ConvertTo-Json @{ path = $bat } -Compress))
    }
    if ($path -match '^/api/art/([a-z0-9]+)$') {
        $id = $Matches[1]
        if (-not ($cfg.servers | Where-Object { $_.id -eq $id })) { return (Fail $ctx 404 'Save the server first.') }
        $b = [Convert]::FromBase64String((Read-Body $ctx))
        if ($b.Length -lt 4 -or $b[0] -ne 0xFF -or $b[1] -ne 0xD8) { return (Fail $ctx 400 'That is not a picture.') }
        $d = Join-Path $here 'art'; if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
        [IO.File]::WriteAllBytes((Join-Path $d "$id.jpg"), $b)
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/enable-traffic') {
        Start-Process (Join-Path $root 'Enable-GameTraffic.bat')       # Windows asks for permission on screen
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -match '^/api/(start|stop|restart|update)/([a-z0-9]+)$') { return (Start-Action $ctx $Matches[1] $Matches[2] '') }
    if ($path -eq '/api/discord') {
        $n = (Read-Body $ctx) | ConvertFrom-Json
        $urls = @($n.main) + @($n.servers.PSObject.Properties | Where-Object { $_.Value.mode -eq 'own' } | ForEach-Object { $_.Value.url })
        foreach ($u in $urls) { if ($u -and $u -notmatch $hookRule) { return (Fail $ctx 400 'A webhook address should start with https://discord.com/api/webhooks/') } }
        Save-Text $dcFile (ConvertTo-Json $n -Depth 6); $script:discord = Read-Discord; $script:dcNote = ''; $board.text = ''; $board.next = [DateTime]::MinValue
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/discord/test') {
        $u = [string]((Read-Body $ctx) | ConvertFrom-Json).url
        if ($u -notmatch $hookRule) { return (Fail $ctx 400 'Paste a webhook address first. It starts with https://discord.com/api/webhooks/') }
        $script:dcNote = ''; Add-Message $u 'POST' @{ username = 'Blunder Game Control'; embeds = @(@{ title = 'Test message'; description = 'Alerts will show up here.'; color = $colors.info }) } 'event'
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -match '^/api/invite/([a-z0-9]+)$') {
        $id = $Matches[1]; $u = Get-Hook $id
        if ($u -notmatch $hookRule) { return (Fail $ctx 400 'Set up Discord first, under the cogwheel at the top.') }
        $sv = $cfg.servers | Where-Object { $_.id -eq $id }; if (-not $sv) { return (Fail $ctx 404 'Unknown server.') }
        $t = [string]((Read-Body $ctx) | ConvertFrom-Json).text; if (-not $t -or $t.Length -gt 1500) { return (Fail $ctx 400 'Nothing to post.') }
        Add-Message $u 'POST' @{ username = 'Blunder Game Control'; embeds = @(@{ title = 'Join us on ' + $sv.name; description = $t; color = $colors.info }) } 'event'
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/updates') { Start-UpdateCheck; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/tray') { $cfg.closeToTray = [bool]((Read-Body $ctx) | ConvertFrom-Json).on; Save-Text $cfgFile (ConvertTo-Json $cfg -Depth 8); return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/wintasks/list' -or $path -eq '/api/wintasks/more') {
        $m = '-Mode list'; if ($path -like '*more') { $m += ' -Ask' }; [void](Start-WinTasks $m); return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/wintasks/apply') {
        $w = @(((Read-Body $ctx) | ConvertFrom-Json).changes); $seen = @((Get-WindowsTasks).tasks | ForEach-Object { $_.path }); $c = @()
        foreach ($x in $w) {
            if ($seen -notcontains [string]$x.path) { return (Fail $ctx 400 'That Windows task is not on the list. Close this and open it again.') }
            foreach ($t in @($x.times)) { if ($t -notmatch '^([01]\d|2[0-3]):[0-5]\d$') { return (Fail $ctx 400 'Pick a time, or switch that one off.') } }
            $c += @{ path = [string]$x.path; times = @($x.times); on = [bool]$x.on }
        }
        if (-not $c.Count) { return (Fail $ctx 400 'Nothing to change.') }
        if ($winJob -and -not $winJob.HasExited) { return (Fail $ctx 409 'Still working on the last change. Check for a Windows permission box.') }
        [IO.File]::WriteAllText((Join-Path $here 'win-change.json'), (ConvertTo-Json @{ changes = @($c) } -Depth 5), $enc)
        [void](Start-WinTasks '-Mode apply'); return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/steamcmd') { if (-not ($steamJob -and -not $steamJob.HasExited)) { $script:steamJob = Start-Hidden (Join-Path $here 'Get-SteamCMD.ps1') '' }; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/startup') {
        $on = [bool]((Read-Body $ctx) | ConvertFrom-Json).on; $more = ''; if (-not $on) { $more = '-Off' }
        $p = Start-Hidden (Join-Path $here 'Set-Startup.ps1') $more; [void]$p.WaitForExit(15000)
        if ((Test-Path $startLnk) -ne $on) { return (Fail $ctx 500 'Windows did not allow that change.') }
        return (Send $ctx 200 $js '{"ok":true}')
    }
    if ($path -eq '/api/bench') { Start-Bench; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/reboot') { Request-Reboot ''; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/reboot/cancel') { $reboot.at = $null; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/phone/enable') { Start-Process (Join-Path $root 'Enable-PhoneAccess.bat'); $script:nextPhone = [DateTime]::MinValue; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/phone/pair') {
        $abc = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
        $pair.code = -join ((New-Random 8) | ForEach-Object { $abc[$_ % 32] }); $pair.until = (Get-Date).AddMinutes(10); $pair.tries = 0
        return (Send $ctx 200 $js (ConvertTo-Json @{ code = $pair.code } -Compress))
    }
    if ($path -eq '/api/phone/reset') { $phones.list = @(); $pair.code = ''; Save-Phones; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -match '^/api/phone/anywhere/(on|off)$') { $script:nextPhone = [DateTime]::MinValue; Start-Process (Join-Path $root 'Enable-Anywhere.bat') -ArgumentList $Matches[1]; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -eq '/api/phone/control') { $phones.control = [bool]((Read-Body $ctx) | ConvertFrom-Json).on; Save-Phones; return (Send $ctx 200 $js '{"ok":true}') }
    if ($path -match '^/api/phone/remove/([a-f0-9]{8})$') { $rid = $Matches[1]; $phones.list = @(@($phones.list) | Where-Object { $_ -and $_.id -ne $rid }); Save-Phones; return (Send $ctx 200 $js '{"ok":true}') }
    Send $ctx 404 'text/plain' 'Not found'
}

# ---------- main loop ----------
Update-Sample; Update-Players; Update-Logs
foreach ($s in $cfg.servers) { Update-Build $s }
Update-Capacity; Update-Rating
[void](Start-Hidden (Join-Path $here 'Panel-Art.ps1') '')
# right after a reboot, start the servers that are set to start with the panel
if (((Get-Date) - [DateTime]$sys.boot).TotalMinutes -lt 15) {
    foreach ($s in $cfg.servers) {
        if ($s.autoStart -and $s.start -and -not $state[$s.id].running -and -not (Test-Path (Get-Flag $s $gamesDir))) {
            $jobs[$s.id] = @{ action = 'start'; proc = (Start-Hidden (Join-Path $here 'Panel-Action.ps1') "-Id $($s.id) -Action start") }
        }
    }
}
if (((Get-Date) - [DateTime]$sys.boot).TotalMinutes -lt 15) { Send-Event 'status' '' 'The PC restarted and BGC is back' 'info' }
$nextAuto = (Get-Date).AddHours([Math]::Max(1, [int]$cfg.backup.everyHours)); $autoWas = [int]$cfg.backup.everyHours
$nextSample = (Get-Date).AddSeconds(2); $nextPlayers = (Get-Date).AddSeconds(15); $wasBackup = $false
$wait = $listener.GetContextAsync()
$beatFile = Join-Path $here 'alive.txt'; $nextBeat = Get-Date; $errs = @{}
while ($listener.IsListening) {
    if ((Get-Date) -ge $nextBeat) { $nextBeat = (Get-Date).AddSeconds(5); try { [IO.File]::WriteAllText($beatFile, [string]$PID) } catch { } }
    if ($wait.Wait(250)) {
        $ctx = $wait.Result; $wait = $listener.GetContextAsync()
        try { Invoke-Request $ctx } catch { try { $ctx.Response.Abort() } catch { } }
    }
    if (-not $phoneListener) { Start-Phone }
    elseif ($phoneWait.IsCompleted) {
        $ctx = $phoneWait.Result; $phoneWait = $phoneListener.GetContextAsync()
        try { Invoke-Phone $ctx } catch { try { Fail $ctx 400 'Bad request' } catch { try { $ctx.Response.Abort() } catch { } } }
    }
    $n = Get-Date
    try {
        Update-Queue; Update-Public; Update-Newer; Update-Reboot
        if ($n -ge $nextSample)  { Update-Sample; Update-Logs; $nextSample = (Get-Date).AddSeconds(5) }
        if ($n -ge $nextPlayers) { Update-Players; Update-Done; Update-Sizes; Import-Sizes; Update-Watch; Update-Latest; Update-Self; Update-Board; if (($n - $capacity.at).TotalSeconds -ge 55) { Update-Capacity }; Update-Move; Update-Schedule; Update-Rating; $nextPlayers = (Get-Date).AddSeconds(15) }
        $isBackup = @($backupJobs.Values | Where-Object { -not $_.HasExited }).Count -gt 0
        $every = [int]$cfg.backup.everyHours
        if ($every -ne $autoWas) { $autoWas = $every; $nextAuto = $n.AddHours([Math]::Max(1, $every)) }
        if ($every -gt 0 -and $n -ge $nextAuto) { $nextAuto = $n.AddHours($every); if (-not $isBackup -and -not $move.on) { $backupJobs['all'] = Start-Hidden (Join-Path $here 'Panel-Backup.ps1') '-Id all' } }
        if (($n - $backups.at).TotalSeconds -ge 60 -or ($wasBackup -and -not $isBackup)) { Start-Scan; Update-Backups } elseif (Read-Scan) { Update-Backups }
        $wasBackup = $isBackup
    } catch {
        $m = "$($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message)"
        if (-not $errs.ContainsKey($m)) { $errs[$m] = 1; try { Add-Content (Join-Path $here 'panel-errors.log') ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  line ' + $m) } catch { } }
        if ($n -ge $nextPlayers) { $nextPlayers = (Get-Date).AddSeconds(15) }
    }
}
