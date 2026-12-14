# Workbook 1 — The Flutter UI and its Design

NetGuard Mobile 2.0 · `app/` · Flutter 3.47 / Dart 3.13 · Android + Web

This workbook walks through the app the way a user meets it: from `main()` to the login screen,
through the first-run setup, into the shell with its nine pages. Each part explains **what you see**,
**which file builds it**, and **why it is designed that way**. Each part ends with exercises.

---

## Part 0 — The map of the app

```
app/lib/
├── main.dart              start Firebase, load settings, runApp
├── app.dart               MaterialApp.router + light/dark theme switch
├── router.dart            every route + the login/setup redirect
├── theme.dart             THE DESIGN SYSTEM (one seed colour, two themes, named colours)
├── firebase_options.dart  Firebase keys (generated per machine, not committed)
├── models/      pure Dart data + logic (no widgets): Snapshot, TrafficHistory, AppSettings ...
├── services/    talk to the outside world: WebSocket, Firebase, http, GPS, shared_preferences
├── screens/     one file per page
├── widgets/     the charts, tables, sheets and dialogs the pages are made of
└── utils/       formatting, colours, device icons, graph layout
```

**Rule of the codebase:** screens never talk to Firebase, the network or `shared_preferences`
directly. They call a service through `AppServices.<name>` (see `services/app_services.dart`).
Models hold no Flutter code, which is why 30 unit tests can check them without a phone.

---

## Part 1 — Start-up: `main.dart` → `app.dart`

```dart
WidgetsFlutterBinding.ensureInitialized();
try { await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform); }
catch (e) { startupError = 'Firebase could not start ...'; }
await AppServices.init();          // loads settings + device types from shared_preferences
runApp(NetGuardApp(startupError: startupError));
```

`NetGuardApp` (in `app.dart`) has two faces:

| Firebase started? | What is built |
|---|---|
| No | a plain `MaterialApp` with `_StartupErrorScreen` — a readable message instead of a crash |
| Yes | `MaterialApp.router` wrapped in a `ValueListenableBuilder<AppSettings>` |

The `ValueListenableBuilder` listens to `AppServices.settings`. When the user picks *Light* or
*Dark* in Settings, the value changes, the builder re-runs, and `themeMode:` changes —
**the whole app re-themes live without a restart.**

**Design idea — fail softly.** A missing `firebase_options.dart` or no internet must not show a red
error screen; the user gets one sentence telling them what to do.

> **Exercise 1.1** Rename `firebase_options.dart` temporarily and run the tests:
> `test/widget_test.dart` checks exactly this startup error screen. Why is it tested?

---

## Part 2 — The design system: `theme.dart` + `utils/colors.dart`

The visual identity is built from **one seed colour** and a handful of hand-picked surfaces.

| Token | Light | Dark | Used for |
|---|---|---|---|
| `seedColor` | `#0288D1` network blue | (same seed) | `ColorScheme.fromSeed` generates every Material colour |
| page background | `#F4F7FB` cool grey-white | `#0E1621` deep navy | `scaffoldBackgroundColor`, app bar |
| card | white, elevation 1 | `#16202D`, elevation 0 | every `Card` |
| primary (dark) | from seed | `#4FC3F7` light cyan | buttons, icons, selected nav item |
| input fill | white | `#111B27` | all `TextFormField`s |

Shapes are consistent: **cards 14 px radius, inputs and buttons 10 px**, buttons have generous
padding (18×14). Snackbars float. App bars are flat (`elevation: 0`, no tint).

### Named colours — `extension AppColors on BuildContext`

Instead of hard-coding colours, widgets ask the context:

```dart
context.muted      // secondary text, hints
context.soft       // labels slightly weaker than body text
context.good       // green: Connected   (#69F0AE dark / #2E7D32 light)
context.warn       // amber: Connecting / warnings
context.bad        // red:   Disconnected / errors (colorScheme.error)
context.tableHeader, context.gridLine
```

