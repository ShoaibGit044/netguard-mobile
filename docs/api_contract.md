# NetGuard API contract (Module 0)

Both the backend and the Flutter app are built against this file. Version 1.

## Connecting
| What | Address |
|---|---|
| Health check | `GET /health?token=<firebase_id_token>` (or header `Authorization: Bearer <token>`) |
| Live stream | `WebSocket /ws?token=<firebase_id_token>` |

Handset (Termux): `ws://127.0.0.1:8765/ws` · Same LAN: `ws://192.168.x.x:8765/ws` ·
Tunnel: `wss://<tunnel-domain>/ws` (no port).
A wrong or missing token is refused before the WebSocket opens (HTTP 401 for /health, 403 for /ws).

Pairing (setup 2, no token needed: it only shows the address):
| What | Address |
|---|---|
| QR page for the laptop screen | `GET /pair` |
| The same as JSON | `GET /pair.json` -> `{"name","hosts":[...],"port","version","auth","payload"}` |

The QR code holds `netguard://pair?v=1&h=<main address>&p=<port>&n=<laptop name>&alt=<other addresses>`.
The app tries `h` first, then each `alt` address, with `GET /health`, and keeps the first that answers.
A backend started with `--host 127.0.0.1` pairs only with itself (`hosts: ["127.0.0.1"]`).

With `--web-dir <flutter web build>` the backend also serves the web app at `/` (setup 3).

`/health` answers `{"status":"ok","version":1,"source":"simulate|scapy|procnet","mode":"real|simulate","auth":"...","interval_sec":1.0,"clients":1,"capture_error":null,"ids_capabilities":{...}}`
(`ids_capabilities` is described below; in /health it also has `signature_stats` and `alert_count`.)

## Messages from the server (every message has a `type`)

### hello (sent once, right after connecting)
    {"type":"hello","version":1,"source":"scapy","interval_sec":1.0,"can_switch_source":true,
     "capture":{"enabled":true,"filter":{"src":"","dst":"","proto":""}},
     "ids_capabilities":{...}}          // see "Intrusion detection" below; an older backend leaves it out

### snapshot (every interval_sec seconds)
    {
      "type": "snapshot", "version": 1,
      "timestamp": 1790000000.123,          // unix seconds
      "interval_sec": 1.0,                  // the current setting
      "total_kbps": 320.5,                  // bits per second / 1000, measured over the real elapsed time
      "packets_per_sec": 45.0,
      "by_protocol": {"HTTPS": {"packets": 20, "bytes": 18000}, "DNS": {"packets": 3, "bytes": 300}},
      "gateway": "192.168.1.1",             // best guess, or null
      "endpoints": [                        // active this interval, busiest first (max 20)
        {"ip":"192.168.1.5","role":"local",
         "bytes":52000,"packets":80,                       // this interval, in + out
         "bytes_in":40000,"bytes_out":12000,"packets_in":55,"packets_out":25,
         "total_bytes":9000000,"total_packets":12000,      // running totals since the backend started
         "total_bytes_in":7000000,"total_bytes_out":2000000,"total_packets_in":9000,"total_packets_out":3000,
         "mac":"aa:bb:cc:00:11:22",                        // null for devices behind the router
         "device_type":"phone","name":""}                  // best guess, see below
      ],
      "links": [{"src":"192.168.1.5","dst":"142.250.1.1","bytes":40000}],   // for the topology map (max 30)
      "packets": [{                         // newest last (max 50)
        "no": 1042, "ts": 1790000000.123, "time": "10:02:11.123",
        "src": "192.168.1.5", "dst": "8.8.8.8", "proto": "DNS", "length": 74,
        "sport": 51514, "dport": 53, "ttl": 64, "version": 4,
        "flags": null, "seq": null, "ack": null, "window": null,     // TCP only
        "info": "51514 \u2192 53 Len=74",
        "src_mac": "aa:bb:cc:00:11:22", "dst_mac": "aa:bb:cc:00:00:01",
        "hex": "aabbcc...",                 // first 96 bytes of the frame, as hex text
        "alert_ids": []                     // ids of the IDS alerts this packet caused (empty when clean)
      }],
      "capture": {"enabled": true, "filter": {"src": "", "dst": "", "proto": ""}},
      "ids": {...}                          // intrusion detection, see below (an older backend leaves it out)
    }
