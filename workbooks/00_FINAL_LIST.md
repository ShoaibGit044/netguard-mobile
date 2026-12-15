# NetGuard Mobile 2.0 — Final List (run & test report, 2026-12-06, updated 2026-12-14)

Repository: <https://github.com/ShoaibGit044/netguard-mobile> (public)
GitHub Actions CI on `main`: ✅ backend tests · ✅ Flutter analyze + tests + APK + web build · ✅ Firestore rules tests (CI pinned to Flutter 3.47.6: newer stable needs Android Gradle Plugin 9.1.1).

Machine: Windows 11 · Python 3.14.2 · Flutter 3.47.6 / Dart 3.13.5 · Node 26 · Java 17 · Npcap present.
Termux (setup 1) was **not** tested, as the project instructions say.

## A. Tests and checks

| # | Module | Command | Result |
|---|---|---|---|
| 1 | Backend unit + API + live server | `cd backend; ..\.venv\Scripts\python -m pytest -q` | ✅ **87 / 87 passed** on 2026-12-11 (older run; now 146, see row 14) |
| 2 | Backend live smoke: `/health`, `/pair.json`, `/ws` | simulator, auth none | ✅ hello + snapshots (≈50 packets, 10 endpoints each) |
| 3 | WebSocket commands live | ping, set_interval 2, set_interval 99, set_filter DNS, set_capture off/on, clear_filter | ✅ all replies as in `docs/api_contract.md`; DNS filter → only DNS counted |
| 4 | Capture cards | `main.py --list-ifaces` | ✅ default `Wi-Fi Intel AX200 192.168.0.100` |
| 5 | Flutter static analysis | `flutter analyze` | ✅ **No issues found** (after fixing 11 lint warnings) |
| 6 | Flutter unit + widget tests | `flutter test` | ✅ **46 / 46 passed** on 2026-12-11 (older run; now 63, see row 15; 3 added 2026-12-11; 3 failed at first and were fixed, see C; 7 new tests for the layout rules) |
| 7 | Firestore security rules (emulator) | `cd firebase/tests; npm install; npm test` | ✅ **19 / 19 passed** (older run; now 21, see row 16) |
| 8 | Web release build | `flutter build web --release` | ✅ built `app/build/web` |
| 9 | Setup 3 in the browser | backend `--web-dir`, open `localhost:8765` | ✅ app loads, Firebase starts, login + register screens, form validation messages |
| 10 | Android debug APK | `flutter build apk --debug` | ✅ built `app/build/app/outputs/flutter-apk/app-debug.apk` (debug build; first build ~18 min, rebuilt 2026-12-06 with the desktop/topology layout in 59 s; needs the TEMP fix in section D). Gradle prints a notice that some plugins should move to built-in Kotlin: informational, from the plugins, not this app |
| 10b | Android release APK (2026-12-11) | `flutter build apk --release` | ✅ built `app/build/app/outputs/flutter-apk/app-release.apk` (72.3 MB, with the real/fake toggle). The old debug APKs were moved to the Recycle Bin |
| 10c | Android release APK + web app, version **2.2.0 (build 3)** (2026-12-14) | `flutter build apk --release`, `flutter build web --release` | ✅ APK 72.4 MB at `app/build/app/outputs/flutter-apk/app-release.apk` (versionName 2.2.0, versionCode 3); web build in `app/build/web`; analyze clean, 63 / 63 tests |
| 11 | Screens after login, signed in by you, desktop 1920×910 and phone 375×812 | Home, Throughput, Protocols, Talkers, Packets, Heatmap, Topology, Settings | ✅ all render and update live |
| 12 | Save session → Saved sessions list → session details | Firestore, signed in | ❌ at first `permission-denied`; ✅ **works after deploying the repository rules** (2026-12-06): session "Session 6 Dec 19:35" saved (13 s, 382.3 KB, 719 packets, 10 devices) |
| 14 | **IDS (2026-12-12)** backend tests | `cd backend; ..\.venv\Scripts\python -m pytest -q -p no:cacheprovider` | ✅ **146 / 146 passed** (59 new IDS tests + live-server checks), 1 old Starlette warning |
| 14b | Backend **without** any optional IDS library (Rule 2/4 check) | fresh venv with only `requirements.txt` + pytest/httpx (no yara-x, yara, sklearn, pyod, not even numpy) | ✅ **139 passed, 1 skipped** (the yara-x-only test). 6 fewer tests because the per-engine tests only run for engines that are installed |
| 15 | IDS app checks | `flutter analyze`; `flutter test` | ✅ **No issues found**; ✅ **63 / 63 passed** (17 new) |
| 16 | IDS Firestore rules | `cd firebase/tests; npm test` (with the TEMP fix) | ✅ **21 / 21 passed** (2 new: alert counts, and they cannot be changed later) |
| 17 | IDS live `/health` | simulate mode, port 8779 | ✅ layers: rules built-in, signatures yara-x, anomaly pyod |
| 18 | IDS speed (this laptop) | small timing script | yara-x 0.007 ms and `re` 0.59 ms per 4 KB payload; anomaly score pyod 5.1 ms, sklearn 5.6 ms, z-score 0.01 ms per interval; 300 normal intervals gave 1 to 4 single unusual ones and **no** alarm |
| 19 | Workbook 4 diagrams | all 17 Mermaid blocks rendered with mermaid 11 in a browser | ✅ no errors (new: class diagram 5.5, sequence diagram 6.9) |
| 20 | **2.3 (2026-12-14)** backend tests | `cd backend; ..\.venv\Scripts\python -m pytest -q -p no:cacheprovider` | ✅ **171 passed, 2 skipped** (25 new in `test_presence.py`; the 2 skipped need the emulators, row 21) |
| 21 | 2.3 backend against the Firebase emulators | `firebase emulators:exec --only auth,firestore ... pytest test_presence_emulator.py` | ✅ **2 / 2 passed**: real login, record written under the real rules with Firebase time, another user refused, Local network off → 403 + addresses removed, tunnel-style request from 127.0.0.1 with `X-Forwarded-For` still allowed, record deleted on stop, wrong password refused |
| 22 | 2.3 Firestore rules | `cd firebase/tests; npm test` | ✅ **26 / 26 passed** (5 new for `backends`) |
| 23 | 2.3 app checks | `flutter analyze`; `flutter test` | ✅ **No issues found**; ✅ **78 / 78 passed** (15 new) |
| 24 | 2.3 real Cloudflare tunnel | backend with the default tunnel, simulate mode | ✅ tunnel starts, address passed on only after "Registered tunnel connection" (≈20 s); requests through the tunnel reach the backend. ❌ first run: tunnel visitors got 403 because uvicorn trusted `X-Forwarded-For` → fixed with `proxy_headers=False` (row 21 checks it). Not finished: a final 401 check through the tunnel, because Cloudflare then refused new quick tunnels (cloudflared exit code 1) after about 6 starts in a few minutes |
| 25 | 2.3 DNS on the university Wi-Fi | `Resolve-DnsName`, DNS over HTTPS | public DNS knows a new tunnel name ≈18 s after start; this Wi-Fi's DNS (192.168.1.1) still did not after 80 s → use mobile data or Android Private DNS (`docs/setups.md`) |
| 26 | 2.3 diagrams | all 33 Mermaid blocks of workbooks 4 and 5 rendered with mermaid 11 | ✅ no errors (new: workbook 5 Part 7, workbook 4 sequence 6.10 and the `BACKENDS` table) |
| 27 | **2.3.1 (2026-12-14)** sign-up in the backend window | backend pytest; emulator test; rules tests | ✅ backend **175 passed** (4 new); emulators **3 / 3** (new: a real sign-up whose profile passes the real rules, same email twice refused, no second profile write); rules **28 / 28** (2 new: Firebase time for createdAt, no overwrite of a profile). Rules unchanged, nothing to deploy |
| 28 | **2.3.1** fixes from the phone test | backend pytest; `flutter analyze`; `flutter test`; APK + web build | ✅ backend **177 passed** (2 new: virtual cards, cloudflared reason); ✅ analyze clean; ✅ **79 / 79** (1 new: secure switch); APK `2.3.1+5` |
| 13 | Real / fake traffic toggle (2026-12-11) | backend `--auth none` (real), WebSocket `set_source` simulate → real | ✅ real shows `192.168.1.29 This computer (runs NetGuard)` + router + Google servers; fake shows made-up devices; back to real works; backend **87 / 87** tests, Flutter **46 / 46** tests, analyze clean |