Each one returns a different shade in light and dark mode, so contrast stays readable in both.
(`test/widget/theme_test.dart` checks that `good` really differs between themes.)

### Data colours — `utils/colors.dart`

* **One fixed colour per protocol** (TCP cyan, UDP purple, DNS orange, HTTP green, HTTPS teal,
  ICMP red, OTHER grey). The same protocol has the same colour in the pie chart, the stacked bars,
  the packet table tint and the packet details — the user learns the colours once.
* **Roles on the topology map:** gateway orange, local device cyan, remote server purple.
* **Heatmap scale:** a 9-step yellow → green → dark-blue scale ("darker = more traffic").

### The branding

`assets/branding/` holds the shield icon and splash images. `flutter_launcher_icons` and
`flutter_native_splash` (configured at the bottom of `pubspec.yaml`) generate the Android launcher
icon (adaptive, navy background) and the splash screen for light and dark mode.

> **Exercise 2.1** Change `seedColor` to `Colors.deepPurple` and hot-reload. Which parts change and
> which stay (hint: protocol colours are fixed on purpose)?
> **Exercise 2.2** Find three widgets that use `context.muted`. Why is this better than `Colors.grey`?

---

## Part 3 — Navigation: `router.dart` (go_router)

### The guard (`redirect`)

```
not signed in            → /login   (unless already on /login or /register)
signed in, no setup yet  → /setup   (unless on /setup or /pair)
signed in, on /login     → /
otherwise                → stay
```

`refreshListenable` merges the Firebase auth stream and the settings notifier, so the redirect is
re-checked automatically when the user logs in, logs out, or finishes setup — no screen needs to
navigate by hand after login.

### Route table

| Kind | Paths | Notes |
|---|---|---|
| Auth | `/login`, `/register` | full screens |
| First run | `/setup`, `/pair` | full screens |
| Pushed on top | `/settings`, `/users`, `/sessions/:id`, `/packet/:no` | path parameters; `/packet/:no` also passes the row through `state.extra` |
| **Inside the shell** | `/`, `/throughput`, `/protocols`, `/talkers`, `/packets`, `/heatmap`, `/topology`, `/alerts`, `/sessions` | `ShellRoute` → `AppShell`; `NoTransitionPage` so switching tabs is instant |

> **Exercise 3.1** Why does `/packet/:no` accept both a path number and `extra`? (Look at
> `PacketDetailScreen`: if the app is reloaded on the web, `extra` is lost and it falls back to
> `history.findPacket(no)`.)

---

## Part 4 — Screens before the shell

### 4.1 Login & Register (`login_screen.dart`, `register_screen.dart`)

Centered column, max-width card-less layout: shield logo, title *NetGuard Mobile*, subtitle
*Real-time network traffic visualizer*, a `Form` with validated `TextFormField`s, a full-width
`FilledButton`, and a text link. Validators give short messages (*Enter a valid email*,
*Enter your password*, *min 6 characters*). Firebase errors are translated by
`AuthService.friendlyError` (*Wrong email or password.*, *No internet connection.* …).

### 4.2 Setup (`setup_screen.dart`)

Three large `_SetupCard`s — *This phone (rooted)*, *Laptop over Wi-Fi*, *Laptop browser* — each
with a `Hero` icon, a short description and `_Pill` tags. The current choice is marked. Since version 2.3
both laptop setups go to `/pair` (where the Suggested tab looks for the backend); *This phone* connects to
`127.0.0.1:8765` and goes home.

### 4.3 Pair (`pair_screen.dart`) — three tabs (`TabBar`)

