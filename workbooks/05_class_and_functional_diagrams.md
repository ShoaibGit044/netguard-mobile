# Workbook 5: Class and Functional Diagrams

NetGuard Mobile 2.0, CSC303 Mobile Application Development, COMSATS University Islamabad, Wah Campus.

This workbook draws each part of NetGuard twice:

* a **class diagram** shows *what the part is made of*: the classes, their main fields and methods,
  and how they are connected;
* a **functional diagram** shows *what the part does*: the steps, the decisions and where the data goes.

| Part | Class diagram | Functional diagram |
|---|---|---|
| 1. Front end (Flutter app) | 1.1 | 1.2 |
| 2. Back end (Python server) | 2.1 | 2.2 |
| 3. Network traffic capturing | 3.1 | 3.2 |
| 4. Storing data | 4.1 | 4.2 |
| 5. Network traffic flow (wire to screen) | 5.1 | 5.2 |
| 6. Intrusion detection (IDS) | 6.1 | 6.2 (each packet), 6.3 (each interval) |
| 7. Finding the backend (2.3) | 7.1 | 7.2 |

All names in the diagrams are the real names in the code (checked on 12 December 2026). Only the main
fields and methods are shown, not every helper. The diagrams are written in **Mermaid**: GitHub draws
them, and in VS Code a Mermaid preview extension does too. Workbook 4 has the sequence diagrams
(who talks to whom, in time order); this workbook does not repeat them.

How to read the arrows in the class diagrams:

| Arrow | Meaning |
|---|---|
| `A *-- B` | A owns B (B lives and dies with A) |
| `A o-- B` | A holds B, but B can exist alone |
| `A --> B` | A calls or uses B |
| `A ..> B` | A creates or reads B |
| `A <|-- B` | B is a kind of A (inheritance) |

---

## Part 1: Front end (Flutter app, `app/lib`)

The app has three layers. **Screens** only draw. **Services** talk to the outside world (WebSocket,
Firebase, phone storage, GPS, the internet). **Models** are plain Dart data with the logic, no widgets.
`AppServices` holds one shared copy of every service, so a screen writes `AppServices.traffic` instead
of making its own.

### 1.1 Class diagram: front end

```mermaid
classDiagram
    direction TB

    class AppServices {
        <<service locator>>
        +AuthService auth
        +ConnectionService connection
        +TrafficController traffic
        +SettingsService settingsService
        +SessionRepository sessions
        +UserRepository users
        +DeviceTypeStore deviceTypes
        +init()
        +updateSettings(AppSettings)
    }

    class ConnectionService {
        +IdsCapabilities idsCapabilities
        +Stream~Snapshot~ snapshots
        +Stream~CaptureState~ captureStates
        +Stream~String~ sourceModes
        +Stream~ConnectionStatus~ statuses
        +Stream~String~ idsNotes
        +start(settings, tokenProvider)
        +stop()
        +setInterval(seconds)
        +setCaptureEnabled(enabled)
        +setCaptureFilter(src, dst, proto)
        +setSource(mode)
        +requestAlerts()
        +resetIdsBaseline()
        +simulateAttack(kind)
    }

    class TrafficController {
        <<ChangeNotifier>>
        +TrafficHistory history
        +SessionRecorder recorder
        +IdsState ids
        +List~IdsAlert~ alerts
        +start()
        +stop()
        +switchSource(fake)
        +setCaptureEnabled(enabled)
        +applyPacketFilter(filter, toCapture)
        +addAlerts(list)
        +replaceAlerts(list)
        +buildSession(name, note, location)
        +clearCharts()
    }

    class AuthService {
        +Stream authChanges
        +login(email, password)
        +register(name, email, password)
        +logout()
        +getIdToken(forceRefresh)
    }
    class SettingsService {
        +load() AppSettings
        +save(AppSettings)
        +reset(AppSettings)
    }
    class SessionRepository {
        +add(uid, Session)
        +watchAll(uid)
        +watchOne(uid, id)
        +update(uid, id, name, note)
        +delete(uid, id)
    }
    class UserRepository {
        +getOrCreateProfile(user, name)
        +watchAllUsers()
    }
    class HealthService {
        +check(settings, token) HealthResult
    }
    class IpInfoService {
        +lookup(ip) IpInfo
    }
    class LocationService {
        +current() SessionLocation
    }
    class DeviceTypeStore {
        <<ChangeNotifier>>
        +load()
        +setType(ip, type)
    }

    class TrafficHistory {
        +add(Snapshot)
        +points
        +protocolBreakdown()
        +deviceBreakdown()
        +talkerRows()
        +trafficMatrix(size)
        +topology()
        +clear()
    }
    class Snapshot
    class IdsState
    class IdsAlert
    class SessionRecorder
    class AppSettings

    class Screens {
        <<widgets>>
        HomeScreen, ThroughputPage, ProtocolsPage
        TalkersPage, PacketsPage, HeatmapPage
        TopologyPage, AlertsPage, SessionsPage
        SettingsScreen, LoginScreen, PairScreen
    }

    AppServices *-- AuthService
    AppServices *-- ConnectionService
    AppServices *-- TrafficController
    AppServices *-- SettingsService
    AppServices *-- SessionRepository
    AppServices *-- UserRepository
    AppServices *-- DeviceTypeStore
    TrafficController --> ConnectionService : commands, listens to streams
    TrafficController *-- TrafficHistory
    TrafficController *-- SessionRecorder
    TrafficController o-- IdsState
    TrafficController o-- IdsAlert
    ConnectionService ..> Snapshot : fromJson
    TrafficHistory o-- Snapshot : last 60
    Snapshot o-- IdsState
    IdsState o-- IdsAlert
    ConnectionService --> AuthService : ID token
    SettingsService ..> AppSettings
    Screens --> AppServices : reads and calls
    Screens --> HealthService : Test connection, pairing
    Screens --> IpInfoService : device sheet
    Screens --> LocationService : save session
```