### IDS: optional engines on this laptop (2026-12-12)

| Engine | Installed? |
|---|---|
| yara-x (signatures) | ✅ yes |
| yara-python | ❌ no Python 3.14 wheel, not tested |
| scikit-learn 1.10.0 | ✅ yes |
| PyOD 3.6.9 (with numba 0.68.1) | ✅ yes |
| CI (Python 3.12) | none of them: the built-in `re` and z-score engines are tested there |

## B. Set up on this machine (files created)

| What | Where |
|---|---|
| Python virtual env + requirements + pytest/httpx | `netguard/.venv` (git-ignored) |
| Firebase options from your registered apps (read with `firebase apps:sdkconfig`, nothing created) | `app/lib/firebase_options.dart` |
| Android Firebase config | `app/android/app/google-services.json` |
| Platform folders | `app/android/`, `app/web/` (`flutter create`) |
| Android permissions (INTERNET, NETWORK_STATE, COARSE/FINE LOCATION), `usesCleartextTraffic`, label "NetGuard" | `android/app/src/main/AndroidManifest.xml` |
| Launcher icon + splash | generated by `flutter_launcher_icons` and `flutter_native_splash` |

## C. Changes to the code

| File | Change | Why |
|---|---|---|
| `lib/models/traffic_history.dart` | `trafficMatrix()` now picks its devices from the heaviest real links | **Bug:** with size 4 the matrix took the 4 busiest devices, which only talk to servers outside the top 4 → every cell 0 → *"Waiting for traffic between devices…"* while traffic was flowing |
| `test/widget/theme_test.dart` | `pumpAndSettle()` before comparing colours | MaterialApp animates between themes; the test read the colour mid-animation |
| `test/widget/packet_details_test.dart` | scroll to the TCP section before checking it | the lazy `ListView` had not built a card below the 800×600 test screen |
| `test/widget_test.dart`, `lib/router.dart` | removed unused imports | lint |
| 4 files (`home_screen`, `packets_page`, `packet_list`, `traffic_logic_test`) | `const` constructors (`dart fix`) | lint |
| **new** `lib/widgets/ui_scale.dart`, `lib/app.dart` | `UiScale`: enlarges the whole UI evenly on windows bigger than 1280×760 (up to 2×) | on a desktop browser every page was tiny and lost in empty space |
| `lib/screens/chart_pages.dart`, `widgets/throughput_chart.dart`, `widgets/breakdown_chart.dart` | charts take the page's height (`chartHeight`); pie radius grows with it; top axis label no longer overlaps | the throughput chart was a flat 160 px strip across the whole screen |
| `lib/widgets/topology_map.dart`, `utils/device_types.dart` | **zoom removed** (`InteractiveViewer` gone); **node size by device type** (`nodeRadius`); map sized to the page | your request |
| `lib/widgets/talkers_table.dart` | columns stretch to the window width | the table sat as a narrow column in the middle |
| `lib/widgets/heatmap.dart` | cells up to 64 px, matrix centred | the matrix was small and pushed to the left |
| **new** `test/unit/layout_rules_test.dart` | 7 tests for the scale factor, node sizes and `UiScale` | |
| `screens/packets_page.dart`, `screens/settings_screen.dart`, `widgets/topology_map.dart` | Capture button, Test-connection tick and topology legend now use theme / shared colours (`context.good`, `colorForRole`) | they bypassed the design system |

