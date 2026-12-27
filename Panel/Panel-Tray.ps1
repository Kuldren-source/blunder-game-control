# System tray icon for Blunder Game Control. Keeps the panel running, and opens its window.
# Closing the window leaves everything running here, unless that is turned off in the panel (cogwheel, App).
param([switch]$Open)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$made = $false
$once = New-Object Threading.Mutex($true, 'BlunderControlTray', [ref]$made)
$bell = New-Object Threading.EventWaitHandle($false, 'AutoReset', 'BlunderControlOpen')
if (-not $made) { if ($Open) { [void]$bell.Set() }; exit 0 }      # already in the tray: ask that one to open the window

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Blunder -Name Win -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h); [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n); [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);'
function Get-Cfg { try { [IO.File]::ReadAllText((Join-Path $here 'servers.json')) | ConvertFrom-Json } catch { $null } }
$port = 8787; $c = Get-Cfg; if ($c -and $c.port) { $port = $c.port }
$url = "http://localhost:$port"
$view = Join-Path $env:LOCALAPPDATA 'BlunderControl\window'      # the window's own browser profile

function Get-PanelProc { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*Blunder-Panel.ps1*' }) }
function Start-Panel { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $here 'Blunder-Panel.ps1') + '"') }
function Stop-Panel { Get-PanelProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }
function Test-Panel { try { $t = New-Object Net.Sockets.TcpClient; $ok = $t.ConnectAsync('localhost', $port).Wait(1500); $t.Close(); $ok } catch { $false } }
function Get-Window { Get-Process -Name msedge -ErrorAction SilentlyContinue | Where-Object { $script:mine -and $_.Id -eq $script:mine -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1 }
function Find-Mine {
    # Edge's main process for our own profile is the one without a --type
    $p = Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" | Where-Object { $_.CommandLine -like '*BlunderControl\window*' -and $_.CommandLine -notlike '*--type=*' } | Select-Object -First 1
    if ($p) { [int]$p.ProcessId } else { 0 }
}
$mine = 0; $wasOpen = $false; $opening = [DateTime]::MinValue; $told = $false
function Open-Window {
    if (-not $script:mine) { $script:mine = Find-Mine }
    $w = Get-Window
    if ($w) { if ([Blunder.Win]::IsIconic($w.MainWindowHandle)) { [void][Blunder.Win]::ShowWindow($w.MainWindowHandle, 9) }; [void][Blunder.Win]::SetForegroundWindow($w.MainWindowHandle); return }
    if (-not (Test-Panel)) { if (-not @(Get-PanelProc).Count) { Start-Panel }; $until = (Get-Date).AddSeconds(20); while (-not (Test-Panel) -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 300 } }
    $edge = $null
    foreach ($h in 'HKLM:', 'HKCU:') { if (-not $edge) { $edge = (Get-ItemProperty "$h\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\msedge.exe" -ErrorAction SilentlyContinue).'(default)' } }
    if ($edge -and (Test-Path $edge)) { Start-Process $edge -ArgumentList "--app=$url --window-size=1300,1000 --no-first-run --no-default-browser-check --disable-background-mode --user-data-dir=`"$view`""; $script:opening = Get-Date; $script:mine = 0 }
    else { Start-Process $url }
}

$icon = New-Object Windows.Forms.NotifyIcon
$icon.Icon = New-Object Drawing.Icon((Join-Path $here 'panel.ico'), 16, 16)
$icon.Text = 'Blunder Game Control'
$menu = New-Object Windows.Forms.ContextMenuStrip
$bold = $menu.Items.Add('Open Blunder Game Control'); $bold.Font = New-Object Drawing.Font($bold.Font, [Drawing.FontStyle]::Bold); $bold.add_Click({ Open-Window })
[void]$menu.Items.Add('-')
$menu.Items.Add('Restart BGC').add_Click({ Stop-Panel; Start-Sleep -Milliseconds 500; Start-Panel })
$menu.Items.Add('Quit (games keep running)').add_Click({ Close-All })
$icon.ContextMenuStrip = $menu
$icon.add_MouseClick({ if ($_.Button -eq 'Left') { Open-Window } })
$icon.Visible = $true

function Close-All {
    $timer.Stop(); $w = Get-Window; if ($w) { [void]$w.CloseMainWindow() }
    Stop-Panel; $icon.Visible = $false; $icon.Dispose(); [Windows.Forms.Application]::Exit()
}
$beat = 0; $me = $MyInvocation.MyCommand.Path; $meAt = (Get-Item $me).LastWriteTimeUtc
$timer = New-Object Windows.Forms.Timer; $timer.Interval = 1000
$timer.add_Tick({
    try {
        if ($bell.WaitOne(0)) { Open-Window }
        $script:beat++
        if (-not $script:mine -and ((Get-Date) - $script:opening).TotalSeconds -lt 20 -and $script:beat % 2 -eq 0) { $script:mine = Find-Mine }
        $isOpen = [bool](Get-Window)
        if ($script:wasOpen -and -not $isOpen) {
            $script:mine = 0; $c = Get-Cfg
            if ($c -and $c.PSObject.Properties['closeToTray'] -and -not $c.closeToTray) { Close-All; return }
            if (-not $script:told) { $script:told = $true; $icon.ShowBalloonTip(4000, 'Still running', 'Blunder Game Control is in the system tray. Click the icon to open it again.', 'Info') }
        }
        $script:wasOpen = $isOpen
        # a newer tray script was put in place: hand over to it
        if ($script:beat % 20 -eq 0 -and (Get-Item $me).LastWriteTimeUtc -ne $meAt -and ((Get-Date).ToUniversalTime() - (Get-Item $me).LastWriteTimeUtc).TotalSeconds -gt 30) {
            $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($me, [ref]$null, [ref]$e)
            if (-not @($e).Count) { $icon.Visible = $false; $icon.Dispose(); $once.ReleaseMutex(); $once.Dispose(); Start-Process powershell.exe -WindowStyle Hidden -ArgumentList ('-NoProfile -STA -ExecutionPolicy Bypass -File "' + $me + '"'); [Windows.Forms.Application]::Exit(); return }
        }
        # a frozen panel stops writing alive.txt: close it so the next check starts a fresh one
        if ($script:beat % 15 -eq 0) {
            $af = Join-Path $here 'alive.txt'; $pp = @(Get-PanelProc)
            if ($pp.Count -and (Test-Path $af) -and ((Get-Date) - (Get-Item $af).LastWriteTime).TotalSeconds -gt 60 -and @($pp | Where-Object { ((Get-Date) - $_.CreationDate).TotalSeconds -gt 90 }).Count) {
                try { Add-Content (Join-Path $here 'panel-errors.log') ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  BGC froze and was restarted') } catch { }
                Stop-Panel; Start-Sleep -Milliseconds 500; Start-Panel
            }
        }
        # bring the panel back if it ever stops
        if ($script:beat % 30 -eq 0 -and -not (Test-Panel) -and -not @(Get-PanelProc).Count) { Start-Panel }
    } catch { }
})
if (-not (Test-Panel) -and -not @(Get-PanelProc).Count) { Start-Panel }
$timer.Start()
if ($Open) { Open-Window }
[Windows.Forms.Application]::Run()
try { $once.ReleaseMutex() } catch { }
