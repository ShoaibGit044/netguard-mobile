# Workbook 2 — The Backend (Python · FastAPI · scapy)

NetGuard backend · `backend/` · ~1,400 lines · Python 3.11+ (tested on 3.14.2)

The backend has one job: **watch the network card, add the packets up, and every interval send one
JSON "snapshot" to every signed-in app.** This workbook follows a packet from the wire to the
WebSocket.

---

## Part 0 — The file map

| File | Lines | Role |
|---|---|---|
| `main.py` | 451 | command line, login and sign-up (2.3), builds the FastAPI app: `/health`, `/ws`, `/pair`, `/pair.json`, static web hosting |
| `config.py` | 27 | `Config` dataclass, limits (interval 0.5–10 s, protocol version 1), IDS options |
| `models.py` | 44 | `PacketEvent` (one observed packet, now with `payload` for the IDS only) and `ArpEvent` |
| `capture/scapy_capture.py` | 144 | real capture (Npcap on Windows, root on Linux/Termux); also ARP packets and payloads for the IDS |
| `capture/proc_net_capture.py` | 133 | no-root fallback: reads `/proc/net/*` (Linux/Android) |
| `capture/simulator.py` | 144 | fake but realistic traffic (`--source simulate`) and the fake attacks for the IDS demo |
| `protocols.py` | 32 | ports → TCP/UDP/DNS/HTTP/HTTPS/ICMP/OTHER, Wireshark-style *Info* text |
| `capture_filter.py` | 75 | src / dst / proto filter (exact, prefix, `*`, CIDR) |
| `discovery.py` | 127 | `EndpointRegistry`: every IP seen, running totals, gateway guess |
| `devices.py` | 61 | device-type guess (router, dns, server, virtual, raspberry-pi, iot, phone, device) |
| `snapshot.py` | 176 | `SnapshotBuilder`: adds packets of one interval into one JSON snapshot |
| `streaming.py` | 187 | `StreamHub`: the timer, broadcasts, handles app commands (also the IDS ones) |
| `auth.py` | 120 | Firebase ID-token check: `firebase-admin`, `google-auth` or `none`; `OwnerOnlyVerifier` (2.3) |
| `cloud_account.py` | 235 | 2.3: email + password login or sign-up (Firebase REST), token refresh, Firestore writes as that user |
| `presence.py` | 289 | 2.3: the backend's Firestore record, heartbeat, Local network / Tunnel switches, terminal commands |
| `tunnel.py` | 136 | 2.3: starts and stops `cloudflared`, reads the quick-tunnel address; 2.3.1: prints cloudflared's last error when it stops |
| `netinfo.py`, `pairing_page.py` | 150 + 37 | the laptop's LAN addresses (2.3.1: without virtual machine cards such as VirtualBox's 192.168.56.1), the QR pairing page |
| `ids/__init__.py` | 180 | `IdsEngine`: the three IDS layers and the last 100 alerts (Part 10) |
| `ids/rules_engine.py` | 262 | IDS layer 1: header rules |
| `ids/signature_scanner.py` | 298 | IDS layer 2: payload signatures (yara-x / yara / re) |
| `ids/anomaly.py` | 293 | IDS layer 3: anomaly score (PyOD / scikit-learn / z-score) |
| `rules/default_signatures.json` | 69 | the built-in signatures |
| `requirements-ids.txt` | | optional IDS engines (not needed to run) |
| `tests/` | 16 files | **179 pytest tests** (+3 that need the Firebase emulators) |

---

## Part 1 — The pipeline

```
 network card
     │  (scapy sniff thread │ /proc/net poll thread │ simulator thread)
     ▼
 PacketEvent ──► SnapshotBuilder.add_packet()          ◄── capture thread
                   ├─ capture off? → drop
                   ├─ IdsEngine.observe()               IDS layer 1 sees EVERY packet (Part 10)
                   ├─ filter rejects? → drop (payload still goes to the IDS signature queue)
                   ├─ EndpointRegistry.observe()        running totals, MAC votes
                   └─ window counters: by_protocol, endpoints in/out, links, recent 50 packets
                                   │
 StreamHub.run()  every interval_sec   ◄── asyncio event loop
     └─ snapshot = builder.build(elapsed)   → resets the window counters
     └─ snapshot["ids"] = IdsEngine.interval(stats)   (worker thread: anomaly score + new alerts)
     └─ broadcast(snapshot) to every WebSocket client (2 s timeout, dead clients dropped)
```

