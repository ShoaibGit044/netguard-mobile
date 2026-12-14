# Workbook 3 — How the Flutter App and the Backend Connect

Three parties work together:

```
            ┌─────────────────────┐   ID token (JWT)    ┌───────────────────────────┐
            │   Firebase (cloud)  │◄───────────────────►│      Flutter app          │
            │ Auth · Firestore    │  login, users,      │ (phone or browser)        │
            └─────────▲───────────┘  sessions           └──────┬──────────▲─────────┘
                      │ public certs / admin SDK                │ HTTP      │ WebSocket
                      │ (verify the token)                      │ /health   │ /ws?token=
                      │                                         ▼ /pair     │ JSON both ways
            ┌─────────┴──────────────────────────────────────────────────────┴─────────┐
            │                     Python backend  (port 8765)                           │
            └───────────────────────────────────────────────────────────────────────────┘
```

**Key point:** the backend never stores users or sessions. Firebase is the *identity* and the
*database*; the backend is a *live sensor* that only trusts requests carrying a valid Firebase token.

---

## Part 1 — Finding the backend (the three setups)

`AppSettings` (`lib/models/app_settings.dart`) decides the address:

| Setup (`RunSetup`) | Stored key | App connects to | Backend started with |
|---|---|---|---|
| `rootedPhone` | `rooted_phone` | `ws://127.0.0.1:8765/ws` | `start_termux.sh` (`--host 127.0.0.1`) |
| `laptopWifi` | `laptop_wifi` | `ws://<laptop LAN IP>:8765/ws` (from the QR) | `start_laptop_wifi.ps1` (`--host 0.0.0.0`) |
| `laptopBrowser` | `laptop_browser` | `ws://127.0.0.1:8765/ws` — the backend also serves the web app | `start_laptop_browser.ps1` (`--web-dir`) |
| (tunnel option) | — | `wss://name.trycloudflare.com/ws` (no port) | `backend/run_tunnel.md` |

```dart
Uri webSocketUri(String token) => Uri(scheme: _secure ? 'wss' : 'ws', host: _host, port: _port,
                                      path: '/ws', queryParameters: {'token': token});
Uri healthUri(String token)    => Uri(scheme: _secure ? 'https' : 'http', ..., path: '/health', ...);
```

`needsNewConnection(old)` simply compares the two `webSocketUri`s — if the address changed, reconnect;
if only the interval changed, just send a command.

---

## Part 1b — Version 2.3: the backend is found through Firebase

```
backend start ── login (email + password) ──> Firebase Auth
      │
      └─ every 30 s ──> Firestore users/{uid}/backends/{id}  {lanHosts, tunnelUrl, lastSeen ...}
                                   │  (live listener)
app (same account) <───────────────┘
      │ planSuggestions(setup, records, myIps)
      ├─ local address, only on the same network ──┐
      └─ tunnel address while it runs ─────────────┤── GET /health (3 s) ── one backend answers → connect
```

* **Same network**: the app compares its own IPv4 addresses (`NetworkInterface.list`) with each
  `{ip, prefix}`. The browser cannot read its addresses, so there only `/health` decides.
* **Both sides change the switches**: app → `{"action":"set_access","tunnel":false}`; terminal →
  `tunnel off`. Either way the backend rewrites the record and sends `{"type":"access", ...}` to every app.
* **Who may connect**: a logged-in backend accepts only its own account (`OwnerOnlyVerifier`).
* **One account for both sides**: the account is created in the app (Register) or, since 2.3.1, in the
  backend window (type `new` as the email). Both write the same `users/{uid}` profile (role `user`,
  `createdAt` = Firebase time) and the same rules check it, so the app logs in with what the backend made.

## Part 2 — Pairing (setup 2): QR → /health → saved address

```
Laptop backend                          Phone app (PairScreen)
──────────────                          ──────────────────────
GET /pair  → HTML + QR  ───camera───►   PairingCode.parse("netguard://pair?v=1&h=192.168.0.104
                                                            &p=8765&n=LAPTOP&alt=192.168.137.1")
                                        for host in [h, ...alt]:
GET /health?token=<id token>  ◄──────      HealthService.check()   (6 s timeout)
200 {"status":"ok",...}       ───────►     first OK → AppServices.updateSettings(remoteHost, port, name)
                                        → shared_preferences → router redirect → Home
```

