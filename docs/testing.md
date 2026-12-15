# Test plan

NetGuard is checked at three levels. The first two run automatically on every push (GitHub Actions,
`.github/workflows/ci.yml`); the third is done by hand on real devices before a demo.

## 1. Automated tests

| Suite | Where | What it covers | Command |
|---|---|---|---|
| Backend | `backend/tests` (179 tests) | capture parsing, protocols, snapshots, in/out counts, filter, capture on/off, device guesses ("This computer"), real/fake source switch, token check, WebSocket API, pairing QR, web hosting, command line; IDS: every header rule on made-up attacks and quiet on normal traffic, cooldown and memory limit, signatures with `re` and yara-x (EICAR, SQL injection ...), payload never in the JSON, rate limit and full queue, anomaly warm-up, 0..1 score, alarm after 3 bad intervals, resets, z-score alone, `simulate_attack`, start-up with every optional library blocked; 2.3: login with right and wrong password, token refresh, Firestore REST format, subnet size from the route table, the record and its heartbeat, Local network and Tunnel switches (403 for network clients), terminal commands, the tunnel address only after registration, owner-only access, `set_access` over the WebSocket | `cd backend && python -m pytest -q` |
| Backend + Firebase emulators | `backend/tests/test_presence_emulator.py` (3 tests) | a new account is created from the backend window and its profile passes the real rules; a real backend logs in to the Auth emulator and writes its record under the real rules; another user is refused; Local network off removes the addresses and gives 403; a tunnel-style request (127.0.0.1 with `X-Forwarded-For`) still works; a normal stop deletes the record | see the file's first lines (`firebase emulators:exec --only auth,firestore ...`) |
| App logic | `app/test/unit` | 30 real backend snapshots: parsing, bad data, history, charts, matrix, topology, packet filter, talkers sorting, settings and addresses, sessions, pairing codes, form checks, IP lookup parsing, formatting, real/fake source messages; suggested backends (same-network check, old records, order per setup, merge of 127.0.0.1, access messages); IDS fields with and without `ids`, alert list limits, red-ring rule, alert counts in sessions | `flutter test test/unit` |
| App screens | `app/test/widget` | packet details layers and hex dump, heatmap size switch, top talkers sorting, setup choice and navigation, light/dark themes, startup error screen, Alerts page (list, filter, details, empty states), Home IDS card | `flutter test test/widget` |
| Firestore rules | `firebase/tests` (28 tests) | every allow and deny rule for users (including a profile made by the backend's sign-up), sessions (including the two IDS counts) and running backends | `cd firebase/tests && npm install && npm test` (on this laptop with the Java TEMP fix) |

The optional IDS libraries are not installed in CI. The yara-x tests are then skipped and the built-in
engines are tested instead (checked on 2026-12-12 in a fresh venv with only `requirements.txt`: 139 passed, 1 skipped). Locally (Python 3.14) yara-x, scikit-learn and PyOD are installed;
yara-python has no Python 3.14 wheel.
| Static checks | whole app | `flutter analyze` with the lint rules in `analysis_options.yaml` | `flutter analyze` |

## 2. Build checks (CI)

- `flutter build apk --debug` and `flutter build web --release` must succeed.
- Before a demo, also build the phone app with `flutter build apk --release`
  (`app/build/app/outputs/flutter-apk/app-release.apk`).
- The APK and the web build are kept as downloadable artifacts of each CI run.

## 3. Manual tests on devices

Mark each row Pass/Fail with the date and device.

| ID | Setup | Steps | Expected |
|---|---|---|---|
| M01 | any | Register a new account, log out, log in | Home opens; a `users` document with role `user` exists |
| M02 | any | Log in as the Owner | people icon in the header; Registered Users lists everyone |
| M03 | 2 | Run `start_laptop_wifi.ps1`, open `localhost:8765/pair`, scan the QR | "Paired with <laptop>"; Home shows Connected |
| M04 | 2 | Stop the backend | status turns Disconnected within a few seconds; app retries |
| M05 | 2 | Start the backend again | app reconnects without any tap |
| M06 | 2 | Phone on the laptop hotspot, open YouTube on the phone | the phone's IP appears in Talkers and Topology |
| M07 | 2 | Pairing with the camera denied | message explains; Enter address tab still works |
| M08 | 2 | Enter address `300.1.1.1` | form shows "Each part of an IP address is 0 to 255" |
| M09 | any | Packets: filter Protocol = DNS, also filter the capture | only DNS rows; charts restart and show only DNS |
| M10 | any | Capture OFF, wait 5 s, Capture ON | counting stops, then resumes |
| M11 | any | Tap a packet (phone) / click it (browser) | full-screen details / details under the table |
| M12 | any | Talkers: tap "Out" twice | sorted by data sent, descending then ascending |
| M13 | any | Tap a public IP in Talkers | sheet shows owner and country |
| M14 | any | Save session with location on | session listed with "Located"; detail shows coordinates |
| M15 | any | Rename then delete the session | Firestore document changes, then disappears |
| M16 | any | Settings > Theme Light, then Dark | whole app changes; choice kept after restart |
| M17 | 3 | `flutter build web`, run `start_laptop_browser.ps1` | Chrome opens localhost:8765, login works, data flows |
| M18 | 1 | Rooted phone: `bash scripts/start_termux.sh`, app setup "This phone" | Connected, own traffic visible |
| M19 | any | Backend with `--auth google-auth`, app signed in | connects; a wrong project id gives 401 in Test connection |
| M20 | 2 | Laptop with Ethernet and Wi-Fi: `--list-ifaces`, start with `-Iface` | charts show the chosen card's traffic |
| M21 | 3 | Home > Traffic source: Real traffic, open a website, then Topology | the laptop shows as "This computer (runs NetGuard)" with the router and real servers |
| M22 | any | Home > Traffic source: Fake (test), then back to Real traffic | charts restart each time; the amber "Fake traffic" strip shows on every page only in fake mode |
| M23 | any | Two apps connected (phone and browser), switch the source on one | the other app switches too |
| M24 | any | Backend on a computer without Npcap, tap Real traffic | red reason under the toggle; fake traffic keeps running |
| M25 | any | Fake traffic, Settings > Port scan | Alerts page: "Port scan", HIGH, tagged Simulated; red ring on the fake attacker in Topology |
| M26 | any | Fake traffic, press each of the four test attacks | four alert types, all Simulated; SQL injection and EICAR for the signature button |
| M27 | 2 | Real traffic, wait 1 minute | Home IDS card goes from "Learning normal traffic: n of 60" to "Active" |
| M28 | 2 | Real traffic, second device runs `nmap <laptop ip>` (docs/ids_demo.md) | "Port scan" alert without the Simulated tag, source = second device |
| M29 | 2 | Real traffic, `python -m http.server 8000` on the laptop, `curl` with `' OR 1=1` from the second device | "SQL injection" alert (signature layer) |
| M30 | 2 | Real traffic, Settings > Re-learn normal traffic | IDS card goes back to learning |
| M31 | any | Real traffic, look at Settings | no test attack buttons, only the note about docs/ids_demo.md |
| M33 | 2 | Start the Wi-Fi script, log in; on the phone choose Laptop over Wi-Fi | Suggested shows the laptop; connects by itself when it is the only one |
| M34 | 2 | Phone on mobile data (other network) | only the tunnel is suggested; the local address is hidden with "on another network" |
| M35 | 2 | Type `local off` in the backend window | the phone on Wi-Fi is disconnected; Suggested then offers only the tunnel |
| M36 | any | Settings > Backend access > Tunnel off, while connected through the tunnel | asks first; after Turn off the app loses the connection |
| M37 | any | Ctrl+C in the backend window | the record disappears from Firestore; the app no longer suggests it |
| M38 | 2 | A second NetGuard account tries the laptop's address | refused (401), the backend belongs to the first account |
| M40 | 2 | Tap Suggested, then Enter address, then Scan QR (app 2.3.1) | the camera opens and reads the QR code; no error. 2026-12-15: camera opened. 2026-12-16: "null object reference" from the QR reader (R8, fixed with `proguard-rules.pro`). **Test again with the new APK.** |
| M41 | 2 | Enter address: type 192.168.1.6 | Secure tunnel switch is off and locked; connects with ws:// |
| M39 | 2 or 3 | New user: at the backend's login type `new`, create an account, then log in with it in the app | the backend starts as that account; the app logs in and Suggested finds the backend |
| M32 | any | Save a session after some alerts | session shows "n alerts"; Firestore document has `alertCount` and `highAlertCount` (needs the 2026-12-12 rules, which are deployed) |

## Performance targets

| Measure | Target | How to check |
|---|---|---|
| Snapshot delay | a new snapshot every interval (1 s default) | footer status line updates each second |
| Reconnect after backend restart | under 30 s | M05 |
| Packet table | stays smooth with 250 rows | Settings > rows 250, scroll the table |
