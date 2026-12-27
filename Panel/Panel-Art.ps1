# Downloads each game's own store picture from Steam into the art folder, for the panel only.
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'Panel-Common.ps1')
$cfg  = Read-Settings (Join-Path $here 'servers.json')
$dir  = Join-Path $here 'art'
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'
foreach ($s in $cfg.servers) {
    $app = [int]$s.steamApp; $file = Join-Path $dir ($s.id + '.jpg')
    if ($app -le 0 -or (Test-Path $file)) { continue }
    try {
        $r = Invoke-RestMethod "https://store.steampowered.com/api/appdetails?appids=$app&filters=basic" -TimeoutSec 20
        $u = [Uri]$r."$app".data.header_image
        if ($u.Scheme -eq 'https' -and $u.Host -match '(^|\.)(steamstatic\.com|akamaihd\.net|steampowered\.com)$') {
            Invoke-WebRequest $u -OutFile "$file.tmp" -UseBasicParsing -TimeoutSec 30
            Move-Item "$file.tmp" $file -Force
        }
    } catch { }
}