**Two worlds meet here:** the capture runs in a *thread*, the server in an *asyncio* loop.
`SnapshotBuilder` protects its counters with a `threading.Lock`, and `build()` swaps them out in one
locked step, so no packet is counted twice or lost between intervals.

> **Exercise 1.1** In `snapshot.py`, find the one line that empties the counters after a snapshot.
> Why must it be *inside* the `with self.lock:` block?

---

## Part 2 — Capture sources (`capture/`)

All three sources share one tiny interface: `start()`, `stop()`, `.name`, `.error`, and they call
`on_event(PacketEvent)`.

| Source | Needs | Sees | Notes |
|---|---|---|---|
| `scapy` | admin/root (+ Npcap on Windows) | every packet: IPs, ports, MACs, TTL, TCP flags/seq/ack/window, first 96 bytes as hex | `packet_to_event()` handles IPv4 and IPv6 |
| `procnet` | nothing (Linux/Android) | byte totals from `/proc/net/dev` + *new* connections from tcp/tcp6/udp/udp6 tables | packet `length` is 0; only total throughput is real |
| `simulate` | nothing | 4 LAN devices, a gateway, 5 servers, weighted protocol mix, real-looking header bytes | ~60 pkt/s, includes DHCP-like gateway broadcasts |

`--source auto` (default) tries scapy → procnet → error with advice.

`main.py --list-ifaces` lists capture cards; on this laptop the default is
`* 192.168.0.100  Wi-Fi  Intel(R) Wi-Fi 6 AX200` (Npcap present).

> **Exercise 2.1** Run `python main.py --source simulate --auth none` and open
> `http://localhost:8765/health`. What does `"source"` say? Now try `--source scapy` from an
> Administrator terminal.

---

## Part 3 — Classifying and filtering

### `protocols.classify(transport, sport, dport)`
ICMP → `ICMP`; not TCP/UDP → `OTHER`; port 53 → `DNS`; 443 → `HTTPS` (also QUIC on UDP 443);
80/8080 → `HTTP`; else `TCP`/`UDP`. `describe()` makes the Info column: `50000 → 443 [PA] Len=74`.

### `capture_filter.CaptureFilter`
Fields `src`, `dst`, `proto` (empty = any). IP rules accept exact `192.168.0.104`, prefix
`192.168.0.` or `192.168.0.*`, or CIDR `192.168.0.0/24`. Input is checked with a regex and
`ipaddress` — bad input raises `ValueError`, which the hub turns into an `error` message instead of a
crash. **It is an application-level filter, not BPF**: packets are still read, then dropped
before counting, so *every* number in the snapshot reflects only matching traffic.

> **Exercise 3.1** Send `{"action":"set_filter","proto":"DNS"}` and watch `by_protocol` shrink to
> DNS only (verified live on 2026-12-06).

---

## Part 4 — Knowing the devices (`discovery.py`, `devices.py`)

* `is_trackable(ip)` ignores multicast, broadcast (`.255`), unspecified and loopback.
* `EndpointRegistry` keeps up to 500 endpoints with total bytes/packets, split **in** (it was the
  destination) and **out** (it was the source); the least recently seen is evicted.
* **Gateway guess without any scan:** when a *local* IP sends to a *remote* IP, the destination MAC
  belongs to the router → that MAC gets a vote; the MAC's own private IP becomes the gateway.
  Fallback: the busiest private IP ending in `.1` or `.254`.
* `role_of(ip)` → `gateway`, `local` (private/link-local) or `remote`.
* `guess_device()` rules, strongest first: gateway → router; well-known DNS (8.8.8.8, 1.1.1.1 …);
  remote → server; MAC prefix (VMware/VirtualBox/Hyper-V, Raspberry Pi, ESP32); randomised
  "private" MAC bit → phone; else device. The app lets the user override it.

---