### 1.2 Functional diagram: front end

What happens from opening the app to a chart moving on the screen, and what a tap does.

```mermaid
flowchart TD
    A([App opens]) --> B["main.dart: start Firebase, load settings"]
    B --> C{"Signed in?"}
    C -- no --> D["Login / Register screen<br/>AuthService"]
    D --> C
    C -- yes --> E{"Setup chosen?"}
    E -- no --> F["Setup screen, then Pair screen<br/>(QR code or address)"]
    F --> E
    E -- yes --> G["AppShell opens<br/>TrafficController.start()"]
    G --> H["ConnectionService.start():<br/>get ID token, open WebSocket"]
    H --> I{"Connected?"}
    I -- no --> J["retry after 2, 4, 8, 16, 30 s"]
    J --> H
    I -- yes --> K["hello arrives: source mode,<br/>ids_capabilities; app asks get_alerts"]
    K --> L["every interval: snapshot JSON<br/>Snapshot.fromJson"]
    L --> M["TrafficController._onSnapshot:<br/>history.add, recorder.add,<br/>ids, addAlerts"]
    M --> N["notifyListeners()"]
    N --> O["every visible page redraws:<br/>charts, tables, map, alerts, status line"]
    O --> L

    P([User taps something]) --> Q{"What kind?"}
    Q -- "capture on/off, filter,<br/>interval, real/fake,<br/>re-learn, test attack" --> R["TrafficController method<br/>→ ConnectionService sends JSON"]
    R --> S["backend answers;<br/>the answer updates the state"]
    S --> N
    Q -- "display filter, sort,<br/>heatmap size, theme" --> T["only this screen changes;<br/>nothing is sent"]
    Q -- "save session" --> U["Part 4.2: Firestore"]
```

> **Exercise 1.** Why does the real/fake switch wait for the backend's `source` answer before it shows
> the new mode, while sorting a table changes at once?

---

## Part 2: Back end (Python server, `backend/`)

The back end is one FastAPI server. A capture source (Part 3) runs in a thread and feeds packets to
`SnapshotBuilder`. `StreamHub` runs on the asyncio event loop: every interval it asks for a snapshot and
sends it to all connected apps, and it handles the commands the apps send.

### 2.1 Class diagram: back end

```mermaid
classDiagram
    direction LR

    class Config {
        +str host
        +int port
        +str source
        +str iface
        +float interval_sec
        +str auth
        +str project_id
        +str web_dir
        +bool ids
        +str ids_model
        +str rules_dir
        +int ids_warmup
    }

    class FastAPIApp {
        <<main.create_app>>
        +GET /health
        +GET /pair
        +GET /pair.json
        +WS /ws
        +static web app
        +lifespan() start and stop
    }

    class StreamHub {
        +set clients
        +float interval_sec
        +hello() dict
        +handle_message(ws, text)
        +set_interval(value)
        +set_capture(enabled)
        +set_filter(message)
        +set_source(ws, mode)
        +simulate_attack(ws, kind)
        +reset_ids_baseline()
        +broadcast(message)
        +run()
    }

    class SnapshotBuilder {
        +bool enabled
        +CaptureFilter capture_filter
        +IdsEngine ids
        +dict last_window_stats
        +add_packet(event)
        +add_bytes_only(nbytes)
        +tag_packet(number, alert_id)
        +build(elapsed, interval) dict
        +set_enabled(enabled)
        +set_filter(filter)
        +clear()
    }

    class CaptureFilter {
        +str src
        +str dst
        +str proto
        +from_message(message)$
        +matches(event) bool
        +active() bool
    }

    class EndpointRegistry {
        +observe(event)
        +gateway_ip() str
        +role_of(ip, gateway) str
        +device_info(ip, role) dict
        +reset(own_ips)
    }
    class Endpoint {
        +str ip
        +int total_bytes
        +int total_bytes_in
        +int total_bytes_out
        +float first_seen
        +float last_seen
    }

    class SourceSwitcher {
        +str mode
        +int generation
        +switch(mode) bool
        +start()
        +stop()
    }

    class Verifier {
        <<abstract>>
        +verify(token) dict
    }
    class FirebaseAdminVerifier
    class GoogleAuthVerifier {
        +str project_id
    }
    class NoAuthVerifier

    class IdsEngine {
        +observe(event)
        +scan_later(event)
        +interval(stats, ts) dict
    }

    FastAPIApp ..> Config
    FastAPIApp *-- StreamHub
    FastAPIApp *-- SourceSwitcher
    FastAPIApp *-- IdsEngine
    FastAPIApp --> Verifier : check_token()
    Verifier <|-- FirebaseAdminVerifier
    Verifier <|-- GoogleAuthVerifier
    Verifier <|-- NoAuthVerifier
    StreamHub --> SnapshotBuilder : build() every interval
    StreamHub --> SourceSwitcher : switch(mode)
    StreamHub --> IdsEngine : interval(), reset_baseline()
    SnapshotBuilder *-- CaptureFilter
    SnapshotBuilder o-- EndpointRegistry
    SnapshotBuilder --> IdsEngine : every packet
    EndpointRegistry *-- "0..500" Endpoint
    SourceSwitcher --> SnapshotBuilder : add_packet(), clear()
```