* `netinfo.lan_ipv4_addresses()` puts the default-route address first and adds others such as the
  Windows hotspot `192.168.137.1` as `alt`.
* Only private LAN addresses are offered (tested in `test_pairing.py`); the QR holds **no secret** —
  the live data still needs a Firebase login.
* Same validation rules on both sides: Python `_usable()` and Dart `validateHost()`.

---

## Part 3 — Authentication across the link

1. The user signs in with Firebase Auth (`AuthService.login`).
2. Before each connection the app calls `AuthService.getIdToken(forceRefresh:)` — a JWT signed by
   Google, valid ~1 h.
3. The token rides in the query string: `/ws?token=...` and `/health?token=...`
   (WebSockets in browsers cannot set custom headers, so the query is used for both).
4. The backend (`auth.py`) verifies signature, audience (`netguard-a991d`), issuer and subject.
   * `/health` → **401** with a reason → the app shows *"The server refused your login token (401)."*
   * `/ws` → the handshake is refused with **HTTP 403** (verified against a real server on 2026-12-06)
     → `channel.ready` throws → the app retries with `forceRefresh: true`.

---

## Part 4 — The WebSocket conversation

```
App (ConnectionService)                         Backend (StreamHub)
───────────────────────                         ───────────────────
connect ws://…/ws?token=JWT  ─────────────►     verify token, accept
                             ◄─────────────     {"type":"hello","source":"scapy","interval_sec":1,"capture":{…}}
{"action":"set_interval","interval_sec":2} ─►   (app sends its saved interval right away)
                             ◄─────────────     {"type":"interval","interval_sec":2}        → to ALL clients
                             ◄─────────────     {"type":"snapshot", …}   every interval
{"action":"set_filter","src":"","dst":"","proto":"DNS"} ─►
                             ◄─────────────     {"type":"capture_state","enabled":true,"filter":{…}} → ALL
{"action":"set_capture","enabled":false} ──►
                             ◄─────────────     {"type":"capture_state","enabled":false,…}  → ALL
{"action":"set_source","source":"simulate"} ─►
                             ◄─────────────     {"type":"source","source":"simulate","mode":"simulate","error":null} → ALL
{"action":"get_alerts"}      ─────────────►     (the app sends it right after hello)
                             ◄─────────────     {"type":"alerts","alerts":[…]}               → only the asker
{"action":"simulate_attack","kind":"portscan"} ─►   (fake traffic only)
                             ◄─────────────     {"type":"attack_sent","kind":"portscan","packets":30,"simulated":true}
                             ◄─────────────     next snapshots: "ids":{"new_alerts":[{"rule":"port_scan",…,"simulated":true}]}
{"action":"reset_ids_baseline"} ──────────►
                             ◄─────────────     {"type":"ids_baseline_reset"}                → ALL
{"action":"ping"}            ─────────────►
                             ◄─────────────     {"type":"pong"}
{"action":"set_interval","interval_sec":99} ─►
                             ◄─────────────     {"type":"error","message":"interval_sec must be between 0.5 and 10.0"}
```

All of these were exercised against the live backend on 2026-12-06 and behaved exactly as shown.

| App method (Dart) | Message sent | Backend handler | Reply |
|---|---|---|---|
| `ConnectionService.setInterval` | `set_interval` | `StreamHub.set_interval` | `interval` (broadcast) |
| `setCaptureEnabled` | `set_capture` | `set_capture` → `builder.set_enabled` | `capture_state` (broadcast) |
| `setCaptureFilter` | `set_filter` | `CaptureFilter.from_message` | `capture_state` (broadcast) |
| `setCaptureFilter()` with empty fields | `set_filter` (all empty) | same | `capture_state` |
| `setSource` (Home toggle "Real traffic / Fake (test)") | `set_source` | `StreamHub.set_source` → `SourceSwitcher.switch` | `source` (broadcast; on failure only to the asker, with `error`) |
| `requestAlerts` (after every hello) | `get_alerts` | `IdsEngine.all_alerts` | `alerts` (only the asker) |
| `resetIdsBaseline` (Settings "Re-learn normal traffic") | `reset_ids_baseline` | `IdsEngine.reset_baseline` | `ids_baseline_reset` (broadcast) |
| `simulateAttack` (Settings test attacks, fake traffic only) | `simulate_attack` | `StreamHub.simulate_attack` → `Simulator.attack_events` | `attack_sent`, or `error` in real mode |
| — | `ping` | — | `pong` |