| Tab | How |
|---|---|
| **Suggested** (2.3, `widgets/suggested_backends.dart`) | a live Firestore list of the backends running under this account (`BackendDirectory.watch`). `planSuggestions` picks the addresses for the setup (local ones only on the same network, then the tunnel); each is tried with `/health` (3 s). Exactly one backend answers → it connects by itself. Each card shows its routes with a spinner, a tick or a block icon, and notes such as "10.120.11.90 is on another network than this device". |
| **Scan QR** | `MobileScanner` camera view inside a `Stack` with a frame overlay. The QR text `netguard://pair?v=1&h=…&p=…&n=…&alt=…` is parsed by `PairingCode.parse`. **2.3.1:** the camera (`autoStart: false`) starts only while this tab is the chosen one (`DefaultTabController` listener) and after the app comes back (`WidgetsBindingObserver`); the error view has a **Try again** button. Before, sliding past the tab started and cut off the camera, which gave *genericError*. |
| **Enter address** | a `Form` with host + port, validated by `validateHost` / `validatePort` (e.g. `300.1.1.1` → *Each part of an IP address is 0 to 255*). **2.3.1:** the Secure tunnel switch is off and locked for an IP address or localhost (`isNetworkAddress`), so a laptop address is never tried with https. |

Before saving, every candidate address (main + alternatives) is tried with `GET /health`; the first
that answers wins. **Design idea: no typing of IP addresses, no `ipconfig`.**

---

## Part 5 — The shell: `screens/app_shell.dart`

Every signed-in page sits in the same frame:

```
┌──────────────────────────────────────────────┐
│ [shield|←]  Page title       [👥] [⚙] [⎋]    │  AppBar  (👥 only for the Owner)
├──────────────────────────────────────────────┤
│ ⓘ Fake traffic (test mode): this is not ...  │  _FakeTrafficNotice (only in fake mode)
├──────────────────────────────────────────────┤
│                                              │
│                 page content                 │  child from the ShellRoute
│                                              │
├──────────────────────────────────────────────┤
│ ● Connected - Laptop over Wi-Fi - SHOAIB-PC  │  _StatusLine  (live)
│   - 85 pkt/s - 410 Kbps - Capture ON         │
├──────────────────────────────────────────────┤
│ Home Throughput Protocols Talkers Packets ⇢  │  _Footer: horizontally scrolling nav bar
└──────────────────────────────────────────────┘
```

* `initState` → `AppServices.traffic.start()` (opens the WebSocket); `dispose` → `stop()`.
  **The live link exists exactly as long as the signed-in screens are visible.**
* `navPages` (9 entries; **Alerts** added 2026-12-12) is the single source of truth for the footer *and* the Home tiles.
* The footer is a horizontal `ListView` of 78 px items; when the route changes it auto-scrolls the
  selected item into the middle (`_scrollToSelected`). This keeps 9 tabs usable on a narrow phone.
* The status dot uses the semantic colours: green / amber / red.
* **Fake traffic notice (added 2026-12-11).** While the backend sends made-up traffic
  (`AppServices.connection.backendSource == 'simulate'`), a thin amber strip sits above every page.
  The body is a `Column` of the notice and `Expanded(child: page)`, so the page keeps the rest of the
  height. This came from a real demo: fake data shown only as a small line on Home was taken for a
  real capture.

---

## Part 6 — The nine pages