## D. Problems found in the environment

| Problem | Fix |
|---|---|
| Gradle and the Firestore emulator crash: `Unable to establish loopback connection` | Java needs a plain TEMP path. Run in PowerShell first: `$env:TEMP='E:\gradle_tmp'; $env:TMP='E:\gradle_tmp'; $env:JAVA_TOOL_OPTIONS='-Djdk.net.unixdomain.tmpdir=E:\gradle_tmp -Djava.io.tmpdir=E:\gradle_tmp'` |
| Web build warning about CupertinoIcons fonts | harmless: no app code uses them |
| `httpx` deprecation warning in pytest | harmless (Starlette test client) |

## E. Workbooks

| File | Content |
|---|---|
| `workbooks/01_flutter_ui_workbook.md` | start-up, **design system** (seed colour, light/dark tokens, named colours, data colours, branding), router, every screen, shell, responsive breakpoints, state management, course topics, UI tests, exercises |
| `workbooks/02_backend_workbook.md` | file map, packet pipeline (threads + asyncio), the 3 capture sources, classify/filter, device discovery, snapshot format, endpoints, StreamHub, auth modes, how to run, the 79 tests, exercises |
| `workbooks/03_frontend_backend_connection_workbook.md` | the 3 setups and addresses, QR pairing flow, token auth across the link, the WebSocket conversation, reconnect/watchdog, snapshot → screen path, filter in two places, Firestore paths + rules, troubleshooting table, exercises |
| `workbooks/04_architecture_workbook.md` | **tree visualization** of the whole project, complete layer-by-layer explanation, architecture diagram, **class diagrams** (backend, app models, app services, screens), **sequence diagrams** (login + setup, QR pairing, live stream, capture filter, save session, reconnect, Owner list), connection state diagram, Firestore data model (Mermaid, drawn by GitHub) |
| all four workbooks, 2026-12-12 | IDS added: backend Part 10 (layers, engines, flags), connection workbook (new messages and actions, alert flow, Firestore counts, troubleshooting), Flutter UI 6.2 (Alerts page, IDS card, red ring, Settings), architecture 3.10, class diagram 5.5 and sequence diagram 6.9 |
| `workbooks/05_class_and_functional_diagrams.md` (new, 2026-12-12) | a class diagram and a functional diagram for each part: front end, back end, network traffic capturing, storing data, traffic flow from the wire to the screen, and the IDS (6.2 per packet, 6.3 per interval). Names checked against the code; all 13 diagrams render with Mermaid 11 |
| `workbooks/00_FINAL_LIST.md` | this list |

