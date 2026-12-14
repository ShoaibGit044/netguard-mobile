# Changelog

## 2.2.0 (12 December 2026)

App version `2.2.0+3` (`app/pubspec.yaml`); the APK and the web app show 2.2.0.

**Folders**
- The Flutter app folder is now `app/`. On this laptop the project moved to
  `E:\mobileapplicationdevelopment\project\NetGuard_Project\netguard_code\netguard`. CI, `.gitignore`, the
  start scripts and all docs use the new names.

**Intrusion detection (IDS)**
- Three layers in `backend/ids/`: header rules (port scan, host sweep, SYN flood, ICMP flood, ARP spoofing,
  new device), payload signatures (SQL injection, command injection, directory traversal, attack-tool user
  agents, HTTP Basic Auth in clear text, EICAR) and an anomaly score per interval.
- Optional engines in `backend/requirements-ids.txt` (yara-x, scikit-learn, PyOD). Without them the backend
  uses built-in fallbacks (Python `re`, robust z-score); `requirements.txt` and CI did not change.
- The scapy capture now also passes ARP packets and the packet payload (max 4096 bytes) to the IDS. The
  payload is never put in a snapshot, the packet list or Firestore, and alerts never contain matched text.
- New flags `--ids`, `--ids-model`, `--rules-dir`, `--ids-warmup`. New WebSocket actions `get_alerts`,
  `reset_ids_baseline`, `simulate_attack` (fake traffic only). New fields: `ids_capabilities` (hello, source,
  /health), `ids` (snapshot), `alert_ids` (packet list). Protocol version stays 1.
- App: Alerts page, IDS card on Home, red ring on the topology map for devices with a high alert in the last
  2 minutes, Settings buttons "Re-learn normal traffic" and (fake traffic only) four test attacks. Fake
  alerts always carry a "Simulated" tag.
- Saved sessions store `alertCount` and `highAlertCount` (optional, checked by the Firestore rules).
- `docs/ids_demo.md`: fake and real attack demo and the honest limits.
- `workbooks/05_class_and_functional_diagrams.md`: class and functional diagrams for the front end, back end,
  capturing, storing, traffic flow and the IDS.

## 2.0.1 (11 December 2026)

- New toggle on Home, "Traffic source": **Real traffic** or **Fake (test)**. The backend switches its
  source while it runs (`set_source` message, `capture/switcher.py`), clears the old numbers and tells
  every connected app. If real capture cannot start, the app shows why and fake traffic keeps running.

- The computer running the backend now shows on the topology map as "This computer (runs NetGuard)"
  instead of a guess such as "Phone or tablet" (Windows Wi-Fi cards often use a random MAC address).
- Simulation mode (`--source simulate`) now shows a notice on every page, not only on Home, so fake
  traffic is never taken for a real capture.
- Run commands in the README and workbooks now use real capture; simulation is marked "tests only".

## 2.0.0 (December 2026)

**Setups and connection**
- First-run setup screen for the three ways to run NetGuard: rooted phone, laptop + phone, laptop browser.
- QR pairing for laptop + phone: the backend finds its own IPv4 addresses and shows a QR code at `/pair`;
  the app scans it with the camera, tries each address with `/health`, and saves the first that answers.
  Manual entry with validation stays as a backup.
- The backend can serve the Flutter web build itself (`--web-dir`), so the browser setup is one command.
- Start scripts for each setup (`scripts/`): Administrator/Npcap checks, firewall rule, correct flags.
- `--list-ifaces` shows which network card is captured; the start-up line names it.

**New features**
- Saved sessions in Firestore (create, list, rename, delete), with an optional GPS location tag.
- Device details sheet with the owner and country of internet servers (ipwho.is lookup, cached).
- Light and dark themes (or follow the phone), app icon and splash screen.

**Quality**
- Design system in `lib/theme.dart`: interface colours come from the theme (`context.good`, `context.muted` ...);
  fixed data colours (protocols, device roles) are in `lib/utils/colors.dart`, the heatmap scale in `heatmap.dart`.
  The only literal colours left in widgets are black icons on coloured discs (for contrast) and the selection ring.
- Shared empty, loading and error views.
- Tests: 79 backend tests, unit + widget tests for the app, Firestore rules tests in the emulator.
- GitHub Actions pipeline: backend tests, flutter analyze/test, APK and web build, rules tests.
- Lint rules (`analysis_options.yaml`).

**Removed**
- Saving every raw snapshot to Firestore (replaced by session summaries).

## 1.x (November to December 2026)
- Backend with scapy, /proc/net and simulator sources, capture filter and capture on/off.
- App with login, one page per graph, live packets with Wireshark-style filter and details,
  top talkers with in/out, adjacency heatmap, topology map with device types.
