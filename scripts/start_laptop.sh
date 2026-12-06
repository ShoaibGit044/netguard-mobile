#!/usr/bin/env bash
# Linux laptop. SETUP 2 (phone app):    sudo ./scripts/start_laptop.sh wifi
#               SETUP 3 (browser app):  sudo ./scripts/start_laptop.sh browser
# Add "simulate" as a second word for fake traffic, "noauth" as a third to skip the login check.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-wifi}"; SOURCE="${2:-scapy}"; AUTH="${3:-auth}"
ARGS=(main.py --port 8765 --source "$SOURCE")
if [ "$AUTH" = "noauth" ]; then ARGS+=(--auth none); else ARGS+=(--auth google-auth --project-id netguard-a991d); fi
if [ "$MODE" = "browser" ]; then
  ARGS+=(--host 127.0.0.1 --web-dir "$ROOT/app_claude/build/web")
  echo "Open http://localhost:8765 in Chrome."
else
  ARGS+=(--host 0.0.0.0)
fi
cd "$ROOT/backend"
exec python3 "${ARGS[@]}"
