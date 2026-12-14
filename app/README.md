# NetGuard app (Flutter)

Android and web app that shows the backend's live traffic and intrusion alerts. Version 2.3.1 (build 5).

`lib/firebase_options.dart` and the `android/` and `web/` folders are not in the zip on purpose: they are
made on your machine. Copy `lib/`, `test/`, `assets/`, `pubspec.yaml` and `analysis_options.yaml` over an
existing project, and keep those.

## First build (once)

    flutter create . --platforms=android,web     # only if android/ or web/ is missing
    flutter pub get
    flutterfire configure                        # project netguard-a991d, tick android AND web
    dart run flutter_launcher_icons              # app icon (Lecture 11)
    dart run flutter_native_splash:create        # splash screen (Lecture 11)

Then open `android/app/src/main/AndroidManifest.xml` and make sure it has, above `<application`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
```

and inside the `<application ...>` tag: `android:usesCleartextTraffic="true"` (needed for `ws://` on Wi-Fi).
The camera permission for QR scanning is added by the mobile_scanner plugin itself.
Keep the `org.gradle.jvmargs` memory lines in `android/gradle.properties` from the first setup.

Run: `flutter run` (phone) or `flutter run -d chrome` (browser). Release APK: `flutter build apk --release`.

## Screens (go_router, `lib/router.dart`)

| Route | Screen |
|---|---|
| `/login`, `/register` | Firebase email/password, validated forms |
| `/setup` | first run: pick one of the three setups (docs/setups.md) |
| `/pair` | setups 2 and 3: **Suggested** (backends found through Firebase, 2.3), **Scan QR** (camera) or **Enter address** (form), each checked with /health |
| `/` | Home: link status, live numbers, Save session, a tile for every page |
| `/throughput`, `/protocols` | line chart; pie or stacked bars |
| `/talkers` | data and packets split into Total / In / Out, sort, filter, search; tap a row for details |
| `/packets`, `/packet/:no` | Wireshark-style filter, Capture ON/OFF, scrollable table, packet layers + hex dump |
| `/heatmap`, `/topology` | adjacency matrix; network map with device-type icons |
| `/sessions`, `/sessions/:id` | saved sessions from Firestore; tabs Summary / Devices / Protocols, rename, delete |
| `/alerts` | IDS alerts with severity and the layer that raised them (2.2) |
| `/settings`, `/users` | settings (theme, interval, Find backends, Backend access switches, IDS, reset); registered users (Owner only) |

## Course topics used

| Lecture / lab | Where |
|---|---|
| Widgets, layouts, Card, ListView, Stack | every page; Stack on the QR scanner |
| Stateless/Stateful, forms, TextEditingController | login, register, pairing form, session dialogs |
| ThemeData, ColorScheme.fromSeed, light/dark switch | `lib/theme.dart`, Settings > Appearance |
| DataTable, SelectableText | session devices tab; packet details |
| TabBar, Hero, bottom navigation | pairing and session tabs; setup and session icons; footer bar |
| Lecture 11: launcher icon, splash | `assets/branding`, pubspec config |
| Lecture 12: go_router, passing data, path parameters | `lib/router.dart` (`/packet/:no`, `/sessions/:id`) |
| Lecture 13: shared_preferences | `services/settings_service.dart`, `services/device_type_store.dart` |
| Lecture 16: http, JSON, FutureBuilder | /health check, IP owner lookup (`services/ip_info_service.dart`) |
| Lecture 17: Firebase Auth, Firestore CRUD, StreamBuilder | auth, users, sessions |
| Lecture 18: camera | QR pairing (`screens/pair_screen.dart`) |
| Lecture 19: GPS | "Tag with my location" when saving a session (`services/location_service.dart`) |

## Tests

    flutter test                     # unit + widget tests
    flutter analyze

79 tests (2026-12-14). `test/unit` checks the logic (parsing, history, filter, sorting, sessions, pairing, settings,
IDS alerts, backend suggestions and the same-network check) against
30 real snapshots from the Python backend. `test/widget` checks screens (packet details, heatmap,
top talkers sorting, setup choice, themes). GitHub Actions runs them on every push (`.github/workflows/ci.yml`).

## Folder map

    lib/models     data and pure logic (no Flutter): history, filter, sessions, pairing, settings
    lib/services   Firebase, WebSocket, health check, sessions, IP lookup, GPS, backend directory, the shared TrafficController
    lib/screens    one file per page
    lib/widgets    charts, tables, sheets and dialogs used by the pages
    lib/utils      formatting, colours, device types, layout
    lib/router.dart, lib/theme.dart, lib/app.dart, lib/main.dart
