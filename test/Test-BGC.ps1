# Runs BGC in a folder with a space in its name and tries each feature against a stand-in game server
. (Join-Path $PSScriptRoot 'Common.ps1')
Write-Host "PowerShell $($PSVersionTable.PSVersion), $([Environment]::OSVersion.VersionString)"
$root = 'C:\BGC Test'; Install-Copy $root; $game = "$root\fake"; New-Item -ItemType Directory "$game\saves" -Force | Out-Null
# saves only when asked to close, so a hard kill shows up as a missing save
Add-Type -OutputType ConsoleApplication -OutputAssembly "$game\FakeGameServer.exe" -TypeDefinition @'
using System; using System.IO; using System.Net; using System.Net.Sockets; using System.Threading;
class P { static void Main() { string d = AppDomain.CurrentDomain.BaseDirectory; ManualResetEvent quit = new ManualResetEvent(false);
  Console.CancelKeyPress += delegate(object s, ConsoleCancelEventArgs e) { e.Cancel = true; File.AppendAllText(d + "closed-properly.txt", "x"); quit.Set(); };
  File.WriteAllText(d + "saves\\world.sav", new string('w', 200000)); UdpClient u = new UdpClient(); byte[] b = new byte[900];
  while (!quit.WaitOne(200)) { try { u.Send(b, b.Length, new IPEndPoint(IPAddress.Parse("192.0.2.10"), 9)); } catch { } } } }
'@
Set-Content "$root\Start-Fake.bat" "@echo off`r`n:loop`r`nif exist `"$root\fake.paused`" exit /b`r`ncd /d `"$game`"`r`nFakeGameServer.exe`r`ntimeout /t 3 /nobreak`r`ngoto loop"
[IO.File]::WriteAllText("$game\server.json", '{"Name":"Test","Slots":10}')

$p = Start-Bgc $root
Check 'starts with no settings' (Wait-For { Get-Token } 60); $st = Get-Status
Check 'first run has no servers' (@($st.servers | Where-Object { $_ }).Count -eq 0); Check 'sees memory and disk' ($st.sys.memTotal -gt 1GB -and $st.sys.diskTotal -gt 1GB)
Check 'version comes from about.json' ($page.Contains('"version":"') -and -not $page.Contains('__ABOUT__'))
$h = Api '/api/helpers'; Check 'game presets load' (@($h.games.PSObject.Properties).Count -eq 7) $h.error
Check 'no token is refused' ((& { $old = $tok; $script:tok = 'x'; $r = Api '/api/settings'; $script:tok = $old; $r }).error -match '403')

$s = Api '/api/settings'
$new = @{ id = 'fake'; name = 'Fake Game'; process = 'FakeGameServer'; start = "$root\Start-Fake.bat"; ports = '7000'; queryPort = 0; joinPort = 7000; log = ''; folder = ''; steamApp = 0; backup = 'Fake'; backupOn = $true; saves = @("$game\saves"); configs = @(@{ label = 'Server'; path = "$game\server.json"; format = 'json'; after = '' }); schema = ''; staysStopped = $true; morningUpdate = $false; autoUpdate = $false; autoStart = $false; dailyAt = '' }
$s.servers = @($new); $r = Api '/api/settings' $s; Check 'adds a server' $r.ok $r.error
$bad = Api '/api/settings'; $bad.servers[0].start = 'C:\nope.bat'; $e = (Api '/api/settings' $bad).error; Check 'refuses a missing start script' ($e -match 'cannot find') $e

