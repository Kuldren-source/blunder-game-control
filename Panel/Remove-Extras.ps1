# Undoes the optional extras that needed administrator rights: the traffic job, the phone address and its firewall rule.
$ErrorActionPreference = 'SilentlyContinue'
Stop-ScheduledTask 'Blunder Traffic'; Unregister-ScheduledTask 'Blunder Traffic' -Confirm:$false
Remove-Item "$env:ProgramFiles\BlunderPanel" -Recurse -Force
& netsh.exe http delete urlacl url=http://+:8788/ | Out-Null
Remove-NetFirewallRule -DisplayName 'Blunder Control phone', 'Blunder Game Control phone'
$ts = "$env:ProgramFiles\Tailscale\tailscale.exe"; if (Test-Path (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'anywhere.json')) { & $ts funnel --https=443 off | Out-Null }
