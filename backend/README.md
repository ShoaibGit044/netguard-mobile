# NetGuard backend

FastAPI service: captures traffic (scapy, /proc/net fallback, or a simulator) and sends one snapshot per
interval to every signed-in app over `WebSocket /ws`. Message format: `../docs/api_contract.md`.
How to run it for each setup: `../docs/setups.md` (start scripts in `../scripts/`).

    pip install -r requirements.txt
    python main.py --source simulate --auth none          # quick test with fake traffic
    python main.py --list-ifaces                          # network cards scapy can capture
    python -m pytest -q                                   # 79 tests

| File | What it does |
|---|---|
| main.py | command line, FastAPI app: /health, /ws, /pair, /pair.json, optional web app hosting |
| streaming.py | the shared timer: one snapshot per interval to every client; handles app commands |
| snapshot.py | adds packets up into a snapshot (protocols, endpoints in/out, links, recent packets) |
| capture_filter.py | the capture filter (source, destination, protocol) |
| discovery.py, devices.py | endpoint registry, gateway guess, device-type guess |
| netinfo.py, pairing_page.py | the laptop's own addresses and the pairing QR page |
| auth.py | Firebase ID token check (firebase-admin, google-auth, or none) |
| capture/ | scapy, /proc/net and simulator sources |
| tests/ | pytest suite |

Internet access through a tunnel instead of Wi-Fi: `run_tunnel.md`.