## Part 5 — The snapshot (`snapshot.py`)

One message per interval:

```json
{ "type":"snapshot", "version":1, "timestamp":1765...,"interval_sec":1.0,
  "total_kbps":410.2, "packets_per_sec":85.0,
  "by_protocol": {"HTTPS":{"packets":40,"bytes":31000}, "DNS":{...}},
  "gateway":"192.168.1.1",
  "endpoints":[{"ip":"192.168.1.10","role":"local","bytes":..,"bytes_in":..,"bytes_out":..,
                "total_bytes":..,"mac":"..","device_type":"phone","name":"..."}],   // top 20
  "links":[{"src":"192.168.1.10","dst":"142.250.185.78","bytes":5300}],               // top 30
  "packets":[{"no":1234,"time":"10:00:30.500","src":..,"dst":..,"proto":"HTTPS","length":74,
              "sport":..,"dport":..,"ttl":64,"flags":"PA","info":"..","seq":..,"ack":..,
              "window":..,"src_mac":..,"dst_mac":..,"hex":"aabbcc..."}],                // last 50
  "capture":{"enabled":true,"filter":{"src":"","dst":"","proto":""}} }
```

* `total_kbps = bytes × 8 / 1000 / elapsed` — uses the *real* elapsed time, not the nominal interval.
* `packet_number` (`no`) never resets, so the app can de-duplicate rows.
* Window counters reset every snapshot; `total_*` counters come from the registry and keep growing.
* Capture OFF: `add_packet` returns at once, but **snapshots keep coming** (with zeros) so the app
  knows the link is alive.

Full contract: `docs/api_contract.md`.

---

## Part 6 — The server (`main.py`, `streaming.py`)

### HTTP + WebSocket endpoints

| Endpoint | Auth | Returns |
|---|---|---|
| `GET /health?token=` (or `Authorization: Bearer`) | token checked | `{"status":"ok","version":1,"source","auth","interval_sec","clients","capture_error"}` or **401** |
| `GET /pair.json` | none (no secret inside) | laptop name, LAN addresses, port, the `netguard://pair?...` payload |
| `GET /pair` | none | HTML page with the QR code (segno, SVG inline) |
| `WS /ws?token=` | token checked **before** `accept()`; bad → the handshake is refused with **HTTP 403** (the code calls `close(1008)` before accepting, which uvicorn sends as 403) | `hello`, then snapshots and replies |
| `/` (with `--web-dir`) | — | the Flutter web build (setup 3); API routes still win |

CORS is open (`*`) so the web app can call `/health` from any origin.

### `SourceSwitcher` (`capture/switcher.py`, added 2026-12-11)
The app's "Real traffic / Fake (test)" toggle. It holds the capture source in use and swaps it while
the server runs:
1. build the new source with `source_factory(config)` (`real` = scapy, else /proc/net; `simulate` = simulator).
   If that fails (no Npcap / no rights) a `RuntimeError` is raised and **the old source keeps running**.
2. stop the old source, clear the snapshot counts and the endpoint registry (the old numbers belong to
   the other mode),
3. mark the laptop's own IPs as "This computer" only in real mode, then start the new source.

Every source gets callbacks with a **generation number**. A packet that a stopped scapy thread still
delivers has an old number and is thrown away, so fake and real packets never mix.

### `StreamHub`
* `run()` — the timer loop. It waits on an `asyncio.Event` with a timeout; when the interval changes
  the event fires, so a new interval applies **immediately** instead of after the old wait.
* `handle_message()` — commands from the app: `set_interval`, `set_capture`, `set_filter`,
  `clear_filter`, `set_source`, `ping`, and since 2026-12-12 `get_alerts`, `reset_ids_baseline`,
  `simulate_attack` (Part 10). Anything wrong → `{"type":"error","message":...}`; **the connection is
  never dropped for a bad message.**
* `broadcast()` — sends to all clients in parallel (`asyncio.gather`), 2 s timeout each, removes dead
  or slow clients. Interval, capture and filter changes are broadcast, so **every connected app sees
  the same state.**
* uvicorn sends WebSocket pings every 20 s so proxies/tunnels don't drop idle streams.