`proto` is one of TCP, UDP, DNS, HTTP, HTTPS, ICMP, OTHER. `role` is gateway, local or remote.
Empty protocols are left out of `by_protocol`. In the /proc/net fallback, packet `length` and
per-endpoint bytes are 0 and only the total throughput is real.

`device_type` is a guess: `router` (the gateway), `dns` (a few well-known public DNS addresses),
`server` (any other public address), `virtual` / `raspberry-pi` / `iot` (from a few known MAC prefixes),
`phone` (a randomised "private" MAC address), otherwise `device`. The app lets the user change it.
Fields a source cannot provide are `null` (the /proc/net fallback has no packet details).

### capture_state (sent to every client when capture is switched or the filter changes)
    {"type":"capture_state","enabled":true,"filter":{"src":"192.168.1.","dst":"","proto":"TCP"}}

### source (sent to every client after a switch between real and fake traffic)
    {"type":"source","source":"scapy","mode":"real","capture_error":null,"error":null,"ids_capabilities":{...}}
If the switch could not be done (for example real capture without Npcap), only the app that asked gets
this message, with `error` set and the old `source` / `mode` unchanged. The hello message carries
`"can_switch_source": true`; an older backend leaves it out.

### interval (sent to every client when someone changes the interval)
    {"type":"interval","interval_sec":2.0}

### error / pong
    {"type":"error","message":"interval_sec must be between 0.5 and 10.0"}
    {"type":"pong"}

## Messages from the app
    {"action":"set_interval","interval_sec":2}     // allowed range 0.5 to 10 seconds
    {"action":"set_capture","enabled":false}       // capture off / on (snapshots keep coming, with zero traffic)
    {"action":"set_filter","src":"192.168.1.","dst":"","proto":"TCP"}   // capture only matching packets
    {"action":"clear_filter"}
    {"action":"set_source","source":"real"}        // "real" (network card) or "simulate" (fake traffic)
    {"action":"get_alerts"}                        // answer: an alerts message (the last 100 alerts)
    {"action":"reset_ids_baseline"}                // the anomaly layer learns "normal traffic" again
    {"action":"simulate_attack","kind":"portscan"} // fake attack for the IDS demo: portscan | synflood |
                                                   // signature | arpspoof (only while the source is simulate)
    {"action":"set_access","local":false}         // 2.3: Local network switch (true/false)
    {"action":"set_access","tunnel":true}          // 2.3: Tunnel switch; both keys may be sent together
    {"action":"get_access"}                        // 2.3: answer: an access message
    {"action":"ping"}
Filter fields (all optional, empty = any): `src` and `dst` are an exact IP, a prefix such as `192.168.1.`
or `192.168.1.*`, or a network such as `192.168.1.0/24`; `proto` is one of the protocol names above.
A packet that does not match is thrown away before any number is made, so every chart, table and total
only contains matching traffic. This is a software filter, not a kernel BPF filter, and byte totals of the
/proc/net fallback cannot be filtered (they are ignored while a filter is active). A bad value gets an
`error` message and the old filter stays. Capture, filter and the traffic source are shared by all
connected apps. A source switch clears the counts, so real and fake numbers never mix.
The interval is shared by all connected apps (one timer), and the server keeps the connection alive
with WebSocket pings every 20 seconds.

## Intrusion detection (IDS)
Three layers, see `backend/ids/`. Layers `rules` and `signature` see every packet while capture is on, also the
ones the capture filter hides (a filter must not hide an attack); `anomaly` uses the filtered numbers.
Capture off pauses the IDS. All fields below are additions: an app that does not know them can ignore
them, and the app must accept a snapshot without `ids` (older backend). The protocol version stays 1.

| Layer | What it reads | Engine (first one installed wins) |
|---|---|---|
| `rules` | packet headers and ARP: port scan, host sweep, SYN flood, ICMP flood, ARP spoofing, new device | built-in, always |
| `signature` | payload of cleartext packets (HTTP, DNS, FTP, Telnet; not HTTPS) | `yara-x`, `yara`, `builtin` (Python re) |
| `anomaly` | the numbers of each interval | `pyod`, `sklearn`, `zscore` (`--ids-model`) |

### ids_capabilities (in hello, source and /health)
    {"enabled": true,
     "rules":     {"engine":"builtin","status":"active","reason":null},
     "signature": {"engine":"yara-x","status":"active","reason":null,"default_rules":6,"user_rule_files":0,
                   "rule_errors":[{"file":"bad.yar","error":"..."}],
                   "note":"only cleartext traffic (HTTP, DNS, FTP, Telnet) can be read, not HTTPS"},
     "anomaly":   {"engine":"zscore","status":"active","reason":"pyod not installed, sklearn not installed"}}