| Page | File | Main widget(s) | What to notice in the design |
|---|---|---|---|
| **Home** | `home_screen.dart` | `SourceBadge`, **`TrafficSourceToggle`**, 4 × `_Stat` cards, **`IdsCard`**, buttons, page tiles | "Traffic source" switch **Real traffic / Fake (test)** (see 6.1); IDS card (see 6.2); tile grid is 2 columns on phones, 3 at ≥700 px (`LayoutBuilder`) |
| **Throughput** | `chart_pages.dart` → `widgets/throughput_chart.dart` | fl_chart `LineChart` (area) | `SegmentedButton` switches Kbps ↔ pkt/s; last 60 snapshots |
| **Protocols** | `widgets/breakdown_chart.dart` | `PieChart` or stacked `BarChart` | two switches: Protocol ↔ Device, pie ↔ stacked (Settings) |
| **Talkers** | `widgets/talkers_table.dart` | sortable table | Total / In / Out, *Now* vs *Total*, tap column to sort, search; tap row → `device_sheet.dart` |
| **Packets** | `packets_page.dart`, `packet_filter_bar.dart`, `packet_list.dart`, `packet_details.dart` | Wireshark-style | rows tinted by protocol colour; **≥720 px: details under the table; phone: push `/packet/:no`** |
| **Heatmap** | `widgets/heatmap.dart` | custom grid | adjacency matrix V1…Vn, size 4/6/8 via `SegmentedButton`, colour scale legend |
| **Topology** | `widgets/topology_map.dart` | `CustomPaint` (fixed, no zoom) | router centre, local ring, remote outer ring; line width = traffic; **node size by device type** (`nodeRadius` in `utils/device_types.dart`: router 22 › server/computer 17 › dns/tv 16 › virtual 15 › printer 14 › phone/pi/unknown 13 › IoT 11); tap a node (hit area = its size + 12 px); **red ring** = a high IDS alert from this device in the last 2 minutes (6.2) |
| **Alerts** | `alerts_page.dart` → `widgets/ids_widgets.dart` (`AlertsView`, `AlertTile`) | list newest first | severity chips filter, grey **Simulated** tag, tap for a details sheet, empty state explains the three layers (6.2) |
| **Sessions** | `sessions_page.dart`, `session_detail_screen.dart` | `StreamBuilder` on Firestore | `Hero` icon into details; detail tabs Summary / Devices (`DataTable`) / Protocols |

Plus: **Settings** (`settings_screen.dart`, grouped in `SectionCard`s: setup & pairing, Test
connection, interval, rows, **intrusion detection**, chart type, theme, clear charts, reset) and **Registered users**
(`registered_users_screen.dart`, Owner only).

### 6.1 The traffic source toggle — `widgets/traffic_source_toggle.dart` (added 2026-12-11)

```
Traffic source
┌──────────────────┬──────────────┐
│ 📶 Real traffic  │ 🧪 Fake (test)│   SegmentedButton<bool>
└──────────────────┴──────────────┘
Packets from the network card of the computer running the backend.
```

* A `StatelessWidget` inside Home's `ListenableBuilder`, so it redraws with every change of
  `TrafficController`.
* Hidden until the app is connected and the backend has said which mode it is in (`sourceMode`).
* `onSelectionChanged` → `TrafficController.switchSource(fake: …)` → the `set_source` message.
  While the answer is on its way the button is disabled and a small spinner shows (`switchingSource`).
* Not connected → `SnackBar` "Not connected to the backend …".
* The backend could not start real capture (no Npcap / no rights) → the reason in red
  (`context.bad`) under the button; fake traffic keeps running.
* An older backend without the feature → one grey line instead of the button.
* After a switch the charts start empty (`TrafficController._onSourceMode` calls `_clearAll()`),
  because real and fake numbers must not mix. The topology then shows the laptop as
  **"This computer (runs NetGuard)"** in real mode.

> **Exercise 6.1** Why is the toggle's state read from the backend's answer and not set at once when
> the user taps? (Hint: two apps can be connected, and real capture may fail.)

### 6.2 Intrusion detection in the app (added 2026-12-12)

Three places, all fed by `TrafficController.ids` and `TrafficController.alerts`:

```
Home: IdsCard                                   Alerts page: AlertsView
┌───────────────────────────────────────┐       [All (4)] [High (1)] [Medium (2)] [Low (0)] [Info (1)]
│ 🛡 Intrusion detection    Open alerts │       ┌───────────────────────────────────────┐
│ Learning normal traffic: 34 of 60     │       │ 10:02:11 [HIGH] Header rules  Simulated│
│ ▓▓▓▓▓▓▓▓▓▓▓░░░░░░░░                   │       │ Port scan                             │
│ Anomaly score  Alerts  High           │       │ 192.168.1.66 -> 192.168.1.10          │
│ -              4       1              │       └───────────────────────────────────────┘
│ ● Header rules: active (built-in)     │         tap → bottom sheet with every field
│ ● Payload signatures: active (yara-x) │
│ ● Anomaly score: active (pyod)        │
└───────────────────────────────────────┘
```

