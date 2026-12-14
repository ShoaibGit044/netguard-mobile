#!/data/data/com.termux/files/usr/bin/bash
# SETUP 1: backend and app on the same Android phone (Termux).
#   bash scripts/start_termux.sh            real capture (needs root), falls back to /proc/net
#   bash scripts/start_termux.sh simulate   fake traffic (no root needed) for a quick test
# The app then uses Setup -> "This phone" (127.0.0.1:8765).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/backend"
termux-wake-lock 2>/dev/null || true          # keep running with the screen off
# The app on this phone always uses 127.0.0.1, so no account record and no tunnel are needed.
COMMON="--host 127.0.0.1 --port 8765 --auth google-auth --project-id netguard-a991d --no-qr --account none --no-tunnel"
if [ "${1:-}" = "simulate" ]; then
  exec python main.py $COMMON --source simulate
elif command -v su >/dev/null 2>&1 && su -c true 2>/dev/null; then
  echo "Root found: full packet capture (scapy)."
  exec su -c "cd '$ROOT/backend' && $(command -v python) main.py $COMMON --source scapy"
else
  echo "No root: only traffic totals and connections (/proc/net). Android 10+ may block even that."
  exec python main.py $COMMON --source procnet
fi