---

## Part 7 — Authentication (`auth.py`)

| `--auth` | How | When |
|---|---|---|
| `firebase-admin` (default) | official SDK, `verify_id_token`; needs a service-account JSON or ADC | laptop with the key file |
| `google-auth` | verifies the RS256 JWT against Google's public certs (cached 1 h), checks audience = project id, issuer, subject | Termux / no key file; `--project-id netguard-a991d` or `NETGUARD_PROJECT_ID` |
| `none` | accepts anything, prints a WARNING | local testing only |

Verification runs in `asyncio.to_thread` so a slow certificate download never freezes the stream.

---

## Part 8 — Running it

```powershell
# one time (done 2026-12-06): venv in netguard\.venv
python -m venv .venv ; .venv\Scripts\pip install -r backend\requirements.txt pytest httpx

cd backend
..\.venv\Scripts\python main.py --auth none                                         # real traffic (Npcap)
..\.venv\Scripts\python main.py --auth google-auth --project-id netguard-a991d      # real + login check
..\.venv\Scripts\python main.py --auth none --host 127.0.0.1 --web-dir ..\app\build\web   # setup 3, real
..\.venv\Scripts\python main.py --source simulate --auth none                       # fake traffic, tests only
..\.venv\Scripts\python main.py --auth none --ids off                               # without intrusion detection
..\.venv\Scripts\pip install -r requirements-ids.txt                                # optional IDS engines (done 2026-12-12)
..\.venv\Scripts\python -m pytest -q                                                 # 146 tests
```

Start scripts: `scripts/start_laptop_wifi.ps1` (setup 2), `scripts/start_laptop_browser.ps1`
(setup 3), `scripts/start_termux.sh` (setup 1, not tested here by request).

---

## Part 9 — Tests (`backend/tests`, 179 passing on 2026-12-16)

| File | What it proves |
|---|---|
| `test_api.py` | /health needs a token, CORS, WS refused without token, hello→snapshots, interval/filter/capture acks reach all clients, bad messages give errors and keep the connection |
| `test_auth.py` | valid token, 8 kinds of invalid tokens, cert caching, project id required |
| `test_capture.py` | /proc/net parsing (IPv4/IPv6 hex), scapy packet conversion, simulator roles and details |
| `test_discovery.py` | gateway from MAC votes and fallback, roles, registry cap |
| `test_snapshot.py` | protocol rules, numbers, window vs totals, in/out, filters (prefix/CIDR/dst), capture off |
| `test_pairing.py` | QR payload, private-only addresses, `/pair` page, web hosting, CLI flags |
| `test_live_server.py` | a real uvicorn server + real WebSocket stream (also `ids_capabilities`, the `ids` object and `get_alerts`); readable start-up errors |
| `test_switcher.py` | real/fake switch, late packets ignored, "This computer" only in real mode |
| `test_ids_rules.py` | each header rule fires on a made-up attack and is quiet on normal traffic; cooldown, time window, memory cap, ARP |
| `test_ids_signatures.py` | every signature with `re` and yara-x, normal traffic matches nothing, no YARA installed, no matched bytes in alerts, rate limit and full queue, worker thread, user `.yar` files |
| `test_ids_anomaly.py` | features, warm-up, 0..1 score, alarm only after 3 bad intervals (each engine), reset, relearn, z-score alone |
| `test_ids_engine.py` | alert fields and `simulated`, packet links, payload never in JSON, filter does not hide attacks, every reset trigger, `--ids off`, start-up with every optional library blocked |
| `test_ids_demo.py` | each `simulate_attack` kind gives its alert; refused in real mode |
| `test_presence.py` | 2.3 with fake Firebase and fake cloudflared: login and wrong password, sign-up and profile (2.3.1), token refresh, Firestore value format, subnet size from the route table, record + delete, both switches (403 for network clients), terminal commands, tunnel address only after registration, owner-only access, `set_access` |
| `test_presence_emulator.py` | 2.3 against the Auth + Firestore emulators and the real rules (skipped without them) |

> **Final exercise.** Add `"QUIC"` as its own protocol for UDP 443. Which three files change, and
> which test would you extend first?