* **Design:** the existing cards and chips, the theme's `context.bad` (high), `context.warn` (medium),
  primary (low) and muted (info). No flashing, glow or animation: a security screen must stay calm and
  readable. The progress bar while learning is a plain `LinearProgressIndicator` with a value.
* **Honesty:** every alert from fake traffic carries the grey outlined **Simulated** tag, in the list and in
  the details sheet. A missing `simulated` field counts as *not* simulated.
* **Pure widgets:** `IdsCard` and `AlertsView` get their data as parameters, so the widget tests build them
  without Firebase or a WebSocket. `AlertsPage` only connects them to `AppServices`.
* **Topology:** `TopologyMap(alertIps: traffic.recentHighAlertIps)` draws a 3 px ring in `context.bad`
  around those devices and adds a legend entry; the device list says "high alert".
* **Settings → Intrusion detection:** "Re-learn normal traffic" (`reset_ids_baseline`). With fake traffic
  only, four test attack buttons (`simulate_attack`: port scan, SYN flood, SQL injection + EICAR, ARP
  spoofing). Answers come back as `SnackBar`s through `ConnectionService.idsNotes`.
* **Older backend:** no `ids_capabilities` and no `ids` → the card and the Alerts page say "This backend has
  no intrusion detection" instead of showing zeros.

> **Exercise 6.2** Why does `TrafficController.replaceAlerts` replace the whole list instead of merging,
> when the `alerts` answer arrives after a reconnect? (Hint: what happens to alert ids when the backend restarts?)

### 6.3 Finding the backend and its switches (added 2026-12-14, version 2.3)

* **Suggested tab** (Part 4.3). It re-plans every 15 s and on every Firestore change, so a stopped backend
  drops out after 90 s. Addresses already checked keep their result, so the 30-second heartbeat of a
  backend does not start every check again (a "signature" of ids and addresses decides).
* **Settings > Backend access** (`_BackendAccessSettings` in `settings_screen.dart`): two `SwitchListTile`s,
  *Local network* and *Tunnel*, fed by `ConnectionService.accessStates` inside a `ListenableBuilder`, so they
  also update when someone types `tunnel off` in the backend's window. Turning off the route the app itself
  uses opens an `AlertDialog` first ("Disconnect this app?").
* "Pair again" in Settings is now **Find backends** and is offered for both laptop setups.

> **Exercise 6.3** The Suggested tab merges "This computer" into a backend's card only after `/health` on
> 127.0.0.1 answers with a `backend_id`. Why can the app not match them before that?

### Responsive design
1. **Phone-first layouts that adapt with `LayoutBuilder` breakpoints** (700 px for tiles, 720 px for
   the packet split view) instead of separate phone/web code.
2. **Desktop enlargement — `widgets/ui_scale.dart` (added 2026-12-06).** The app is designed for a
   window up to 1280 × 760. On a bigger window `UiScale` (installed in `MaterialApp.builder` in
   `app.dart`) lays every page out for *window ÷ scale* and draws it *scale* times bigger, like the
   browser's own zoom:
   `scale = clamp(min(width / 1280, height / 760), 1.0, 2.0)`.
   Phones and laptops get 1.0 (no change); a 1920 × 910 window gets 1.2; 2560 × 1520 gets 2.0.
   Text stays sharp and taps still land correctly. Dialogs are enlarged too, because they live inside the same Navigator.
3. **Charts fill the page height.** `chart_pages.dart` measures the room with `LayoutBuilder` and
   passes `chartHeight` (Throughput 160–700 px, Protocols 170–600 px; the pie radius grows with it)
   and `mapHeight` to the topology map (square on phones, as tall as the page on wide windows).
4. **Tables stretch.** The Top-talkers columns are multiplied by one `stretch` factor so the table
   fills a wide window; on a phone it keeps its base widths and scrolls sideways.
5. The heatmap cells grow up to 64 px and the matrix is centred.

### Shared states — `widgets/state_views.dart`
`EmptyView`, `LoadingView`, `ErrorView` give every page the same look when there is no data yet.

