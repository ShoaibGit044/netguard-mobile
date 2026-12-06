# Shared by the Windows start scripts. Not meant to be run on its own.
$ErrorActionPreference = "Stop"
$Root    = Split-Path -Parent $PSScriptRoot
$Backend = Join-Path $Root "backend"
$ProjectId = "netguard-a991d"

function Use-Venv([string]$Venv) {
    # The virtual environment with fastapi, scapy ... (see backend/README or docs/setup_windows.md)
    if ($Venv -and (Test-Path (Join-Path $Venv "Scripts\Activate.ps1"))) {
        & (Join-Path $Venv "Scripts\Activate.ps1")
    } elseif ($Venv) {
        Write-Host "Virtual environment not found: $Venv" -ForegroundColor Yellow
    }
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-Npcap {
    return [bool](Get-Service -Name npcap -ErrorAction SilentlyContinue)
}