---

## Part 10 — Intrusion detection (`ids/`, added 2026-12-12)

The IDS watches the same packets as the charts and raises **alerts**. It has three small layers.
Each layer works without any extra library; better engines are used when they are installed
(`requirements-ids.txt`).

```
 capture thread                       IDS worker threads                 event loop (StreamHub.run)
 ──────────────                       ──────────────────                 ──────────────────────────
 SnapshotBuilder.add_packet(ev)
   ├─ IdsEngine.observe(ev) ─► layer 1 RulesEngine.observe()  → alerts at once
   └─ IdsEngine.scan_later(ev) ─► queue (200) ─► layer 2 SignatureScanner (1 thread) → alerts
                                                                         every interval:
                                                                         IdsEngine.interval(stats)
                                                                           ├─ layer 3 AnomalyDetector.update()
                                                                           │    (fit on its own thread)
                                                                           └─ new alerts → snapshot["ids"]
```

### Layer 1: header rules (`rules_engine.py`)
Only addresses, ports, TCP flags and ARP fields, so it also works on HTTPS. Each detector counts in a
sliding time window (`CountWindow`, `DistinctWindow`):

| Rule | Fires when (defaults in `RuleConfig`) | Severity |
|---|---|---|
| `port_scan` | one source tries 20 different ports on one host within 10 s (TCP SYN, or UDP to a port below 1024) | high |
| `host_sweep` | one source contacts 15 different local hosts within 10 s (SYN, ICMP or ARP requests) | medium |
| `syn_flood` | 200 TCP SYN without ACK to one destination within 5 s | high |
| `icmp_flood` | 100 ICMP packets from one source within 5 s | medium |
| `arp_spoof` | an IP that was at MAC A is now announced at MAC B | high |
| `new_device` | a local IPv4 address sends for the first time (not in the first 60 s) | info |

One alert per rule and source per 60 s (cooldown). Sources quiet for 2 minutes are forgotten, and each
table has a size cap, so memory stays small. Server answers are not counted as a scan: their destination
port is the client's random port.

### Layer 2: payload signatures (`signature_scanner.py`)
The payload (bytes after the TCP/UDP header, max 4096) is read only here. It never goes into a snapshot,
the packet list or Firestore, and an alert only names the rule, never the matched text.

* Engine chain: `yara-x` → `yara` (yara-python) → built-in `re`. The rules in `rules/default_signatures.json`
  are turned into YARA rules when a YARA engine exists, so the same rules work everywhere.
* Extra `.yar` files in `--rules-dir` load only with a YARA engine; a broken file is listed in `/health`.
* The capture thread never waits: a full queue drops and counts; at most 200 scans per second; slow scans
  are counted. A yara-x scanner may only be used by the thread that made it, so each thread makes its own.
* The EICAR test file is kept only as split hex parts (Windows Defender deletes files containing it).

### Layer 3: anomaly score (`anomaly.py`)
11 features per interval, all per second or as shares (kbps, packets/s, five protocol shares, devices,
connections, ports, average packet size).
1. **Warm-up:** learn from the first 60 intervals with traffic (`--ids-warmup`).
2. **Fit** on a worker thread: PyOD `IForest`, else scikit-learn `IsolationForest`, else median and MAD.
3. **Score 0..1:** PyOD `predict_proba(method="linear")`; the other two use a percentile against the
   training scores. An interval is unusual at 0.99 or more.
4. **Alarm** only after 3 unusual intervals in a row; `top_reason` says which number is furthest from normal.
5. **Reset** after `set_source`, `set_filter`, `clear_filter`, a real change of `set_interval` or
   `set_capture`, and `reset_ids_baseline`. **Relearn** every 10 minutes from the last 300 normal intervals.

### `IdsEngine` (`ids/__init__.py`) and the server
* One ring buffer of the last 100 alerts; each alert has `id, ts, layer, severity, rule, description, src,
  dst, sport, dport, proto, simulated`. `simulated` is true while the fake source runs.
* `hello`, `source` and `/health` carry `ids_capabilities` (engine and status of each layer; `procnet` makes
  layers 1 and 2 "limited"). Every snapshot carries `ids`; packets carry `alert_ids`.