## F. How to run it yourself

```powershell
# backend with REAL traffic of this laptop (Npcap is installed, works without Administrator here)
cd E:\mobileapplicationdevelopment\project\NetGuard_Project\netguard_code\netguard\backend
..\.venv\Scripts\python main.py --auth none

# setup 3: app in Chrome, served by the backend, real traffic
..\.venv\Scripts\python main.py --auth none --host 127.0.0.1 --web-dir ..\app\build\web
#   then open http://localhost:8765 ; the startup line must say source=scapy

# fake traffic, for tests only (the app shows "Simulation mode" on every page)
..\.venv\Scripts\python main.py --source simulate --auth none

# real capture + real login check (PowerShell as Administrator)
..\.venv\Scripts\python main.py --auth google-auth --project-id netguard-a991d

# app on a phone or emulator
cd ..\app ; flutter run
```

## G. Still open

1. ~~Save session permission-denied~~ **fixed 2026-12-06** by deploying `firebase/firestore.rules`
   and `firestore.indexes.json` to `netguard-a991d` (the live rules were out of date). Redeploy the same way
   whenever the rules file changes: `cd firebase; firebase deploy --only firestore:rules,firestore:indexes --project netguard-a991d`.
2. ~~Rebuild the APK~~ **done 2026-12-06**: install `app-release.apk` (rebuilt 2026-12-11) on the phone (`flutter install --release`, or copy the file) for the manual tests.
3. Manual device tests M01–M24 (`docs/testing.md`; M21–M24 for the real/fake toggle, added 2026-12-11): pair the phone by QR, rename/delete a session, Owner screen, GPS tag.
4. Real capture with `--auth google-auth` from an Administrator terminal.
5. ~~Not under git~~ **pushed 2026-12-06** to the public repository <https://github.com/ShoaibGit044/netguard-mobile> (branch `main`). `firebase_options.dart` and `google-services.json` are git-ignored and were **not** uploaded; after cloning, run `flutterfire configure` (see `docs/firebase_setup.md`).

6. **IDS (2026-12-12), still open:**
   - ~~deploy the new Firestore rules~~ **done 2026-12-12** (`firebase deploy --only firestore:rules --project netguard-a991d`: compiled and released);
   - an IDS run on real capture: on 2026-12-12 Npcap hung while listing the network cards (`pcap_findalldevs`), so real capture did not start; a Windows restart usually fixes this;
   - the real attacks from a second device in `docs/ids_demo.md` part B (nmap, ping flood, SQL injection with curl) and manual tests M25 to M32;
   - looking at the new screens (Alerts page, IDS card, red ring) after signing in;
   - a release APK with the IDS (`flutter build apk --release`);
   - nothing of the 2026-12-11 toggle work or the IDS is committed or pushed yet.
   Honest limits of the IDS: `docs/ids_demo.md`, section "Honest limits".

## G2. Folder names (2026-12-12)

The project now lives in `E:\mobileapplicationdevelopment\project\NetGuard_Project\netguard_code\netguard`, the
Flutter app is in `app/` (moved with `git mv`, so git keeps its history) and the project instructions are in
`netguard_code\project_notes.md`. Updated with it: `.gitignore` (the Firebase key files stay ignored), the CI
workflow, the start scripts, the `backend/main.py` help text, the README, every doc and workbook, and the SRDS
Word and PDF files (33 pages, PDF made again with Word). After the outer folders were renamed, `.venv` was
rebuilt, because its activate script holds the folder path.

