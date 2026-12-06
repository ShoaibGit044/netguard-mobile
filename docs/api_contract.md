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

`/health` answers `{"status":"ok","version":1,"source":"simulate|scapy|procnet","auth":"...","interval_sec":1.0,"clients":1,"capture_error":null}`

## Messages from the server (every message has a `type`)

### hello (sent once, right after connecting)
    {"type":"hello","version":1,"source":"scapy","interval_sec":1.0,
     "capture":{"enabled":true,"filter":{"src":"","dst":"","proto":""}}}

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
        "hex": "aabbcc..."                  // first 96 bytes of the frame, as hex text
      }],
      "capture": {"enabled": true, "filter": {"src": "", "dst": "", "proto": ""}}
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
    {"action":"ping"}
Filter fields (all optional, empty = any): `src` and `dst` are an exact IP, a prefix such as `192.168.1.`
or `192.168.1.*`, or a network such as `192.168.1.0/24`; `proto` is one of the protocol names above.
A packet that does not match is thrown away before any number is made, so every chart, table and total
only contains matching traffic. This is a software filter, not a kernel BPF filter, and byte totals of the
/proc/net fallback cannot be filtered (they are ignored while a filter is active). A bad value gets an
`error` message and the old filter stays. Capture and filter are shared by all connected apps.
The interval is shared by all connected apps (one timer), and the server keeps the connection alive
with WebSocket pings every 20 seconds.

## Notes
* Firebase ID tokens last about one hour. The app must get a fresh token (`getIdToken()`) before each (re)connect.
* The connection is not closed when the token expires. It is only checked when connecting.
