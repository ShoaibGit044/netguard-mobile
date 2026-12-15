# Changelog

## 2.3.1 (14 December 2026)

App version `2.3.1+5`. Fixes found on a real phone:
- **Scan QR: the camera did not open ("genericError").** Tapping from Suggested to Enter address slides
  past the Scan QR page, which started the camera and its permission request for a moment and then closed
  it; the next start failed. The camera now runs only while Scan QR is the chosen tab, stops when you
  leave, starts again when you come back to the app, and the message has a **Try again** button and the
  real reason.
- **Enter address: Secure tunnel stayed on for a laptop address.** The app then spoke https to the
  backend (the backend printed "Invalid HTTP request received"). The switch is now off and locked for an
  IP address or localhost; it is only for a tunnel name. "Save anyway" keeps the switch's value.
- **Backend: virtual machine cards are left out.** VirtualBox's 192.168.56.1 (also VMware, Hyper-V, WSL,
  Docker) was shown and saved as a local address, but a phone can never reach it. The hotspot card
  (Wi-Fi Direct Virtual Adapter) is kept.
- **Backend: when cloudflared stops, its last problem line is printed** instead of only the exit code
  (every line that is not plain information, e.g. "failed to request quick Tunnel: ... context deadline
  exceeded", which means Cloudflare did not answer in time; type `tunnel on` again).
- **Backend: a second backend on the same port is refused** before the login. Windows let the browser
  backend listen on 127.0.0.1:8765 while the Wi-Fi backend listened on 0.0.0.0:8765, and requests then
  reached either one.
- **Scan QR still failed on the phone (16 Dec): "Attempt to invoke virtual method 'pk2 jk2.a(cb)' on a
  null object reference".** The release build's shrinker (R8) had removed the constructors of the ML Kit
  registrar classes, which ML Kit creates by reflection, so it found no barcode scanner. New
  `app/android/app/proguard-rules.pro` keeps them. The short names were read back with the build's
  `mapping.txt`; the APK was checked with `apkanalyzer`. Rebuilt APK, same version 2.3.1+5.
- Tests: backend 179 (+3 emulator), Flutter 79, rules 28.

Backend sign-up:

- **New users can create their account in the backend window.** At the login prompt, type `new` as the
  email: the backend asks for a name, an email and the password twice, creates the Firebase account
  (`accounts:signUp`, the same kind the app's Register screen makes), logs in with it and writes the
  profile `users/{uid}` with role `user` and `createdAt` = Firebase time. Before, a new user had to
  register in the app first, which was not possible in setup 3 (the app in Chrome is served by the backend).
- The profile is only created, never overwritten (`currentDocument.exists = false`). The Firestore rules did
  not change: the existing `users/{uid}` create rule already demands role `user`, the token's email and
  Firebase time, so nothing new needs deploying.
- If the profile write fails, the account still works; the app writes the profile on its first login.
- The sign-up itself needs no new app: the account is a normal Firebase account.

## 2.3.0 (14 December 2026)

App version `2.3.0+4`. Details: `docs/backend_discovery.md`.

**The app finds the backend by itself**
- The backend asks for the NetGuard email and password at start (Firebase REST login, no service-account
  key) and saves where it can be reached in `users/{uid}/backends/{id}`: local addresses with their subnet
  size, the tunnel address, and `lastSeen` (Firebase time) every 30 s. A normal stop deletes the record;
  `expireAt` lets the app clean up after a crash: it deletes the user's records whose `expireAt` has passed
  (a Firestore TTL policy would need the paid Blaze plan).
- The Cloudflare quick tunnel starts with the backend (`--no-tunnel` / `-NoTunnel` to skip it, never with
  `--auth none`). Its address is saved only after cloudflared has registered it, so DNS finds it.
- App: the pairing screen has a new first tab, **Suggested**. It lists the running backends of this account
  for the chosen setup (local addresses only on the same network, then the tunnel), checks each with
  `/health`, and connects by itself when exactly one answers. Choosing "Laptop browser" also opens it.
- Two switches, **Local network** and **Tunnel**, in the backend's terminal (`local on|off`,
  `tunnel on|off`, `status`, `help`) and in the app (Settings > Backend access). Off stops it for real:
  network clients get 403, cloudflared is stopped, and the Firebase record changes at once.
- A logged-in backend accepts only its own account.
- New flags `--account ask|none` and `--no-tunnel`; new WebSocket action `set_access` / `get_access`,
  new message `access`, and `access` in hello and `/health`. Protocol version stays 1.
- The backend runs uvicorn with `proxy_headers=False` (cloudflared's `X-Forwarded-For` made tunnel visitors
  look like network devices).
- Firestore rules for `backends` (owner only, Firebase time in `lastSeen`, only `trycloudflare.com`
  addresses, no addresses for a switched-off part). **Deployed on 2026-12-14.**
- Termux (setup 1) starts with `--account none --no-tunnel`: the app on the phone always uses 127.0.0.1.
- Tests: backend 171 (+2 that run in the Firebase emulators), Flutter 78, Firestore rules 26.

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