## G3. Documents updated for version 2.2 (2026-12-12)

| Document | Where | What changed |
|---|---|---|
| SRDS v2.2 (Word + PDF, 39 pages) | `docs/NetGuard_SRDS_v2.docx` / `.pdf` | New 3.9 Intrusion Detection (FR-44 to FR-50), 6.9 IDS design with three figures, NFR-14 to NFR-16, new messages, test numbers 146 / 63 / 21, tests M25 to M32, IDS risks |
| Final project report (Word + PDF, 14 pages) | `docs/NetGuard_Final_Report.docx` / `.pdf` | New: aim, related work (comparison with Wireshark, PCAPdroid, GlassWire, ntopng, Fing, Snort / Suricata / Zeek, and the note on the name), design, implementation (backend, app, IDS), testing, discussion, limits, how to run |
| Proposal version 3 (Word + PDF, 9 pages) | beside the project, `NetGuard_Revised_Project_Proposal_v3.docx` | IDS back in scope, three setups, sessions, test attacks; the 28 Nov file is unchanged |
| Presentation v2.2 (21 slides + PDF) | beside the project, `NetGuard Mobile 2.0 - Presentation v2.2.pptx` | New calm style (white, dark blue, Cambria + Arial), four IDS slides, real or fake traffic, new test numbers; the 6 Dec deck is unchanged |

The presentation has no screenshots of the current app yet: taking them needs a signed-in app.

## G4. Version 2.3: the backend finds itself (2026-12-14)

What was asked: when the setup changes, suggest every backend that fits; save each backend's local IP and
tunnel under the logged-in user in Firebase, only while it runs; suggest the local IP only on the same
network; always suggest a running tunnel; log in at every backend start; tunnel on by default; switch the
local network and the tunnel on and off without logging out (terminal and app).

| Done | Where |
|---|---|
| Backend login with email + password (Firebase REST, no key file) | `backend/cloud_account.py`, `main.log_in` |
| Record `users/{uid}/backends/{id}`, heartbeat 30 s, delete on stop, the app deletes expired records after a crash | `backend/presence.py`, `firebase/firestore.indexes.json` |
| Tunnel starts with the backend, `--no-tunnel` / `-NoTunnel` to skip | `backend/tunnel.py`, start scripts |
| Switches in the terminal (`local on`, `local off`, `tunnel on`, `tunnel off`, `status`, `help`) and in Settings > Backend access | `presence.py`, `streaming.py`, `settings_screen.dart` |
| Suggested tab: same-network check, `/health` on every address, auto-connect when one answers | `widgets/suggested_backends.dart`, `services/backend_directory.dart` |
| Only the logged-in account may connect | `auth.OwnerOnlyVerifier` |
| Rules for `backends` + 5 tests | `firebase/firestore.rules`, `firebase/tests/rules.test.mjs` |
| Docs | `docs/backend_discovery.md` (new), README, CHANGELOG 2.3.0, setups, firebase_setup, testing (M33 to M38), api_contract, backend README, run_tunnel, workbooks 1 to 5 |

Still open for 2.3:
* ~~Deploy the rules~~ **done 2026-12-14** (`firebase deploy --only firestore:rules`). The TTL policy was refused
  (needs the paid Blaze plan), so the app now deletes expired records itself.
* Manual tests M33 to M38 with the phone (needs your login, which only you type).
* The final "401 through the tunnel" check (Cloudflare refused new quick tunnels after my test runs).
## G7. Fixes from the first real phone test (2.3.1, 2026-12-14)

| Problem seen on the phone | Cause | Fix |
|---|---|---|
| Scan QR: camera did not open (genericError) | the view slid past Scan QR, the camera started and was cut off, leaving a permission request open | camera runs only while Scan QR is chosen; Try again button; real reason shown (`pair_screen.dart`) |
| 192.168.56.1 never answered | VirtualBox's card inside the laptop | backend leaves virtual machine cards out (`netinfo.virtual_card_ips`) |
| "Invalid HTTP request received" | Secure tunnel on for an IP address, the app spoke https | switch locked off for an IP (`isNetworkAddress`) |
| "cloudflared stopped (exit code 1)" with no reason | only the exit code was printed | last error line printed (`tunnel.short_reason`); a test tunnel from this laptop worked |
| Scan QR (16 Dec): "Attempt to invoke virtual method 'pk2 jk2.a(cb)' on a null object reference" | R8 removed the constructors of ML Kit's registrar classes (created by reflection), so no barcode scanner was registered. `jk2` = `com.google.mlkit.vision.barcode.internal.zzg` from `mapping.txt`; `apkanalyzer` showed no `<init>` | `app/android/app/proguard-rules.pro` keeps them; APK rebuilt and checked |
| Two backends at once (16 Dec): browser backend on 127.0.0.1:8765 while the Wi-Fi backend held 0.0.0.0:8765 | Windows allows both; requests reached either one | `main.port_in_use` refuses the second one before the login |
| "cloudflared stopped (exit code 1)" still without a reason | the real line was "failed to request quick Tunnel: ... context deadline exceeded" (no "ERR" in it) | every non-information line is now kept and printed; backend tests **179 passed** |