`status` is `active`, `limited` (the `procnet` source has no packets or payloads: `reason` says why) or `off`
(`--ids off`, then `enabled` is false). `reason` also names a missing library, e.g. `"yara-x not installed"`.

### ids (in every snapshot)
    "ids": {
      "enabled": true,
      "layers": {"rules":"active","signature":"active","anomaly":"active"},
      "status": "warming_up",               // off | warming_up | active
      "warmup_progress": 34, "warmup_target": 60,   // intervals with traffic learned so far
      "anomaly_score": null,                // 0.0 (normal) .. 1.0 (very unusual); null while warming up
      "is_anomaly": false,                  // true after 3 unusual intervals in a row
      "top_reason": null,                   // e.g. "packets/s 8x normal" when the interval is unusual
      "new_alerts": [ <alert>, ... ],       // alerts since the last snapshot
      "alert_count": 12,                    // all alerts since the backend started
      "high_alert_count": 3                 // of which severity "high"
    }

### alert
    {"id": 17, "ts": 1790000000.123,        // unix seconds, like "timestamp"
     "layer": "rules",                      // rules | signature | anomaly
     "severity": "high",                    // info | low | medium | high
     "rule": "port_scan",
     "description": "192.168.1.66 tried 20 different ports on 192.168.1.29 within 10 s",
     "src": "192.168.1.66", "dst": "192.168.1.29", "sport": null, "dport": null, "proto": "TCP",
     "simulated": false}                    // true when made while the fake traffic source runs
Rules: `port_scan`, `host_sweep`, `syn_flood`, `icmp_flood`, `arp_spoof`, `new_device` (layer rules);
`sql_injection`, `command_injection`, `directory_traversal`, `scanner_user_agent`,
`http_basic_auth_cleartext`, `eicar_test_file` and any user YARA rule (layer signature);
`traffic_anomaly` (layer anomaly). Fields a layer does not know are null (an anomaly has no addresses).
An alert never contains payload bytes or the matched text.

### alerts (answer to get_alerts, only to the app that asked)
    {"type":"alerts","alerts":[ <alert>, ... ]}      // oldest first, at most 100

### attack_sent (answer to simulate_attack, only to the app that asked)
    {"type":"attack_sent","kind":"portscan","packets":30,"simulated":true}
The fake packets go through the normal pipeline, so the alerts arrive in the next snapshots' `new_alerts`,
all with `"simulated": true`. Each press picks another fake victim, so a second press inside the 60 s
cooldown still gives an alert. In real capture the answer is
`{"type":"error","message":"simulate_attack works only in simulation mode (fake traffic)"}`.
See `docs/ids_demo.md` for the demo, also with real attacks from a second device.

### ids_baseline_reset (sent to every client after reset_ids_baseline)
    {"type":"ids_baseline_reset"}
The anomaly layer also starts learning again by itself after `set_source`, `set_filter`, `clear_filter`,
and after `set_interval` or `set_capture` when the value really changes (the app sends its interval on
every connect; that alone does not reset it).

## Backend access (version 2.3)

`hello` and `/health` carry an `access` object, and every app gets an `access` message after a change
(from the app or from the backend's terminal). Older backends send none.

    {"type":"access","backend_id":"3f2a...","name":"ZIA-LAPTOP","owner":"me@example.com",
     "local_available":true,"local_enabled":true,"lan_hosts":[{"ip":"10.120.11.90","prefix":16}],
     "tunnel_available":true,"tunnel_enabled":true,"tunnel_url":"https://random-words.trycloudflare.com",
     "tunnel_error":null,"registered":true,"cloud_error":null}

`local_available` is false when the backend listens on 127.0.0.1 only. `tunnel_available` is false with
`--auth none`; with `--no-tunnel` it is available but starts off. With the local network
off, every client that is not on the backend's computer gets HTTP 403 or a WebSocket close 1008, and apps
already connected over the network are disconnected. The same data is saved in Firestore, see
`backend_discovery.md`.

## Notes
* Firebase ID tokens last about one hour. The app must get a fresh token (`getIdToken()`) before each (re)connect.
* The connection is not closed when the token expires. It is only checked when connecting.