### 2.2 Functional diagram: back end

Start-up on the left, one app connection in the middle, the timer loop on the right.

```mermaid
flowchart TD
    subgraph Start["Start-up (main.py)"]
        S1([python main.py flags]) --> S2["parse_args → Config"]
        S2 --> S3["build_verifier(auth mode)"]
        S3 --> S4["IdsEngine(ids flags)"]
        S4 --> S5["SourceSwitcher picks the source<br/>real: scapy, else /proc/net<br/>simulate: Simulator"]
        S5 --> S6["create_app; lifespan starts<br/>source, IDS and StreamHub.run"]
        S6 --> S7["uvicorn listens on port 8765"]
    end

    subgraph Conn["One app connects (WS /ws)"]
        C1([ws://host:8765/ws?token=...]) --> C2{"Verifier.verify(token)"}
        C2 -- bad --> C3["refuse: HTTP 403"]
        C2 -- good --> C4["accept, add to clients,<br/>send hello"]
        C4 --> C5["wait for a message"]
        C5 --> C6["handle_message:<br/>set_interval, set_capture, set_filter,<br/>clear_filter, set_source, ping,<br/>get_alerts, reset_ids_baseline,<br/>simulate_attack"]
        C6 --> C7{"valid?"}
        C7 -- no --> C8["send error to this app,<br/>keep the connection"]
        C7 -- yes --> C9["change shared state,<br/>broadcast the new state to ALL apps"]
        C8 --> C5
        C9 --> C5
    end

    subgraph Loop["Timer loop (StreamHub.run)"]
        L1["wait interval_sec<br/>(restart the wait if it changes)"] --> L2["SnapshotBuilder.build():<br/>counts of this interval, then reset"]
        L2 --> L3["IdsEngine.interval(stats)<br/>on a worker thread"]
        L3 --> L4["snapshot.ids = result"]
        L4 --> L5["broadcast to every app<br/>(2 s timeout, drop dead apps)"]
        L5 --> L1
    end

    S7 --> C1
    S6 --> L1
```

> **Exercise 2.** Why is a bad message answered with an `error` instead of closing the WebSocket?

---

## Part 3: Network traffic capturing (`backend/capture/`)

There are three capture sources. All of them have `start()`, `stop()`, `name` and `error`, and they all
call one function (`on_event`) for every packet they see. So the rest of the backend does not care
where the packets come from.

| Source | Needs | Sees |
|---|---|---|
| `ScapyCapture` | Npcap (Windows) or root (Linux, Termux) | every packet: addresses, MACs, ports, TCP flags, TTL, first 96 bytes, payload for the IDS, ARP |
| `ProcNetCapture` | Linux `/proc/net` readable, no root | byte totals and new connections only, no packets |
| `Simulator` | nothing | made-up but realistic traffic, and the fake attacks for the IDS demo |

### 3.1 Class diagram: capturing

```mermaid
classDiagram
    direction LR

    class CaptureSource {
        <<interface>>
        +str name
        +str error
        +start()
        +stop()
    }
    class ScapyCapture {
        +str iface
        +iface_label() str
        -_handle(pkt)
        -_run() sniff loop
    }
    class ProcNetCapture {
        +poll_once()
        -_run() poll every second
    }
    class Simulator {
        +int packets_per_sec
        +make_event() PacketEvent
        +attack_events(kind, round_no) list
    }
    class SourceSwitcher {
        +str mode
        +int generation
        +switch(mode) bool
        -_callbacks(generation)
    }

    class PacketEvent {
        +float ts
        +str src
        +str dst
        +str proto
        +int length
        +int sport
        +int dport
        +str src_mac
        +str dst_mac
        +int ttl
        +str flags
        +str info
        +str raw_hex
        +bytes payload
        +int packet_no
    }
    class ArpEvent {
        +float ts
        +str op
        +str sender_ip
        +str sender_mac
        +str target_ip
    }

    class scapy_capture_functions {
        <<module functions>>
        +packet_to_event(pkt) PacketEvent
        +arp_to_event(pkt) ArpEvent
        +can_sniff() bool
    }
    class protocols_functions {
        <<module functions>>
        +classify(transport, sport, dport) str
        +describe(...) str
    }
    class proc_net_functions {
        <<module functions>>
        +parse_proc_net_dev(text)
        +parse_proc_net_connections(text)
        +can_read_proc_net() bool
    }

    CaptureSource <|.. ScapyCapture
    CaptureSource <|.. ProcNetCapture
    CaptureSource <|.. Simulator
    SourceSwitcher o-- CaptureSource : the one running
    ScapyCapture --> scapy_capture_functions
    scapy_capture_functions --> protocols_functions
    ProcNetCapture --> proc_net_functions
    scapy_capture_functions ..> PacketEvent
    scapy_capture_functions ..> ArpEvent
    ProcNetCapture ..> PacketEvent
    Simulator ..> PacketEvent
    Simulator ..> ArpEvent : ARP spoof demo
    SourceSwitcher --> SnapshotBuilder : on_packet / on_bytes
```

