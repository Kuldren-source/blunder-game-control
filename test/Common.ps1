$ErrorActionPreference = 'Continue'; $script:fails = 0
[Console]::OutputEncoding = [Text.Encoding]::UTF8
function Check($name, $ok, $more = '') { if ($ok) { Write-Host "PASS  $name" } else { $script:fails++; Write-Host "FAIL  $name  $more" } }
function Wait-For([scriptblock]$what, [int]$sec) { $until = (Get-Date).AddSeconds($sec); while ((Get-Date) -lt $until) { try { $r = & $what; if ($r) { return $r } } catch { }; Start-Sleep -Milliseconds 700 }; $null }
$base = 'http://localhost:8787'
function Get-Token { $h = (Invoke-WebRequest "$base/" -UseBasicParsing -TimeoutSec 20).Content; $m = [regex]::Match($h, "TOKEN='([0-9a-f]{32})'"); if (-not $m.Success) { throw 'no token' }; $script:tok = $m.Groups[1].Value; $script:page = $h; $tok }
function Get-Status { Invoke-RestMethod "$base/api/status" -TimeoutSec 20 }
function Api($path, $body) {
    $h = @{ 'X-Panel' = $tok }
    try { if ($null -eq $body) { Invoke-RestMethod "$base$path" -Headers $h -TimeoutSec 40 } else { if ($body -isnot [string]) { $body = ConvertTo-Json $body -Depth 9 }; Invoke-RestMethod "$base$path" -Method Post -Headers $h -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 40 } }
    catch { $t = [string]$_.ErrorDetails.Message; if (-not $t) { try { $t = (New-Object IO.StreamReader($_.Exception.Response.GetResponseStream())).ReadToEnd() } catch { } }; [pscustomobject]@{ error = "$($_.Exception.Message) $t" } }
}
function Install-Copy($root) {
    if (Test-Path $root) { Remove-Item $root -Recurse -Force }
    New-Item -ItemType Directory $root | Out-Null; $src = Split-Path -Parent $PSScriptRoot
    Copy-Item "$src\Panel" $root -Recurse; Copy-Item "$src\*.bat" $root
}
function Start-Bgc($root) { Start-Process powershell.exe -WindowStyle Hidden -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $root + '\Panel\Blunder-Panel.ps1"') }
function Get-BgcProc { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*Blunder-Panel.ps1*' }) }
function Show-Logs($root) { foreach ($f in 'actions.log', 'panel-errors.log', 'traffic-error.txt') { if (Test-Path "$root\Panel\$f") { Write-Host "--- $f"; Get-Content "$root\Panel\$f" | Select-Object -Last 40 | ForEach-Object { Write-Host "  $_" } } } }
