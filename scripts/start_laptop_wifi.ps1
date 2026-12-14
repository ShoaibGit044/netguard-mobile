# SETUP 2: backend on this laptop, app on the phone (same Wi-Fi or this laptop's hotspot).
# Run in an Administrator PowerShell:
#   .\scripts\start_laptop_wifi.ps1 -Venv .venv      (run in the project folder)
# Options: -Simulate (fake traffic)   -NoAuth (skip the Firebase login check, testing only)   -Iface "<name>"
#          -NoTunnel (no Cloudflare tunnel)
# At start it asks for your NetGuard email and password, so the app can find this laptop.
# While it runs, type: status, local on|off, tunnel on|off, help.
param([string]$Venv = "", [switch]$Simulate, [switch]$NoAuth, [switch]$NoTunnel, [string]$Iface = "", [int]$Port = 8765)
. (Join-Path $PSScriptRoot "common.ps1")
Use-Venv $Venv

if (-not $Simulate) {
    if (-not (Test-Admin)) { Write-Host "Real capture needs an Administrator PowerShell (or use -Simulate)." -ForegroundColor Red; exit 1 }
    if (-not (Test-Npcap)) { Write-Host "Npcap is not installed: https://npcap.com (or use -Simulate)." -ForegroundColor Red; exit 1 }
}

# Let the phone reach the port (once). Needs Administrator; skipped quietly otherwise.
if ((Test-Admin) -and -not (Get-NetFirewallRule -DisplayName "NetGuard $Port" -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName "NetGuard $Port" -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Any | Out-Null
    Write-Host "Firewall rule 'NetGuard $Port' added." -ForegroundColor Green
}

$cliArgs = @("main.py", "--host", "0.0.0.0", "--port", "$Port")
if ($Simulate) { $cliArgs += @("--source", "simulate") } else { $cliArgs += @("--source", "scapy") }
if ($NoAuth)   { $cliArgs += @("--auth", "none") } else { $cliArgs += @("--auth", "google-auth", "--project-id", $ProjectId) }
if ($Iface)    { $cliArgs += @("--iface", $Iface) }
if ($NoTunnel) { $cliArgs += @("--no-tunnel") }

Write-Host "The app finds this laptop by itself after you log in below. QR code fallback: http://localhost:$Port/pair" -ForegroundColor Cyan
Set-Location $Backend
python @cliArgs