### 3.2 Functional diagram: capturing

```mermaid
flowchart TD
    A([Start or app asks set_source]) --> B{"mode?"}
    B -- simulate --> SIM["Simulator thread:<br/>make_event() 60 times a second"]
    B -- real --> C{"--source given?"}
    C -- "scapy / procnet" --> D["use that one"]
    C -- auto --> E{"can_sniff()?"}
    E -- yes --> SC["ScapyCapture thread:<br/>scapy sniff()"]
    E -- no --> F{"can_read_proc_net()?"}
    F -- yes --> PN["ProcNetCapture thread:<br/>read /proc/net every second"]
    F -- no --> G["RuntimeError: old source keeps running,<br/>the app shows the reason in red"]
    D --> SC
    D --> PN

    SC --> H["one frame from the network card"]
    H --> I{"IP packet?"}
    I -- yes --> J["packet_to_event:<br/>IPs, ports, MACs, TTL, flags,<br/>classify → protocol, describe → Info,<br/>first 96 bytes as hex,<br/>payload up to 4096 bytes"]
    I -- "no, ARP" --> K["arp_to_event → ArpEvent<br/>(for the IDS only)"]
    I -- other --> L["ignore"]

    PN --> M["new connections → PacketEvent<br/>byte totals → on_bytes"]

    J --> N["on_event(event)"]
    K --> N
    M --> N
    SIM --> N
    N --> O{"generation still current?"}
    O -- "no (late packet from a stopped source)" --> P["throw away"]
    O -- yes --> Q["SnapshotBuilder.add_packet<br/>(Part 5)"]
```

> **Exercise 3.** The HTTPS payload is in the `payload` field too. Why can the IDS still not read it?

---

## Part 4: Storing data

NetGuard stores data in three places. Live traffic is kept **only in memory** and is gone when the
program stops. Settings stay **on the device**. Only saved sessions (summaries) and user profiles go to
the **cloud**.

| Where | What | Limit |
|---|---|---|
| Backend memory | interval counters, last 50 packets, `EndpointRegistry` (500 devices), last 100 IDS alerts | cleared on restart or source switch |
| App memory | `TrafficHistory` (last 60 snapshots, packet feed 50/100/250 rows), alerts (200), IP lookups | cleared on logout or "Clear charts" |
| Phone / browser storage (`shared_preferences`) | `AppSettings` (setup, address, interval, rows, chart type, theme), device types set by hand | stays until reset |
| Cloud Firestore | `users/{uid}` profile; `users/{uid}/sessions/{id}` session summaries | checked by `firestore.rules` |
| Never stored anywhere | packet payloads, matched attack text, the full packet list | |

### 4.1 Class diagram: storing

```mermaid
classDiagram
    direction LR

    class SessionRecorder {
        +DateTime startedAt
        +int snapshotCount
        +int alertCount
        +int highAlertCount
        +add(Snapshot, now)
        +toSession(name, note, setup, location) Session
        +reset()
    }
    class Session {
        +String id
        +String name
        +String note
        +String setup
        +DateTime startedAt
        +DateTime endedAt
        +int totalBytes
        +int totalPackets
        +double avgKbps
        +double peakKbps
        +int deviceCount
        +Map protocolBytes
        +List topTalkers
        +int alertCount
        +int highAlertCount
        +toMap() Map
        +fromMap(id, map)$
        +validateName(value)$
    }
    class SessionTalker {
        +String ip
        +String role
        +int bytesIn
        +int bytesOut
        +int packets
    }
    class SessionLocation {
        +double lat
        +double lng
        +double accuracyM
    }
    class SessionRepository {
        +add(uid, Session) String
        +watchAll(uid) Stream
        +watchOne(uid, id) Stream
        +update(uid, id, name, note)
        +delete(uid, id)
    }
    class AppUser {
        +String uid
        +String email
        +String displayName
        +String role
        +isOwner bool
    }
    class UserRepository {
        +getOrCreateProfile(user, name) AppUser
        +watchAllUsers() Stream
    }
    class AppSettings {
        +RunSetup setup
        +String remoteHost
        +double intervalSec
        +int maxRows
        +ChartType chartType
        +ThemeChoice theme
        +webSocketUri(token) Uri
    }
    class SettingsService {
        +load() AppSettings
        +save(AppSettings)
        +reset(AppSettings)
    }
    class DeviceTypeStore {
        +load()
        +setType(ip, type)
        +clearAll()
    }
    class Firestore {
        <<cloud>>
        users/uid
        users/uid/sessions/id
    }
    class SharedPreferences {
        <<on the device>>
    }

    SessionRecorder ..> Session : toSession()
    Session *-- "0..5" SessionTalker : topTalkers
    Session o-- "0..1" SessionLocation
    SessionRepository ..> Session
    SessionRepository --> Firestore
    UserRepository ..> AppUser
    UserRepository --> Firestore
    SettingsService ..> AppSettings
    SettingsService --> SharedPreferences
    DeviceTypeStore --> SharedPreferences
```