* `simulate_attack` (fake traffic only) sends made-up attack packets through the same pipeline.
* Flags: `--ids on|off`, `--ids-model`, `--rules-dir`, `--ids-warmup`. Demo and honest limits: `docs/ids_demo.md`.

On this laptop (2026-12-12): yara-x, scikit-learn 1.10 and PyOD 3.6.9 installed; yara-python has no
Python 3.14 wheel. Measured: yara-x 0.007 ms and `re` 0.59 ms per 4 KB payload; PyOD and scikit-learn about
5 ms per interval score, z-score 0.01 ms.

> **Exercise 10.1** Why does the IDS look at a packet *before* the capture filter, while the anomaly score
> uses the filtered numbers? (Hint: what could an attacker hide with a filter, and what does the score compare?)
>
> **Exercise 10.2** `set_interval` resets the anomaly baseline only when the value really changes. Find the
> app code that sends `set_interval` on every connect, and explain what would go wrong otherwise.

---

## Part 11 — The backend finds itself (`presence.py`, added 2026-12-14, version 2.3)

Goal: the app should not need typed addresses. The backend says where it can be reached, under the
user's account, only while it runs. Full description: `docs/backend_discovery.md`.

1. **Login** (`main.log_in` → `CloudAccount.sign_in`): email and password typed in the terminal
   (`getpass` hides it), sent to `identitytoolkit … accounts:signInWithPassword` with the *web* API key
   (read from the git-ignored `app/lib/firebase_options.dart`). The answer gives an ID token (1 hour) and a
   refresh token; `id_token()` refreshes 5 minutes before the hour ends. Three wrong tries stop the start.
   **New user (2.3.1):** typing `new` as the email runs `main.register`: name, email, password twice →
   `CloudAccount.sign_up` (`accounts:signUp`) → `create_profile` writes `users/{uid}` with role `user`,
   `createdAt` as `REQUEST_TIME` and `currentDocument.exists = false`, so the existing create rule accepts it
   and an existing profile is never overwritten.
2. **Record** (`Presence.record`): name, port, source, `localEnabled` + `lanHosts` (`netinfo.lan_networks`:
   each address with its subnet size from scapy's route table), `tunnelEnabled` + `tunnelUrl`, `startedAt`,
   `expireAt`. Written with Firestore's `documents:commit` and a `REQUEST_TIME` transform, so `lastSeen` is
   Firebase's clock, which the rules check.
3. **Heartbeat**: a daemon thread writes the record every 30 s. Firebase errors are printed once, not every
   30 s, and "saved again" when it works again. `stop()` (FastAPI lifespan end) deletes the record.
   After a crash the app deletes the record once `expireAt` has passed (TTL would need the paid plan).
4. **Tunnel** (`tunnel.Tunnel`): `cloudflared tunnel --url http://127.0.0.1:<port>`; a reader thread watches
   its log for the address and passes it on after "Registered tunnel connection". If it exits, the switch
   goes off with the reason. Never with `--auth none`.
5. **Switches**: `set_local` / `set_tunnel`, from the terminal (`run_console` reads stdin lines:
   `local on|off`, `tunnel on|off`, `status`, `help`) or from the app (`set_access` in `StreamHub`). Each
   change rewrites the record and calls the listeners; `StreamHub.access_changed` sends an `access` message
   to every app and closes the WebSockets of network clients when the local network goes off.
6. **The check**: `LocalNetworkSwitch`, a small ASGI middleware, refuses every HTTP and WebSocket client that
   is not loopback while the local network is off. cloudflared connects from 127.0.0.1, which is why uvicorn
   must run with `proxy_headers=False` (otherwise `X-Forwarded-For` replaces the client address).
7. **Who may connect**: `OwnerOnlyVerifier` wraps the token check; a valid token of another account is refused.

> **Exercise 11.1** Why does the record carry `expireAt` when the backend already deletes it on Ctrl+C?
> Name two ways a backend can stop without running its shutdown code.
>
> **Exercise 11.2** The heartbeat writes every 30 s and the app trusts a record for 90 s. What would go wrong
> with 30 s and 30 s?

