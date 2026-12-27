# For the maintainer: publishes an update with notes. Double-click Publish-Update.bat to use it.
# It checks the changed files for private details, lets you write the notes in Notepad, then commits and pushes.
# GitHub makes the release, with your notes and the download, a minute later.
param([string]$Version, [string[]]$Notes, [switch]$Yes)
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath (Split-Path -Parent $MyInvocation.MyCommand.Path)
$enc = New-Object Text.UTF8Encoding($false)
function Stop-Here($m) { Write-Host ''; Write-Host $m -ForegroundColor Yellow; Write-Host 'Nothing was published.'; exit 1 }

$git = (Get-Command git -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $git -and $env:LOCALAPPDATA) { $git = Get-ChildItem "$env:LOCALAPPDATA\GitHubDesktop\app-*\resources\app\git\cmd\git.exe" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName }
if (-not $git) { Stop-Here 'Git is not installed. Get it from https://git-scm.com and try again.' }
function Invoke-Git { $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'; $o = & $git @args 2>&1 | ForEach-Object { [string]$_ }; $script:code = $LASTEXITCODE; $ErrorActionPreference = $old; $o }

# keep a real name and email out of the public history
[void](Invoke-Git config user.name 'Gdub'); [void](Invoke-Git config user.email 'Kuldren-source@users.noreply.github.com')
[void](Invoke-Git add -A)
$changed = @(Invoke-Git diff --cached --name-only)
if (-not $changed.Count) { Stop-Here 'No files have changed since the last update.' }
Write-Host 'Files in this update:'; $changed | ForEach-Object { Write-Host "  $_" }

# only added lines are checked, so an old, known-safe line never gets in the way
$rules = [ordered]@{
    'an IP address'       = '(?<![\d.])(?!127\.|0\.0\.0\.0|255\.)(?:\d{1,3}\.){3}\d{1,3}(?![\d./])'
    'a Discord webhook'   = 'api/webhooks/\d{5,}'
    'a Discord invite'    = 'discord(?:\.gg|(?:app)?\.com/invite)/\w+'
    'an email address'    = '[\w.+-]+@(?!users\.noreply\.github\.com)[\w-]+\.[A-Za-z]{2,}'
    'a Windows user folder' = '[A-Za-z]:\\+Users\\+\w+'
    'a password or token' = '(?i)(?:password|passwd|secret|token|api_?key)["'']?\s*[:=]\s*["''][^"''$<{\s]{6,}["'']'
}
$bad = @(); $file = ''
foreach ($line in (Invoke-Git diff --cached --unified=0 --no-color)) {
    if ($line -match '^\+\+\+ b/(.+)$') { $file = $Matches[1]; continue }
    if ($line -notmatch '^\+') { continue }
    foreach ($k in $rules.Keys) { $m = [regex]::Match($line, $rules[$k]); if ($m.Success) { $bad += "  ${file}: looks like $k ($($m.Value))" } }
}
# words only you know, one per line (your name, server names). This file never leaves your PC.
if (Test-Path 'private-words.txt') {
    foreach ($w in ([IO.File]::ReadAllLines((Join-Path $PWD 'private-words.txt')) | Where-Object { $_.Trim().Length -gt 2 })) {
        $hit = @(Invoke-Git grep --cached -l -i -F -e $w.Trim()); if ($hit.Count) { $bad += "  $($hit -join ', '): has one of your private words ($($w.Trim()))" }
    }
}
if ($bad.Count) { [void](Invoke-Git reset -q); Write-Host ''; $bad | Select-Object -Unique | ForEach-Object { Write-Host $_ -ForegroundColor Red }; Stop-Here 'Private details found. Take them out and run this again.' }

$log = [IO.File]::ReadAllText((Join-Path $PWD 'CHANGELOG.md'))
$now = [regex]::Match($log, '(?m)^## (\d+)\.(\d+)\.(\d+)')
$next = '{0}.{1}.{2}' -f $now.Groups[1].Value, $now.Groups[2].Value, ([int]$now.Groups[3].Value + 1)
if (-not $Version) { $Version = Read-Host "Version number (Enter for $next)"; if (-not $Version) { $Version = $next } }
if ($Version -notmatch '^\d+\.\d+\.\d+$') { Stop-Here 'A version number looks like 1.0.1.' }
if ($log -match "(?m)^## $([regex]::Escape($Version)) ") { Stop-Here "Version $Version is already out." }
if (-not $Notes) {
    $draft = Join-Path $PWD 'notes-draft.txt'      # stays on this PC
    if (-not (Test-Path $draft)) { [IO.File]::WriteAllText($draft, "# What's new in this version? One note per line. Lines starting with # are left out.`r`n# Save and close Notepad when you're done.`r`n`r`n", $enc) }
    Start-Process notepad.exe -ArgumentList ('"' + $draft + '"') -Wait
    $Notes = @([IO.File]::ReadAllLines($draft) | ForEach-Object { $_.Trim() -replace '^[-*]\s+', '' } | Where-Object { $_ -and $_ -notlike '#*' })
    Write-Host ''; Write-Host "Version $Version"; $Notes | ForEach-Object { Write-Host " - $_" }; Write-Host ''
}
if (-not @($Notes).Count) { Stop-Here 'An update needs at least one note.' }
foreach ($n in $Notes) { foreach ($k in $rules.Keys) { if ($n -match $rules[$k]) { Stop-Here "That note looks like it has $k in it." } } }
if (-not $Yes -and (Read-Host "Publish $Version to GitHub, where anyone can see it? (y/n)") -notmatch '^y') { [void](Invoke-Git reset -q); Stop-Here 'Cancelled.' }

$entry = "## $Version - $(Get-Date -Format 'yyyy-MM-dd')`n`n" + ((@($Notes) | ForEach-Object { "- $_" }) -join "`n") + "`n`n"
[IO.File]::WriteAllText((Join-Path $PWD 'CHANGELOG.md'), $log.Insert($now.Index, $entry), $enc)
$page = Join-Path $PWD 'Panel/about.json'; $a = [IO.File]::ReadAllText($page)
$a = [regex]::Replace($a, '"version": "[^"]*"', '"version": "' + $Version + '"'); $a = [regex]::Replace($a, '"build": "[^"]*"', '"build": "' + (Get-Date -Format 'yyyy.MM.dd') + '"')
[IO.File]::WriteAllText($page, $a, $enc)
[void](Invoke-Git add -A)
$msg = "$Version`n`n" + ((@($Notes) | ForEach-Object { "- $_" }) -join "`n")
$tmp = [IO.Path]::GetTempFileName(); [IO.File]::WriteAllText($tmp, $msg, $enc)
$o = Invoke-Git commit -q -F $tmp; Remove-Item $tmp; if ($code) { Stop-Here ($o -join "`n") }
$o = Invoke-Git push origin HEAD:main
if ($code) { Write-Host ($o -join "`n"); Write-Host "Saved on this PC, but GitHub did not take it. Fix the problem above, then run:  git push origin HEAD:main" -ForegroundColor Yellow; exit 1 }
Write-Host ''; Remove-Item (Join-Path $PWD 'notes-draft.txt') -ErrorAction SilentlyContinue
Write-Host "Version $Version is out. The download shows up on GitHub in about a minute." -ForegroundColor Green