> **Exercise 6.1** Open the web build at full width and then narrow the window below 720 px on the
> Packets page. What changes when you click a packet?
> **Exercise 6.2** In `heatmap.dart`, follow `matrixSize` from the `SegmentedButton` to
> `history.trafficMatrix(size:)`. (This is where the bug fixed on 2026-12-06 lived — see the
> final list.)

---

## Part 7 — How pages redraw (state management)

NetGuard uses only Flutter's built-in tools — no Provider/Bloc:

| Tool | Where | Why |
|---|---|---|
| `ChangeNotifier` | `TrafficController` (`AppServices.traffic`) | one object owns live data; `notifyListeners()` after each snapshot |
| `ListenableBuilder` | shell, Home, every chart page | rebuilds only the part that shows live data |
| `ValueNotifier` + `ValueListenableBuilder` | `AppServices.settings` in `app.dart` | theme switch |
| `StreamBuilder` | Sessions, Registered users | Firestore live queries |
| `FutureBuilder` | device sheet (IP owner lookup) | one http request |
| `StatefulWidget` + `setState` | forms, segmented switches, heatmap size | local UI state |

> **Exercise 7.1** Draw the path: a snapshot arrives → which object calls `notifyListeners()` →
> which builders redraw? (Answer in Workbook 3.)

---

## Part 8 — Course topics shown in the UI

| Lecture / lab | Where to point at in a demo |
|---|---|
| Widgets, layouts, Card, ListView, Stack | every page; `Stack` over the QR camera |
| Forms, `TextEditingController`, validators | login, register, pair form, session dialogs |
| `ThemeData`, `ColorScheme.fromSeed`, light/dark | `theme.dart`, Settings → Appearance |
| `DataTable`, `SelectableText` | session Devices tab; packet details |
| `TabBar`, `Hero`, bottom navigation | pair & session tabs; setup & session icons; footer |
| L11 launcher icon + splash | `assets/branding`, `pubspec.yaml` |
| L12 go_router, path params, `extra` | `router.dart` |
| L13 shared_preferences | `settings_service.dart`, `device_type_store.dart` |
| L16 http + JSON + `FutureBuilder` | `/health` check, `ip_info_service.dart` (ipwho.is) |
| L17 Firebase Auth + Firestore CRUD + `StreamBuilder` | auth, users, sessions |
| L18 camera | QR pairing |
| L19 GPS | "Tag with my location" in `save_session_dialog.dart` |

---

## Part 9 — Testing the UI

| Command | Checks |
|---|---|
| `flutter analyze` | lint rules (`analysis_options.yaml`) — **0 issues** |
| `flutter test test/unit` | models & logic against 30 real backend snapshots |
| `flutter test test/widget` | packet layers + hex dump, heatmap size switch, talkers sort, setup cards, themes |
| `test/unit/layout_rules_test.dart` | desktop scale factor, node sizes by device type, `UiScale` logical size |
| `test/unit/traffic_source_test.dart` | hello with/without `can_switch_source`, a switch, a failed switch keeps the mode |
| `test/unit/ids_test.dart` | snapshots with and without `ids`, bad alert fields, `ids_capabilities`, alert list limits, red-ring rule |
| `test/unit/backend_directory_test.dart` | same-network check, records older than 90 s, the order of addresses per setup, "This computer" merge, best route, `access` messages |
| `test/widget/ids_widgets_test.dart` | Alerts page list, filter, details, empty states; Home IDS card learning / unusual / off / old backend / limited |
| `flutter test` | all **79 tests pass** (2026-12-14, 2.3.1; 63 on 2026-12-12, 46 on 2026-12-11, 43 on 2026-12-06) |
| `flutter build web --release` / `flutter build apk --release` | build checks (release APK 72.3 MB, 2026-12-11) |

> **Final exercise.** Add a fourth `_Stat` card on Home showing the number of saved sessions. Which
> service would you call, and which builder type would you use?