**The real / fake toggle (added 2026-12-11).** `TrafficSourceToggle` on Home calls
`TrafficController.switchSource`, which sends `set_source`. The backend stops the old source, clears
its numbers and starts the new one. Every app gets a `source` message; `TrafficController._onSourceMode`
clears the charts when the mode really changed, and `AppShell` shows the "Fake traffic" notice on every
page while the mode is `simulate`. If real capture cannot start (no Npcap or no rights), the toggle shows
the reason in red and fake traffic keeps running.

**Intrusion detection across the link (added 2026-12-12).** The backend adds fields, the app reads them
if they are there:

| Backend sends | App reads it in | Shown in |
|---|---|---|
| `hello.ids_capabilities` (engine and status per layer) | `ConnectionService.idsCapabilities` (`IdsCapabilities.fromJson`) | Home IDS card, empty Alerts page |
| `snapshot.ids` (status, warm-up, score, `new_alerts`, counts) | `Snapshot.ids` → `TrafficController.ids` and `addAlerts` | Home IDS card, Alerts page, topology red ring |
| `snapshot.packets[].alert_ids` | `PacketRow.alertIds` | (kept for a later "show the packet" link) |
| `alerts` (answer to `get_alerts`) | `TrafficController.replaceAlerts` | Alerts page after (re)connecting |

An older backend sends none of these: `Snapshot.ids` and `idsCapabilities` stay `null` and the app says
"This backend has no intrusion detection". Alerts with `simulated: true` always get the grey **Simulated** tag.

---

## Part 5 — Keeping the link alive (`connection_service.dart`)

| Mechanism | App side | Backend side |
|---|---|---|
| Reconnect | exponential back-off 2 → 4 → 8 → 16 → 30 s (max) | — |
| Dead-link detection | watchdog every 1 s: no message for `3 × interval + 3` s → reconnect | snapshot every interval even when capture is OFF |
| Proxy keep-alive | — | uvicorn WS ping every 20 s |
| Stale connections | `_generation` counter: a late answer from an old attempt is ignored, so two sockets never run together | slow/dead clients removed in `broadcast` |
| Expired token | after a failure, next attempt uses `forceRefresh: true` | 403 on `/ws`, 401 on `/health` |
| Bad data | `Snapshot.fromJson` replaces bad fields with defaults; bad JSON ignored | bad commands → `error`, connection kept |

Status flows to the UI as `ConnectionStatus.connecting / connected / disconnected`
→ the green/amber/red dot in the footer.

---

## Part 6 — From one snapshot to the screen

```
WebSocket text
  └─► ConnectionService._handleMessage
        jsonDecode → type == "snapshot" → Snapshot.fromJson()          (models/snapshot.dart)
        └─► _snapshotController (broadcast Stream<Snapshot>)
              └─► TrafficController._onSnapshot                         (services/traffic_controller.dart)
                    history.add(snapshot)     → TrafficHistory: last 60 snapshots, endpoint table,
                                                 packet feed (50/100/250 rows), matrix, topology
                    recorder.add(snapshot)    → SessionRecorder: totals for "Save session" (also the alert counts)
                    ids = snapshot.ids; addAlerts(ids.newAlerts)   → Alerts page, IDS card, red ring
                    notifyListeners()
                          └─► every ListenableBuilder(listenable: AppServices.traffic) rebuilds:
                              footer status line, Home stats, the chart / table / map on screen
```

`TrafficHistory` (`models/traffic_history.dart`) turns raw snapshots into what each page needs:
`throughput points`, `protocolBreakdown`, `deviceBreakdown`, `stackedBreakdown`, `talkerRows`,
`trafficMatrix(size)`, `topology()`. It is pure Dart, so `test/unit/traffic_logic_test.dart` checks it
against `test/fixtures/sample_snapshots.json` — **30 snapshots recorded from the real Python
backend**. That fixture is the contract test between the two halves.

---

## Part 7 — The packet filter: one UI, two places

`PacketFilterBar` → `TrafficController.applyPacketFilter(filter, toCapture:)`