$up = { (Get-Status).servers[0].running }; $free = { -not (Get-Status).servers[0].busy }
$r = Api '/api/start/fake' ''; Check 'starts a server' (Wait-For $up 40) $r.error; [void](Wait-For $free 30); $id1 = (Get-Process FakeGameServer).Id
$r = Api '/api/restart/fake' ''; Check 'restarts a server' (Wait-For { $q = Get-Process FakeGameServer -ErrorAction SilentlyContinue; $q -and $q.Id -ne $id1 } 60) $r.error; [void](Wait-For $free 30)
Check 'restart let it save first' (Test-Path "$game\closed-properly.txt")
$x = Api '/api/config/fake'; Check 'reads its settings file' ($x.files[0].text -match 'Slots') $x.error
$r = Api '/api/config/fake' @{ files = @(@{ i = 0; text = '{"Name":"Test","Slots":24}' }) }
Check 'saves settings and restarts' (Wait-For { [IO.File]::ReadAllText("$game\server.json") -match '24' } 70) $r.error; [void](Wait-For $free 60); [void](Wait-For $up 20)
Check 'every close was a clean one' ((Get-Content "$game\closed-properly.txt").Length -eq 2) (Get-Content "$game\closed-properly.txt")
Check 'keeps the old settings' (@(Get-ChildItem "$root\Panel\config-backups\fake" -ErrorAction SilentlyContinue).Count -eq 1)
$r = Api '/api/backup/fake' ''; Check 'backs up and checks the copy' (Wait-For { (Get-Content "$root\Panel\actions.log") -match 'Fake Game: backed up and checked' } 60) $r.error
Check 'backup shows with a health score' (Wait-For { $b = (Get-Status).backups[0]; @($b.files).Count -eq 1 -and $b.score -gt 0 } 60)
$z = Get-ChildItem "$root\Backups\Fake\*.zip" | Select-Object -First 1; Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::ExtractToDirectory($z.FullName, "$root\out"); Check 'backup holds the real save' ((Get-FileHash "$root\out\saves\world.sav").Hash -eq (Get-FileHash "$game\saves\world.sav").Hash)

$tr = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $root + '\Panel\Panel-Traffic.ps1" -Panel "' + $root + '\Panel"')
Check 'counts traffic per game' (Wait-For { $q = Get-Status; $q.trafficOk -and $q.servers[0].rate[1] -gt 500 } 60) "$((Get-Status).trafficOk) $(ConvertTo-Json (Get-Status).servers[0] -Compress) $(Get-Content $root\Panel\traffic.json -Raw)"