### 4.2 Functional diagram: storing a session

```mermaid
flowchart TD
    A["every snapshot"] --> B["SessionRecorder.add:<br/>add bytes, packets, peak,<br/>protocols, devices, new alerts"]
    B --> A
    C([User taps Save session]) --> D["SaveSessionDialog:<br/>name, note, tag location?"]
    D --> E{"form valid?<br/>name 1 to 60, note up to 500"}
    E -- no --> D
    E -- yes --> F{"location wanted?"}
    F -- yes --> G["LocationService.current()<br/>rounded to about 100 m"]
    F -- no --> H
    G --> H["TrafficController.buildSession<br/>→ Session (summary only, top 5 talkers)"]
    H --> I["SessionRepository.add(uid, session)<br/>Session.toMap()"]
    I --> J{"firestore.rules:<br/>own uid? every field valid?<br/>alert counts both or neither,<br/>high ≤ all?"}
    J -- no --> K["permission-denied:<br/>the app shows the message"]
    J -- yes --> L[("users/uid/sessions/id")]
    L --> M["Sessions page StreamBuilder<br/>shows it at once"]
    M --> N{"later: rename or delete"}
    N -- rename --> O["only name, note, updatedAt<br/>may change"]
    N -- delete --> P["document removed"]
    O --> L
```

> **Exercise 4.** A session stores `alertCount` but not the alerts themselves. Give one privacy reason
> and one size reason.

---

## Part 5: Network traffic flow (from the wire to the screen)

This part follows one packet the whole way. It crosses three threads and one network link:
the **capture thread** (Part 3), the **event loop** (Part 2) and the **app** (Part 1).

### 5.1 Class diagram: the objects that carry the traffic

The same traffic changes shape five times. Each box is the form it has at that point.

```mermaid
classDiagram
    direction LR

    class PacketEvent {
        <<backend, one packet>>
        +src, dst, proto, length
        +sport, dport, flags, ttl
    }
    class SnapshotBuilder {
        <<backend, one interval>>
        +by_proto
        +window_endpoints
        +window_links
        +recent (last 50 rows)
        +build() dict
    }
    class SnapshotJSON {
        <<the wire, JSON>>
        +type = snapshot
        +version, timestamp, interval_sec
        +total_kbps, packets_per_sec
        +by_protocol
        +gateway
        +endpoints
        +links
        +packets
        +capture
        +ids
    }
    class Snapshot {
        <<app>>
        +double timestamp
        +double totalKbps
        +double packetsPerSec
        +Map byProtocol
        +String gateway
        +List~Endpoint~ endpoints
        +List~Link~ links
        +List~PacketRow~ packets
        +IdsState ids
    }
    class ProtocolStat {
        +int packets
        +int bytes
    }
    class Endpoint {
        +String ip
        +String role
        +String deviceType
        +int bytesIn
        +int bytesOut
    }
    class Link {
        +String src
        +String dst
        +int bytes
    }
    class PacketRow {
        +int no
        +String time
        +String src
        +String dst
        +String proto
        +String info
        +List~int~ alertIds
    }
    class TrafficHistory {
        <<app, last 60 snapshots>>
        +points List~ThroughputPoint~
        +protocolBreakdown() List~BreakdownItem~
        +talkerRows() List~TalkerRow~
        +trafficMatrix(size) TrafficMatrix
        +topology() Topology
    }

    PacketEvent --> SnapshotBuilder : add_packet()
    SnapshotBuilder ..> SnapshotJSON : build()
    SnapshotJSON ..> Snapshot : Snapshot.fromJson()
    Snapshot *-- ProtocolStat
    Snapshot *-- Endpoint
    Snapshot *-- Link
    Snapshot *-- PacketRow
    TrafficHistory o-- Snapshot
```

### 5.2 Functional diagram: traffic flow

```mermaid
flowchart LR
    subgraph T1["Capture thread"]
        A["network card"] --> B["capture source<br/>→ PacketEvent"]
        B --> C{"capture ON?"}
        C -- no --> X1["drop<br/>(IDS paused too)"]
        C -- yes --> D["IDS layer 1<br/>sees every packet"]
        D --> E{"capture filter<br/>matches?"}
        E -- no --> X2["not counted<br/>(payload still to IDS layer 2)"]
        E -- yes --> F["EndpointRegistry.observe:<br/>running totals, gateway guess"]
        F --> G["interval counters:<br/>per protocol, per device in/out,<br/>per link, last 50 packets"]
        G --> H["IDS layer 2 queue"]
    end

    subgraph T2["Event loop (every interval)"]
        I["StreamHub.run timer"] --> J["build(): snapshot dict,<br/>counters reset"]
        J --> K["IDS layer 3 + new alerts<br/>→ snapshot.ids"]
        K --> L["broadcast JSON<br/>to every app"]
    end

    subgraph T3["Flutter app"]
        M["ConnectionService<br/>Snapshot.fromJson"] --> N["TrafficController<br/>history, recorder, alerts"]
        N --> O["Throughput, Protocols,<br/>Talkers, Packets, Heatmap,<br/>Topology, Alerts, Home"]
    end

    G -. "read under a lock" .-> J
    L == "WebSocket, Wi-Fi or localhost" ==> M
```

