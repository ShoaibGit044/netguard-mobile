# Changelog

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