| Switch "Also filter the capture" | What happens |
|---|---|
| **on** | app sends `set_filter` → backend drops non-matching packets **before counting** → app clears old charts (they were unfiltered) → all numbers now show matching traffic only |
| **off** | only hides rows in the table on this device (display filter); if a capture filter was active it is cleared |
| not connected | message: *"Not connected: the filter only hides rows on this screen."* |

The time-range part of the filter is always display-only.

---

## Part 8 — Firebase: what the app writes, what the rules allow

| Data | Path | App code | Rule (`firebase/firestore.rules`) |
|---|---|---|---|
| Profile | `users/{uid}` | `UserRepository.getOrCreateProfile` (first login) | create own only, `role` must be `user`; only `displayName` editable; no delete |
| All users | `users` (list) | `watchAllUsers` (Registered users screen) | only the **Owner** (`role == 'owner'`, set by hand in the console) |
| Sessions | `users/{uid}/sessions/{id}` | `SessionRepository.add / watchAll / watchOne / update / delete` | only the owner of `uid`; strict schema (`validSession`), name ≤ 60, note ≤ 500, ≤ 5 top talkers, optional GPS, optional `alertCount` + `highAlertCount` (both or neither, whole numbers 0 to 1,000,000, high ≤ all; `validAlertCounts`); afterwards only `name`, `note`, `updatedAt` may change |
| Running backends (2.3) | `users/{uid}/backends/{id}` | written by the **backend** (`presence.py`, REST as the logged-in user); read by `BackendDirectory.watch` | only the owner; strict schema (`validBackend`); `lastSeen == request.time`; `expireAt` within one hour; only `https://….trycloudflare.com`; no addresses for a switched-off part; the app deletes the user's records past `expireAt` (TTL needs the paid plan) |
| everything else | — | — | denied |

Sessions store **summaries only** (totals, averages, peak, protocols, top 5 talkers, optional
location, and since 2026-12-12 the number of IDS alerts and high alerts) — never packet contents and
never the alerts themselves. The rules are tested by **26 emulator tests, all passing** (2026-12-14; 21 on 2026-12-12).
The 2.3 rules were deployed on 2026-12-14 (`firebase deploy --only firestore:rules`).
The new rules were deployed on 2026-12-12 (`firebase deploy --only firestore:rules`); they are needed before the new app saves
sessions with alert counts to the real project.

---

## Part 9 — End-to-end checklist (who to blame when it fails)

| Symptom | Look at |
|---|---|
| Red "Disconnected", error *No answer after 6 seconds* | backend running? firewall port 8765? same Wi-Fi / hotspot? |
| *The server refused your login token (401)* | backend `--auth` mode / `--project-id` matches `netguard-a991d` |
| Connected but all zeros | capture OFF, or a capture filter that matches nothing, or no admin/Npcap (`capture_error` in `/health`) |
| Amber "Simulation mode" notice on every page | backend started with `--source simulate` (fake data); restart it without that option |
| Own laptop missing on the topology | backend is in simulation mode; in real mode the laptop shows as "This computer" |
| Only totals, no packets | backend fell back to `procnet` (no root) |
| Sessions page empty with error | Firestore rules / not signed in |
| Home says "This backend has no intrusion detection" | the backend is older than 2026-12-12, or not restarted after the update |
| IDS layers show "limited" | the backend runs with `procnet` (no packet capture): no flags, ICMP, ARP or payloads |
| No test attack buttons in Settings | real traffic is on; they only show with fake traffic (`simulate_attack` is refused in real mode) |
| Suggested finds nothing | backend started with `--account none`, logged in with another account, or the 2.3 rules not deployed (the backend prints "permission denied") |
| Suggested shows only the tunnel | phone on another network, or a network that keeps devices apart (university Wi-Fi) |
| Tunnel: "No answer" | DNS on this network does not know the new name yet (`docs/backend_discovery.md`) |
| "local network switched off (403)" | `local off` was typed in the backend window, or switched in Settings |
| "Save session" fails after the IDS update | the live Firestore rules are older than `firestore.rules` (deploy again) |

> **Final exercise.** Trace "the user changes the interval to 2 s in Settings" through every file:
> `settings_screen.dart` → `AppServices.updateSettings` → `TrafficController._onSettingsChanged`
> → `ConnectionService.setInterval` → WebSocket → `StreamHub.set_interval` → broadcast → the
> `_changed` event in `StreamHub.run`. How long until the first 2-second snapshot arrives?