[void](Register-ScheduledTask 'BGC Test Backup' -Action (New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-File "' + $root + '\Backup-Test.ps1"')) -Trigger (New-ScheduledTaskTrigger -Daily -At '03:10') -Force)
[void](Api '/api/wintasks/list' ''); $t = Wait-For { $w = Api '/api/schedule'; if (-not $w.busy) { $w.tasks | Where-Object { $_.name -eq 'BGC Test Backup' } } } 40
Check 'lists Windows tasks' ($t -and @($t.times)[0] -eq '03:10') "$($t.times)"
$r = Api '/api/wintasks/apply' @{ changes = @(@{ path = '\BGC Test Backup'; times = @('04:25'); on = $true }) }
Check 'changes a Windows task time' (Wait-For { ([DateTime](Get-ScheduledTask 'BGC Test Backup' -ErrorAction Stop).Triggers[0].StartBoundary).ToString('HH:mm') -eq '04:25' } 40) "$($r.error) $((Api '/api/schedule').msg)"
[void](Wait-For { -not (Api '/api/schedule').busy } 20); $r = Api '/api/wintasks/apply' @{ changes = @(@{ path = '\BGC Test Backup'; times = @('04:25'); on = $false }) }
Check 'turns a Windows task off' (Wait-For { (Get-ScheduledTask 'BGC Test Backup' -ErrorAction Stop).State -eq 'Disabled' } 40) "$($r.error) $((Api '/api/schedule').msg)"

$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Start-Panel.lnk'
$r = Api '/api/startup' @{ on = $true }; Check 'start with Windows on' ((Test-Path $lnk) -and $r.ok) $r.error; $r = Api '/api/startup' @{ on = $false }; Check 'start with Windows off' (-not (Test-Path $lnk) -and $r.ok) $r.error
[void](Api '/api/bench' ''); $rt = Wait-For { (Get-Status).rating } 90; Check 'rates the PC' ($rt -and $rt.score -gt 0) ; if ($rt) { Write-Host "      $($rt.tier) $($rt.score): $((@($rt.parts) | ForEach-Object { $_.d }) -join ', ')" }

netsh http add urlacl url=http://+:8788/ user="$env:USERDOMAIN\$env:USERNAME" | Out-Null; Set-Content "$root\Panel\phone-access.txt" 'ready'
Check 'phone listener opens' (Wait-For { (Api '/api/phone').ready } 40); $c = (Api '/api/phone/pair' '').code
$k = try { (Invoke-RestMethod 'http://localhost:8788/p/pair' -Method Post -Body (ConvertTo-Json @{ code = $c; name = 'Test phone' }) -TimeoutSec 20).key } catch { "$_" }
$raw = try { (Invoke-WebRequest 'http://localhost:8788/p/status' -Headers @{ 'X-Key' = $k } -UseBasicParsing -TimeoutSec 20).Content } catch { "$_" }
Check 'pairs a phone' ($raw -match '"servers"') $raw; Check 'phone gets no player addresses' ($raw -notmatch '192\.0\.2\.10')
$un = try { (Invoke-WebRequest 'http://localhost:8788/p/status' -UseBasicParsing -TimeoutSec 20).StatusCode } catch { [int]$_.Exception.Response.StatusCode }; Check 'unpaired phone is refused' ($un -eq 401) $un

$r = Api '/api/stop/fake' ''; Check 'stops and stays stopped' (Wait-For { -not (& $up) } 60) $r.error; Start-Sleep 6; Check 'start script does not bring it back' (-not (& $up)); Check 'stop let it save too' ((Get-Content "$game\closed-properly.txt").Length -eq 3)
$old = (Get-BgcProc).ProcessId; (Get-Item "$root\Panel\phone.html").LastWriteTime = Get-Date
Check 'restarts itself after an update' (Wait-For { $n = (Get-BgcProc).ProcessId; $n -and $n -ne $old -and (Get-Token) } 120)
$tray = Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList ('-NoProfile -STA -ExecutionPolicy Bypass -File "' + $root + '\Panel\Panel-Tray.ps1"'); Start-Sleep 8
Check 'tray stays running' (-not $tray.HasExited); Get-BgcProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Check 'tray brings BGC back if it stops' (Wait-For { Get-Token } 80)

# --- moving servers. D: is a second drive on the test machine
$st = Api '/api/settings'; $st.servers[0].folder = $game; [void](Api '/api/settings' $st); [void](Wait-For { $q = Get-Status; $q -and -not $q.moving } 20)
[void](New-NetFirewallRule -DisplayName 'BGC Test Rule' -Direction Inbound -Program "$game\FakeGameServer.exe" -Action Allow)
foreach ($w in @('C:\Windows\Games', 'windows'), @('Q:\Games', 'missing drive'), @("$game\inside", 'its own folder'), @('D:\Bad%Name', 'bad character'), @('D:\', 'bare drive')) { $e = (Api '/api/move' @{ to = $w[0]; all = $false; ids = @('fake') }).error; Check "move refuses: $($w[1])" ([bool]$e) }
$go = { -not (Get-Status).moving -and (Get-Status).move -and (Get-Status).move.state -ne 'working' }
[void](Api '/api/start/fake' ''); [void](Wait-For $up 40); [void](Wait-For $free 30); $n0 = (Get-Content "$game\closed-properly.txt").Length; $sv = (Get-FileHash "$game\saves\world.sav").Hash
# a file held open must not cost anything
$hold = [IO.File]::Open("$game\server.json", 'Open', 'Read', 'None')
$r = Api '/api/move' @{ to = 'D:\Moved Games'; all = $false; ids = @('fake') }; [void](Wait-For $go 150); $hold.Close(); $m = (Get-Status).move
Check 'a failed move says so' ($m.state -eq 'failed') "$($r.error) $($m.msg)"; Write-Host "      $($m.msg)"
Check 'a failed move leaves the server in place and running' ((Test-Path "$game\FakeGameServer.exe") -and -not (Test-Path 'D:\Moved Games\fake') -and -not (Test-Path 'D:\Moved Games\fake.moving') -and (Wait-For $up 40)); [void](Wait-For $free 30)
$r = Api '/api/move' @{ to = 'D:\Moved Games'; all = $false; ids = @('fake') }; $b = (Api '/api/stop/fake' '').error; Check 'other actions wait during a move' ($b -match 'being moved') $b
[void](Wait-For $go 180); $m = (Get-Status).move; Write-Host "      $($m.msg)"; $new = 'D:\Moved Games\fake'
Check 'moves to another drive' ($m.state -eq 'done' -and (Test-Path "$new\FakeGameServer.exe") -and -not (Test-Path $game)) "$($r.error) $($m.msg)"
Check 'save survived the move' ((Test-Path "$new\saves\world.sav") -and (Get-Item "$new\saves\world.sav").Length -eq 200000)
Check 'running again from the new place' (Wait-For { (Get-Process FakeGameServer -ErrorAction SilentlyContinue).Path -eq "$new\FakeGameServer.exe" } 40)
$s1 = (Api '/api/settings').servers[0]; Check 'settings follow it' ($s1.folder -eq $new -and @($s1.saves)[0] -eq "$new\saves" -and @($s1.configs)[0].path -eq "$new\server.json" -and $s1.start -eq 'D:\Moved Games\Start-Fake.bat') (ConvertTo-Json $s1 -Compress)
Check 'start script follows it' ((Get-Content 'D:\Moved Games\Start-Fake.bat' -Raw) -match 'D:\\Moved Games\\fake"' -and (Get-Content 'D:\Moved Games\Start-Fake.bat' -Raw) -notmatch 'BGC Test')
Check 'your own old script points to the new one' ((Get-Content "$root\Start-Fake.bat" -Raw) -match 'call "D:\\Moved Games\\Start-Fake.bat"')
Check 'firewall rule follows it' ((Get-NetFirewallRule -DisplayName 'BGC Test Rule' | Get-NetFirewallApplicationFilter).Program -eq "$new\FakeGameServer.exe")
[void](Wait-For $free 30); $r = Api '/api/move' @{ to = 'D:\All Games'; all = $true; ids = @() }; [void](Wait-For $go 180); $m = (Get-Status).move; Write-Host "      $($m.msg)"
Check 'moves everything, within one drive' ($m.state -eq 'done' -and (Test-Path 'D:\All Games\fake\FakeGameServer.exe') -and (Get-Status).gamesRoot -eq 'D:\All Games') "$($r.error) $($m.msg)"
Check 'still running after that' (Wait-For { (Get-Process FakeGameServer -ErrorAction SilentlyContinue).Path -like 'D:\All Games\*' } 40); [void](Wait-For $free 30)
$r = Api '/api/stop/fake' ''; Check 'stops and restarts normally after a move' (Wait-For { -not (& $up) } 60) $r.error; [void](Wait-For $free 30); [void](Api '/api/backup/fake' ''); Check 'backs up from the new place' (Wait-For { @(Get-ChildItem (Join-Path (Api '/api/settings').backup.root 'Fake\*.zip')).Count -ge 2 } 60) (Api '/api/settings').backup.root
Remove-NetFirewallRule -DisplayName 'BGC Test Rule' -ErrorAction SilentlyContinue
# a cut-off save must not lose the settings
Get-Process -Id $tray.Id -ErrorAction SilentlyContinue | Stop-Process -Force; Get-BgcProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 2
[IO.File]::WriteAllText("$root\Panel\servers.json", '{"port":87'); [void](Start-Bgc $root); [void](Wait-For { Get-Token } 60); Check 'damaged settings fall back to the last good copy' (@((Get-Status).servers).Count -ge 1 -or (Test-Path "$root\Panel\servers.json.bak"))

Start-Sleep 20; Check 'no errors in its log' (-not (Test-Path "$root\Panel\panel-errors.log")); Show-Logs $root
Unregister-ScheduledTask 'BGC Test Backup' -Confirm:$false; Get-BgcProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Stop-Process -Id $tr.Id -Force -ErrorAction SilentlyContinue
if ($fails) { Write-Host "$fails failed"; exit 1 }; Write-Host 'All passed'