Tests: backend 177, Flutter 79. App 2.3.1+5 APK rebuilt.

**Phone check (2026-12-15):** with the 2.3.1 APK the Scan QR camera opened; on 16 Dec it failed again in the QR reader (fixed, see the table above; M40 to test again). The same
account on both sides connects by itself on the same Wi-Fi; on different networks the tunnel works.

## G6. Backend sign-up (2.3.1, 2026-12-14)

A new user could not start the backend without first registering in the app, and in setup 3 the app is
served by the backend itself. Now `new` at the backend's email prompt creates the account there
(`CloudAccount.sign_up`, `create_profile`, `main.register`). The `users/{uid}` rules already required what
the backend writes, so they did not change; two rules tests and one emulator test prove it. Docs, workbooks,
SRDS, report, viva guide and both slide decks mention it.

## G5. Documents updated for version 2.3 (2026-12-14)

| Document | Change |
|---|---|
| `docs/NetGuard_SRDS_v2.docx` + PDF | version 2.3: FR-51 to FR-56 (new 3.10), 6.10 design, Firestore backends, set_access/access messages, tests 171/78/26, M33 to M38, risks, plan status, how to run |
| `docs/NetGuard_Final_Report.docx` + PDF | version 1.1: abstract, security, new backend files, app discovery, tests, limits, Appendix A with the start scripts |
| `docs/NetGuard_Viva_Guide.docx` + PDF (new) | one document to read before the viva: pitch, demo plan, workflow, every code file, concepts, 25 questions with answers, numbers, limits |
| `NetGuard Mobile 2.0 - Presentation v2.3.pptx` + PDF (project folder) | 23 slides: two new slides (the app finds the backend, two switches), updated setups, security, tests, changes, limits |
| `NetGuard Mobile 2.0 - How to Run.pptx` + PDF (new, project folder) | 13 slides, only the ways to run it: setups, one-time steps, options, switches, tests, builds, troubleshooting |
| `app/README.md`, `docs/setups.md` | version 2.3.0, Suggested tab, Backend access, Find backends |

## H. Review of the project description (2026-12-06)

Every claim in `README.md`, `app/README.md`, `backend/README.md`, `docs/*.md`, `CHANGELOG.md` and the
three workbooks was checked against the code, the scripts and live runs.

| Claim | Verdict |
|---|---|
| Idea: Python backend captures traffic, sends a snapshot every interval over a WebSocket; Flutter app shows it; Firebase does login, Owner role, sessions | ✅ correct |
| Three setups, their addresses and start-script flags (`google-auth --project-id netguard-a991d`, `--web-dir`, `--host`) | ✅ match the scripts |
| On normal Wi-Fi the laptop sees its own traffic; other phones only through the laptop hotspot | ✅ correct (no monitor mode) |
| Software filter, not BPF; capture and interval shared by all clients; pings every 20 s | ✅ correct |
| 79 backend tests, 30 real snapshots in the app fixture, rules tests | ✅ correct (19 rules tests) |
| API contract: bad token → 401 on `/health`, **403** on `/ws` | ✅ correct (checked on a real server) |
| Setup 1 (rooted phone / Termux) | ⚠ honestly marked "not yet tried on a real rooted phone"; not tested here by request |
| `firebase_setup.md`: "rules published" | ❌ was out of date → **corrected** (deployed today) |
| `firebase_setup.md`: rules tests "need Java 21" | ❌ → **corrected** to Java 11+ (ran on Java 17) |
| `CHANGELOG.md`: "no hard-coded colours in widgets" | ❌ overstated → **3 places fixed in code**, sentence reworded. After the fix: `flutter analyze` clean, **43 / 43 tests pass**, web rebuilt; Capture ON button and topology legend checked in the browser |
| My workbooks: refused `/ws` = "close code 1008" | ❌ the app sees HTTP 403 → **corrected** |
