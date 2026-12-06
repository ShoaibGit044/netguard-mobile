# Workbook 2 — The Backend (Python · FastAPI · scapy)

NetGuard backend · `backend/` · ~1,400 lines · Python 3.11+ (tested on 3.14.2)

The backend has one job: **watch the network card, add the packets up, and every interval send one
JSON "snapshot" to every signed-in app.** This workbook follows a packet from the wire to the
WebSocket.

---

## Part 0 — The file map

| File | Lines | Role |
|---|---|---|
| `main.py` | 256 | command line, builds the FastAPI app: `/health`, `/ws`, `/pair`, `/pair.json`, static web hosting |
| `config.py` | 23 | `Config` dataclass, limits (interval 0.5–10 s, protocol version 1) |
| `models.py` | 26 | `PacketEvent` — one observed packet |
| `capture/scapy_capture.py` | 113 | real capture (Npcap on Windows, root on Linux/Termux) |
| `capture/proc_net_capture.py` | 133 | no-root fallback: reads `/proc/net/*` (Linux/Android) |
| `capture/simulator.py` | 96 | fake but realistic traffic (`--source simulate`) |
| `protocols.py` | 32 | ports → TCP/UDP/DNS/HTTP/HTTPS/ICMP/OTHER, Wireshark-style *Info* text |
| `capture_filter.py` | 75 | src / dst / proto filter (exact, prefix, `*`, CIDR) |
| `discovery.py` | 127 | `EndpointRegistry`: every IP seen, running totals, gateway guess |
| `devices.py` | 61 | device-type guess (router, dns, server, virtual, raspberry-pi, iot, phone, device) |
| `snapshot.py` | 136 | `SnapshotBuilder`: adds packets of one interval into one JSON snapshot |
| `streaming.py` | 114 | `StreamHub`: the timer, broadcasts, handles app commands |
| `auth.py` | 103 | Firebase ID-token check: `firebase-admin`, `google-auth` or `none` |
| `netinfo.py`, `pairing_page.py` | 87 + 37 | the laptop's LAN addresses, the QR pairing page |
| `tests/` | 7 files | **79 pytest tests** |

---

## Part 1 — The pipeline

```
 network card
     │  (scapy sniff thread │ /proc/net poll thread │ simulator thread)
     ▼
 PacketEvent ──► SnapshotBuilder.add_packet()          ◄── capture thread
                   ├─ capture off? filter rejects? → drop
                   ├─ EndpointRegistry.observe()        running totals, MAC votes
                   └─ window counters: by_protocol, endpoints in/out, links, recent 50 packets
                                   │
 StreamHub.run()  every interval_sec   ◄── asyncio event loop
     └─ snapshot = builder.build(elapsed)   → resets the window counters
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

### `StreamHub`
* `run()` — the timer loop. It waits on an `asyncio.Event` with a timeout; when the interval changes
  the event fires, so a new interval applies **immediately** instead of after the old wait.
* `handle_message()` — commands from the app: `set_interval`, `set_capture`, `set_filter`,
  `clear_filter`, `ping`. Anything wrong → `{"type":"error","message":...}`; **the connection is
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
# one time (done 2026-12-06): venv in netguard_claude\.venv
python -m venv .venv ; .venv\Scripts\pip install -r backend\requirements.txt pytest httpx

cd backend
..\.venv\Scripts\python main.py --source simulate --auth none                       # fake traffic
..\.venv\Scripts\python main.py --auth google-auth --project-id netguard-a991d      # real (Admin + Npcap)
..\.venv\Scripts\python main.py --source simulate --auth none --host 127.0.0.1 --web-dir ..\app_claude\build\web   # setup 3
..\.venv\Scripts\python -m pytest -q                                                 # 79 tests
```

Start scripts: `scripts/start_laptop_wifi.ps1` (setup 2), `scripts/start_laptop_browser.ps1`
(setup 3), `scripts/start_termux.sh` (setup 1, not tested here by request).

---

## Part 9 — Tests (`backend/tests`, 79 passing)

| File | What it proves |
|---|---|
| `test_api.py` | /health needs a token, CORS, WS refused without token, hello→snapshots, interval/filter/capture acks reach all clients, bad messages give errors and keep the connection |
| `test_auth.py` | valid token, 8 kinds of invalid tokens, cert caching, project id required |
| `test_capture.py` | /proc/net parsing (IPv4/IPv6 hex), scapy packet conversion, simulator roles and details |
| `test_discovery.py` | gateway from MAC votes and fallback, roles, registry cap |
| `test_snapshot.py` | protocol rules, numbers, window vs totals, in/out, filters (prefix/CIDR/dst), capture off |
| `test_pairing.py` | QR payload, private-only addresses, `/pair` page, web hosting, CLI flags |
| `test_live_server.py` | a real uvicorn server + real WebSocket stream; readable start-up errors |

> **Final exercise.** Add `"QUIC"` as its own protocol for UDP 443. Which three files change, and
> which test would you extend first?
