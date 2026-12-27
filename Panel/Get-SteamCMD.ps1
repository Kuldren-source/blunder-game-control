# Downloads Valve's SteamCMD to C:\SteamCMD, from Valve's own address. BGC uses it to install and update servers.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Panel-Common.ps1')
function Say($m) { Add-Content (Join-Path $here 'actions.log') ("{0}  SteamCMD: {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m) }
if (Test-Path $steamCmd) { exit 0 }
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $ProgressPreference = 'SilentlyContinue'
    $dir = Split-Path -Parent $steamCmd; if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null }
    $zip = Join-Path $dir 'steamcmd.zip'
    Invoke-WebRequest 'https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip' -OutFile $zip -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop
    Expand-Archive $zip $dir -Force -ErrorAction Stop; Remove-Item $zip -Force
    # Valve signs it, so check that before anything runs it
    $sig = Get-AuthenticodeSignature $steamCmd
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Valve') { Remove-Item $steamCmd -Force; throw 'the download was not signed by Valve, so it was thrown away' }
    & $steamCmd '+quit' 2>&1 | Out-Null          # the first run updates itself
    Say 'installed'
} catch { Say ('could NOT install: ' + $_.Exception.Message); exit 1 }
