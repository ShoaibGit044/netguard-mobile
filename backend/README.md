# NetGuard backend

FastAPI service: captures traffic (scapy, /proc/net fallback, or a simulator) and sends one snapshot per
interval to every signed-in app over `WebSocket /ws`. Message format: `../docs/api_contract.md`.
How to run it for each setup: `../docs/setups.md` (start scripts in `../scripts/`).

    pip install -r requirements.txt
    python main.py --auth none                            # real traffic of this computer (needs Npcap)
    python main.py --source simulate --auth none          # fake traffic, for tests only
    python main.py --list-ifaces                          # network cards scapy can capture
    python main.py --ids off                              # without intrusion detection
    python -m pytest -q                                   # 177 tests (3 more run only in the emulators)

Login and tunnel (version 2.3, `../docs/backend_discovery.md`): the backend asks for the NetGuard email and
password at start and saves where it can be reached under that account. `--account none` skips the login
(the default with `--auth none`), `--no-tunnel` keeps the Cloudflare tunnel off. While it runs, type
`status`, `local on|off`, `tunnel on|off` or `help`.

Optional IDS engines (the backend works without them, with built-in fallbacks):

    pip install -r requirements-ids.txt                   # yara-x, scikit-learn, pyod

IDS flags: `--ids on|off` (default on), `--ids-model auto|pyod|sklearn|zscore`, `--rules-dir <folder with
.yar files>` (default `rules/`), `--ids-warmup <intervals>` (default 60). The start-up message prints the
engines in use, and `/health` shows them under `ids_capabilities`.

| File | What it does |
|---|---|
| main.py | command line, FastAPI app: /health, /ws, /pair, /pair.json, optional web app hosting |
| streaming.py | the shared timer: one snapshot per interval to every client; handles app commands |
| snapshot.py | adds packets up into a snapshot (protocols, endpoints in/out, links, recent packets) |
| capture_filter.py | the capture filter (source, destination, protocol) |
| discovery.py, devices.py | endpoint registry, gateway guess, device-type guess ("This computer" for the laptop's own IPs) |
| netinfo.py, pairing_page.py | the laptop's own addresses and the pairing QR page |
| auth.py | Firebase ID token check (firebase-admin, google-auth, or none); OwnerOnlyVerifier lets only the logged-in account connect |
| cloud_account.py | logs the backend in with email + password, or creates a new account (Firebase REST), and writes/deletes Firestore documents as that user |
| presence.py | the backend's record in `users/{uid}/backends`, the 30 s heartbeat, the Local network and Tunnel switches, the terminal commands |
| tunnel.py | starts and stops the Cloudflare quick tunnel and reads its address |
| capture/ | scapy, /proc/net and simulator sources; switcher.py swaps real and fake traffic when the app asks (`set_source`); the simulator also makes the fake attacks (`simulate_attack`) |
| ids/\_\_init\_\_.py | IdsEngine: owns the three layers and the last 100 alerts, builds the snapshot's `ids` object |
| ids/rules_engine.py | layer 1: header rules with sliding windows, cooldown and bounded memory |
| ids/signature_scanner.py | layer 2: payload signatures (yara-x / yara / re), queue, rate limit, one worker thread |
| ids/anomaly.py | layer 3: anomaly score per interval (PyOD / scikit-learn / z-score), fitted on a worker thread |
| rules/default_signatures.json | the built-in signatures (EICAR stored as split hex); put extra `.yar` files next to it |
| tests/ | pytest suite |

Internet access through a tunnel instead of Wi-Fi: `run_tunnel.md` (the tunnel now starts by itself).
