# SETUP 3: backend and app both on this laptop; the app runs in Chrome.
# Build the web app once (in app):  flutter build web
# Then, in an Administrator PowerShell:
#   .\scripts\start_laptop_browser.ps1 -Venv .venv      (run in the project folder)
# Options: -Simulate   -NoAuth   -Iface "<name>"   -NoTunnel
# At start it asks for your NetGuard email and password. Type help for the switches.
param([string]$Venv = "", [switch]$Simulate, [switch]$NoAuth, [switch]$NoTunnel, [string]$Iface = "", [int]$Port = 8765)
. (Join-Path $PSScriptRoot "common.ps1")
Use-Venv $Venv

$WebDir = Join-Path $Root "app\build\web"
if (-not (Test-Path (Join-Path $WebDir "index.html"))) {
    Write-Host "No web build found. In app run: flutter build web" -ForegroundColor Red; exit 1
}
if (-not $Simulate -and -not (Test-Admin)) { Write-Host "Real capture needs an Administrator PowerShell (or use -Simulate)." -ForegroundColor Red; exit 1 }

# 127.0.0.1: nothing outside this laptop can connect.
$cliArgs = @("main.py", "--host", "127.0.0.1", "--port", "$Port", "--web-dir", $WebDir)
if ($Simulate) { $cliArgs += @("--source", "simulate") } else { $cliArgs += @("--source", "scapy") }
if ($NoAuth)   { $cliArgs += @("--auth", "none") } else { $cliArgs += @("--auth", "google-auth", "--project-id", $ProjectId) }
if ($Iface)    { $cliArgs += @("--iface", $Iface) }
if ($NoTunnel) { $cliArgs += @("--no-tunnel") }

# Open Chrome once the server answers (after you have logged in below). Use "localhost":
# Firebase allows it for login. Gives up after 5 minutes.
Start-Job -ScriptBlock {
    param($p)
    for ($i = 0; $i -lt 150; $i++) {
        try { Invoke-WebRequest "http://127.0.0.1:$p/pair.json" -UseBasicParsing -TimeoutSec 2 | Out-Null; Start-Process "http://localhost:$p"; return } catch { Start-Sleep 2 }
    }
} -ArgumentList $Port | Out-Null
Set-Location $Backend
python @cliArgs
