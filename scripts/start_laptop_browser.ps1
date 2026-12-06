# SETUP 3: backend and app both on this laptop; the app runs in Chrome.
# Build the web app once (in app_claude):  flutter build web
# Then, in an Administrator PowerShell:
#   .\scripts\start_laptop_browser.ps1 -Venv E:\mobileapplicationdevelopment\venv
# Options: -Simulate   -NoAuth   -Iface "<name>"
param([string]$Venv = "", [switch]$Simulate, [switch]$NoAuth, [string]$Iface = "", [int]$Port = 8765)
. (Join-Path $PSScriptRoot "common.ps1")
Use-Venv $Venv

$WebDir = Join-Path $Root "app_claude\build\web"
if (-not (Test-Path (Join-Path $WebDir "index.html"))) {
    Write-Host "No web build found. In app_claude run: flutter build web" -ForegroundColor Red; exit 1
}
if (-not $Simulate -and -not (Test-Admin)) { Write-Host "Real capture needs an Administrator PowerShell (or use -Simulate)." -ForegroundColor Red; exit 1 }

# 127.0.0.1: nothing outside this laptop can connect.
$cliArgs = @("main.py", "--host", "127.0.0.1", "--port", "$Port", "--web-dir", $WebDir)
if ($Simulate) { $cliArgs += @("--source", "simulate") } else { $cliArgs += @("--source", "scapy") }
if ($NoAuth)   { $cliArgs += @("--auth", "none") } else { $cliArgs += @("--auth", "google-auth", "--project-id", $ProjectId) }
if ($Iface)    { $cliArgs += @("--iface", $Iface) }

# Open Chrome a moment after the server starts. Use "localhost" (Firebase allows it for login).
Start-Job -ScriptBlock { param($p) Start-Sleep 3; Start-Process "http://localhost:$p" } -ArgumentList $Port | Out-Null
Set-Location $Backend
python @cliArgs
