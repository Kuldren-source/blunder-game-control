# Installs with Setup.exe the way a person would, checks it, then uninstalls
. (Join-Path $PSScriptRoot 'Common.ps1')
$setup = Join-Path (Split-Path -Parent $PSScriptRoot) 'out\BlunderGameControl-Setup.exe'; $app = "$env:LOCALAPPDATA\Programs\BlunderGameControl"; $games = 'D:\My Game Servers'
Get-BgcProc | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }; Start-Sleep 2
$p = Start-Process $setup -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /TASKS=`"desktopicon,startup`" /GAMES=`"$games`" /LOG=`"$env:TEMP\setup.log`"" -PassThru -Wait
Check 'setup finishes' ($p.ExitCode -eq 0) $p.ExitCode; Check 'app is installed' (Test-Path "$app\Panel\Blunder-Panel.ps1"); Check 'makes the folder you picked' (Test-Path $games); Check 'gets SteamCMD' (Test-Path 'C:\SteamCMD\steamcmd.exe')
$desk = [Environment]::GetFolderPath('Desktop'); $start = [Environment]::GetFolderPath('Startup')
Check 'desktop icon' (Test-Path "$desk\Blunder Game Control.lnk"); Check 'starts with Windows' (Test-Path "$start\Start-Panel.lnk"); Check 'Start menu icon' (Test-Path "$([Environment]::GetFolderPath('Programs'))\Blunder Game Control.lnk")
Check 'shows in Installed apps' ([bool](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' | Where-Object { $_.DisplayName -like 'Blunder Game Control*' }))
Invoke-Item "$start\Start-Panel.lnk"; Check 'opens from its shortcut' (Wait-For { Get-Token } 90)
$h = Api '/api/helpers'; Check 'uses the folder you picked' ($h.root -eq $games) $h.root; Check 'BGC sees start with Windows is on' $h.startup; Check 'backups go there too' ((Api '/api/settings').backup.root -eq "$games\Backups")
$g = $h.games.vein; $r = Api '/api/script' @{ name = 'Vein'; id = 'vein'; app = $g.app; exe = $g.exe; args = $g.args; base = 'D:\Other Drive Folder' }; Check 'one server can go somewhere else' ($r.path -eq 'D:\Other Drive Folder\Start-Vein.bat' -and (Get-Content $r.path -Raw) -match 'D:\\Other Drive Folder\\vein"') "$($r.path) $($r.error)"
$p = Start-Process $setup -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /GAMES="C:\Wrong"' -PassThru -Wait; Check 'installing again keeps your folder' ($p.ExitCode -eq 0 -and (Wait-For { Get-Token } 60) -and (Api '/api/helpers').root -eq $games)
Set-Content "$games\keep.txt" 'mine'; $un = Get-ChildItem "$app\unins*.exe" | Select-Object -First 1
$p = Start-Process $un.FullName -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -PassThru -Wait; Start-Sleep 5
Check 'uninstall stops BGC' (-not (Get-BgcProc).Count); Check 'uninstall removes the app' (-not (Test-Path "$app\Panel\Blunder-Panel.ps1")); Check 'uninstall removes the shortcuts' (-not (Test-Path "$desk\Blunder Game Control.lnk") -and -not (Test-Path "$start\Start-Panel.lnk"))
Check 'uninstall keeps your servers' (Test-Path "$games\keep.txt"); Check 'uninstall keeps settings unless you say so' (Test-Path "$app\Panel\servers.json")
if ($fails) { Get-Content "$env:TEMP\setup.log" -ErrorAction SilentlyContinue | Select-Object -Last 25; Write-Host "$fails failed"; exit 1 }; Write-Host 'All passed'
