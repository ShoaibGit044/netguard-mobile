# Test plan

NetGuard is checked at three levels. The first two run automatically on every push (GitHub Actions,
`.github/workflows/ci.yml`); the third is done by hand on real devices before a demo.

## 1. Automated tests

| Suite | Where | What it covers | Command |
|---|---|---|---|
| Backend | `backend/tests` (79 tests) | capture parsing, protocols, snapshots, in/out counts, filter, capture on/off, device guesses, token check, WebSocket API, pairing QR, web hosting, command line | `cd backend && python -m pytest -q` |
| App logic | `app_claude/test/unit` | 30 real backend snapshots: parsing, bad data, history, charts, matrix, topology, packet filter, talkers sorting, settings and addresses, sessions, pairing codes, form checks, IP lookup parsing, formatting | `flutter test test/unit` |
| App screens | `app_claude/test/widget` | packet details layers and hex dump, heatmap size switch, top talkers sorting, setup choice and navigation, light/dark themes, startup error screen | `flutter test test/widget` |
| Firestore rules | `firebase/tests` | every allow and deny rule for users and sessions | `cd firebase/tests && npm install && npm test` |
| Static checks | whole app | `flutter analyze` with the lint rules in `analysis_options.yaml` | `flutter analyze` |

## 2. Build checks (CI)

- `flutter build apk --debug` and `flutter build web --release` must succeed.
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

## Performance targets

| Measure | Target | How to check |
|---|---|---|
| Snapshot delay | a new snapshot every interval (1 s default) | footer status line updates each second |
| Reconnect after backend restart | under 30 s | M05 |
| Packet table | stays smooth with 250 rows | Settings > rows 250, scroll the table |