**Why the lock?** The capture thread writes the counters while the event loop reads them. `build()`
takes the counters and starts new empty ones in one locked step, so no packet is counted twice or lost.

> **Exercise 5.** A DNS packet arrives while the capture filter is `proto = HTTPS`. Follow it through
> 5.2: which boxes does it reach, and does it appear in any chart?

---

## Part 6: Intrusion detection (IDS, `backend/ids/` and the app)

The IDS has three layers, each with a simple built-in engine and a better optional one
(`backend/requirements-ids.txt`). Layer 1 reads only headers, so it also works on HTTPS. Layer 2 reads
unencrypted payloads. Layer 3 looks at the numbers of each interval. Honest limits: `docs/ids_demo.md`.

| Layer | Class | Built-in engine | Optional engine |
|---|---|---|---|
| 1. Header rules | `RulesEngine` | always | none needed |
| 2. Payload signatures | `SignatureScanner` | Python `re` (`BuiltinRules`) | yara-x, yara-python |
| 3. Anomaly score | `AnomalyDetector` | robust z-score (`Baseline`) | PyOD IForest, scikit-learn IsolationForest |

### 6.1 Class diagram: IDS

```mermaid
classDiagram
    direction LR

    class IdsEngine {
        +bool enabled
        +deque alerts (last 100)
        +list new_alerts
        +int alert_count
        +int high_alert_count
        +source_name() str
        +tag_packet(no, alert_id)
        +observe(event) list
        +scan_later(event)
        +interval(stats, ts) dict
        +reset_baseline()
        +source_changed()
        +capabilities(with_stats) dict
        +all_alerts() list
        +add_external(alert, simulated)
        -_add(alert) dict
        -_signature_alert(alert, event)
    }

    class RulesEngine {
        +RuleConfig config
        +observe(event) list
        +reset(start_ts)
        +tracked_count() int
    }
    class RuleConfig {
        +portscan_ports = 20 in 10 s
        +sweep_hosts = 15 in 10 s
        +syn_count = 200 in 5 s
        +icmp_count = 100 in 5 s
        +cooldown_sec = 60
        +forget_after_sec = 120
        +max_tracked = 2000
    }
    class CountWindow {
        +add(ts) int
    }
    class DistinctWindow {
        +add(ts, value) int
    }

    class SignatureScanner {
        +str engine
        +Queue queue (200)
        +int max_per_sec (200)
        +int skipped_rate
        +int dropped_queue
        +submit(event) bool
        +process(event) list
        +scan(payload) list
        +start()
        +stop()
        +stats() dict
        +capability() dict
    }
    class BuiltinRules {
        +scan(payload, deadline)
    }
    class signature_functions {
        <<module functions>>
        +load_default_signatures()
        +pick_engine(wanted)
        +signatures_to_yara(signatures)
    }

    class AnomalyDetector {
        +str engine
        +int warmup (60)
        +int alarm_after (3)
        +float relearn_sec (600)
        +list normal_rows (300)
        +update(stats, ts) dict
        +reset()
        +state() dict
        +wait_for_fit()
        -_fit_later(ts)
        -_fit(rows)
    }
    class FittedModel {
        +str engine
        +Baseline baseline
        +score(row) float
    }
    class Baseline {
        +list median
        +list mad
        +z(row) list
        +reason(row) str
    }
    class anomaly_functions {
        <<module functions>>
        +features_from_stats(stats) 11 numbers
        +available_models()
        +pick_model(wanted)
    }

    class IdsAlert {
        <<app, Dart>>
        +int id
        +double ts
        +String layer
        +String severity
        +String rule
        +String description
        +String src
        +String dst
        +bool simulated
        +ruleName String
        +isHigh bool
    }
    class IdsState {
        <<app, Dart>>
        +String status
        +int warmupProgress
        +int warmupTarget
        +double anomalyScore
        +bool isAnomaly
        +String topReason
        +List~IdsAlert~ newAlerts
        +int alertCount
        +int highAlertCount
    }
    class IdsCapabilities {
        <<app, Dart>>
        +bool enabled
        +IdsLayerCapability rules
        +IdsLayerCapability signature
        +IdsLayerCapability anomaly
    }
    class IdsWidgets {
        <<app widgets>>
        IdsCard (Home)
        AlertsView, AlertTile (Alerts page)
        SeverityChip, SimulatedTag
        TopologyMap red ring
    }

    SnapshotBuilder --> IdsEngine : observe(), scan_later()
    StreamHub --> IdsEngine : interval(), reset_baseline(), all_alerts()
    IdsEngine *-- RulesEngine : layer 1
    IdsEngine *-- SignatureScanner : layer 2
    IdsEngine *-- AnomalyDetector : layer 3
    RulesEngine *-- RuleConfig
    RulesEngine *-- CountWindow
    RulesEngine *-- DistinctWindow
    SignatureScanner --> signature_functions
    SignatureScanner o-- BuiltinRules : when no YARA engine
    AnomalyDetector --> anomaly_functions
    AnomalyDetector o-- FittedModel : trained on a worker thread
    FittedModel *-- Baseline
    IdsEngine ..> IdsState : JSON "ids" each snapshot
    IdsState *-- IdsAlert
    IdsCapabilities <.. IdsEngine : JSON ids_capabilities
    IdsWidgets --> IdsState
    IdsWidgets --> IdsAlert
```

The Python half and the Dart half only meet through JSON (`docs/api_contract.md`): an alert becomes an
`IdsAlert`, the snapshot's `ids` object an `IdsState`, `ids_capabilities` an `IdsCapabilities`.

### 6.2 Functional diagram: IDS, for each packet (layers 1 and 2)

```mermaid
flowchart TD
    P(["PacketEvent or ArpEvent<br/>from SnapshotBuilder"]) --> EN{"IDS on and<br/>capture on?"}
    EN -- no --> STOP["nothing"]
    EN -- yes --> L1

    subgraph Layer1["Layer 1: header rules (capture thread, at once)"]
        L1["RulesEngine.observe"] --> R1["update sliding windows per source:<br/>ports tried, hosts contacted,<br/>SYN count, ICMP count, ARP IP to MAC"]
        R1 --> R2{"over a limit?"}
        R2 -- yes --> R3{"same rule and source<br/>in the last 60 s?"}
        R3 -- no --> R4["alert: port_scan, host_sweep,<br/>syn_flood, icmp_flood,<br/>arp_spoof or new_device"]
    end

    R2 -- no --> Q
    R3 -- yes --> Q
    R4 --> ADD
    R4 --> Q

    subgraph Layer2["Layer 2: payload signatures (one worker thread)"]
        Q{"payload present?"} -- yes --> Q1{"under 200 scans this second<br/>and queue not full?"}
        Q1 -- yes --> Q5["worker: scan with yara-x,<br/>yara or re (time limit)"]
        Q5 --> Q6{"rule matched, and not the same<br/>rule, src, dst in the last 60 s?"}
        Q6 -- yes --> Q8["alert: sql_injection, command_injection,<br/>directory_traversal, scanner_user_agent,<br/>http_basic_auth_cleartext, eicar_test_file"]
    end

    Q -- "no (most packets,<br/>all HTTPS content)" --> END["done"]
    Q1 -- "no: skip or drop,<br/>counted in /health" --> END
    Q6 -- no --> END
    Q8 --> ADD
    Q8 --> TAG["add the alert id to that packet's row"]

    ADD["IdsEngine._add: id, time, simulated flag,<br/>keep the last 100, count all and high.<br/>Only the rule name, never the matched text"]
    ADD --> WAIT["waits in new_alerts<br/>for the next snapshot (6.3)"]
```

### 6.3 Functional diagram: IDS, for each interval (layer 3 and the app)

```mermaid
flowchart TD
    I1(["StreamHub timer:<br/>stats of the interval"]) --> I2["features_from_stats: 11 numbers<br/>(kbps, packets/s, protocol shares,<br/>devices, connections, ports, packet size)"]
    I2 --> I3{"traffic in this interval?"}
    I3 -- no --> OUT
    I3 -- yes --> I4{"model trained?"}
    I4 -- no --> I5["learning: keep the row (n of 60).<br/>At 60, train on a worker thread:<br/>PyOD, else sklearn, else z-score"]
    I5 --> OUT
    I4 -- yes --> I6["score 0 to 1"]
    I6 --> I7{"score 0.99 or more?"}
    I7 -- no --> I8["normal: streak = 0,<br/>keep the row for relearning"]
    I8 --> I13{"10 minutes since training?"}
    I13 -- yes --> I14["retrain on the last<br/>300 normal rows"]
    I13 -- no --> OUT
    I14 --> OUT
    I7 -- yes --> I10{"3 unusual intervals in a row?"}
    I10 -- no --> I11["streak + 1,<br/>top_reason such as<br/>'packets/s 8x normal'"]
    I11 --> OUT
    I10 -- yes --> I12["alert: traffic_anomaly<br/>(once per unusual period)"]
    I12 --> OUT

    OUT["build the snapshot's ids object:<br/>status, progress, score, is_anomaly,<br/>top_reason, new_alerts, counts"]
    OUT --> APP["app: Snapshot.ids → TrafficController.addAlerts"]
    APP --> UI["Alerts page, Home IDS card,<br/>red ring on the topology map"]

    RST(["reset: set_source, set_filter, clear_filter,<br/>a real change of set_interval or set_capture,<br/>the Re-learn button"]) --> RS2["AnomalyDetector.reset():<br/>learn again from zero"]
```

**Fake attacks.** In fake mode the Settings buttons send `simulate_attack`. The Simulator makes attack
packets (`attack_events`) that go through exactly the same flow above, so the demo tests the real
detectors. Every alert made while the fake source runs has `simulated: true` and the app shows the
grey **Simulated** tag.

> **Exercise 6.** In 6.2 and 6.3, why does layer 1 run on the capture thread, while layers 2 and 3 run on
> worker threads? What would happen to the charts if a payload scan took 50 ms on the capture thread?

---

## Part 7: Finding the backend (version 2.3, added 2026-12-14)

The backend logs in as the user, saves where it can be reached in Firestore while it runs, and the app
suggests it. It also has two switches, Local network and Tunnel. Details: `docs/backend_discovery.md`.

### 7.1 Class diagram: finding the backend

```mermaid
classDiagram
    direction LR
    class CloudAccount {
        +api_key
        +project_id
        +uid
        +email
        +sign_in(email, password) uid
        +sign_up(email, password) uid
        +create_profile(name)
        +id_token() str
        +set_doc(path, fields, server_time_fields)
        +delete_doc(path)
    }
    class Presence {
        +doc_id
        +local_available
        +local_enabled
        +tunnel_available
        +tunnel_enabled
        +tunnel_url
        +state() dict
        +record() dict
        +publish() bool
        +set_local(enabled)
        +set_tunnel(enabled)
        +allows_client(host) bool
        +command(line) str
        +start()
        +stop()
    }
    class Tunnel {
        +port
        +url
        +error
        +start()
        +stop()
    }
    class LocalNetworkSwitch {
        +presence
        +__call__(scope, receive, send)
    }
    class OwnerOnlyVerifier {
        +inner
        +owner_uid()
        +verify(token) dict
    }
    class StreamHub {
        +presence
        +set_access(message)
        +access_changed(state)
    }
    class BackendDirectory {
        +watch(uid) Stream~List~BackendRecord~~
        +deleteExpired(uid, records, now)
    }
    class BackendRecord {
        +id
        +name
        +port
        +localEnabled
        +lanHosts List~LanHost~
        +tunnelEnabled
        +tunnelUrl
        +lastSeen
        +expireAt
        +isFresh(now) bool
        +isExpired(now) bool
    }
    class LanHost {
        +ip
        +prefix
    }
    class BackendSuggestion {
        +id
        +name
        +routes List~BackendRoute~
        +notes
        +best BackendRoute
    }
    class BackendRoute {
        +kind RouteKind
        +address
        +settings AppSettings
        +status RouteStatus
    }
    class BackendAccess {
        +localEnabled
        +lanHosts
        +tunnelEnabled
        +tunnelUrl
        +registered
    }
    class ConnectionService {
        +access BackendAccess
        +accessStates Stream
        +setAccess(local, tunnel) bool
    }
    Presence o-- CloudAccount : writes as the user
    Presence *-- Tunnel : starts and stops
    LocalNetworkSwitch --> Presence : asks allows_client
    OwnerOnlyVerifier --> CloudAccount : owner uid
    StreamHub --> Presence : switches and state
    BackendDirectory --> BackendRecord : reads from Firestore
    BackendRecord *-- LanHost
    BackendSuggestion *-- BackendRoute
    ConnectionService --> BackendAccess : from hello and access
```

### 7.2 Functional diagram: from backend start to a connected app

```mermaid
flowchart TD
    S1(["start script"]) --> S2["ask email and password"]
    S2 -- "email = new" --> SN["name, email, password twice:<br/>create the account and users/uid profile"]
    SN --> S3
    S2 --> S3{"login OK?<br/>(3 tries)"}
    S3 -- no --> S4(["stop: login failed"])
    S3 -- yes --> S5["start the server<br/>local network on if not 127.0.0.1"]
    S5 --> S6{"--no-tunnel or --auth none?"}
    S6 -- no --> S7["start cloudflared,<br/>wait for 'Registered tunnel connection'"]
    S6 -- yes --> S8
    S7 --> S8["write users/uid/backends/id<br/>lastSeen = Firebase time"]
    S8 --> S9["every 30 s: write again"]
    S9 --> S9
    SW(["local or tunnel on/off<br/>(terminal or app)"]) --> SW2["stop or start it for real,<br/>write the record, send access to every app"]
    STOP(["Ctrl+C"]) --> STOP2["stop cloudflared, delete the record"]

    A1(["app: setup chosen"]) --> A2["read users/uid/backends live,<br/>delete records past expireAt"]
    A2 --> A3["drop records with lastSeen older than 90 s"]
    A3 --> A4{"setup?"}
    A4 -- "Laptop over Wi-Fi" --> A5{"local address on<br/>the same network?"}
    A5 -- yes --> A6["try local address"]
    A5 -- no --> A7["hide it, add a note"]
    A4 -- "Laptop browser" --> A8["try 127.0.0.1"]
    A6 --> A9["try the tunnel if it runs"]
    A7 --> A9
    A8 --> A9
    A9 --> A10["GET /health on each, 3 s"]
    A10 --> A11{"how many backends answered?"}
    A11 -- "exactly one" --> A12(["connect by itself"])
    A11 -- "more" --> A13(["show the list, user taps one"])
    A11 -- "none" --> A14(["Scan QR or Enter address"])
```

> **Exercise 7.** In 7.2, the app checks the subnet *and* calls `/health`. Give a network where the subnet
> check says yes but `/health` fails, and one device where the app cannot do the subnet check at all.

---

## Summary: which diagram to show for which question

| Question in a viva or demo | Show |
|---|---|
| "What classes does the app have?" | 1.1 |
| "What happens when I open the app?" | 1.2 |
| "How is the server built?" | 2.1, 2.2 |
| "How do you capture packets, and without root?" | 3.1, 3.2 |
| "What do you store, and where?" | table in Part 4, 4.1, 4.2 |
| "How does a packet get to the chart?" | 5.2 (with 5.1 for the data shapes) |
| "How does the IDS work?" | 6.1 for the parts, 6.2 and 6.3 for the steps |
| "How does the phone find the laptop without an IP address?" | 7.2, with 7.1 for the parts |
