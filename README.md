# NetGuard Mobile 2.0 - Real-Time Network Traffic Visualizer

CSC303 Mobile Application Development, COMSATS University Islamabad, Wah Campus.
Muhammad Shoaib Ahmed (FA24-BCS-044) and Muhammad Hamid Ali (FA24-BCS-039).

A Python backend captures network traffic and sends a summary every second; a Flutter app (Android and
web) shows it as live charts, a Wireshark-style packet view, top talkers, an adjacency heatmap and a
topology map. Firebase handles login, the Owner role and saved sessions.

    app/          Flutter app                                  app/README.md
    backend/      Python FastAPI + scapy                       backend/README.md
    firebase/     Firestore rules, indexes, rules tests        docs/firebase_setup.md
    scripts/      start scripts for the three setups           docs/setups.md
    docs/         setups, API contract, Firebase, test plan, SRDS, final report, viva guide
    .github/      CI pipeline (tests and builds on every push)

## Three ways to run it (docs/setups.md)

| Setup | Backend | App | Start |
|---|---|---|---|
| This phone (rooted) | Termux on the phone | same phone | `bash scripts/start_termux.sh` |
| Laptop over Wi-Fi | laptop | phone, paired by QR code | `.\scripts\start_laptop_wifi.ps1 -Venv .venv` |
| Laptop browser | laptop | Chrome on the laptop | `.\scripts\start_laptop_browser.ps1 -Venv .venv` |

**Version 2.3:** the start scripts ask for your NetGuard email and password (no account yet? type `new` as the
email to create one there), then the app finds the laptop by
itself (pairing screen, tab Suggested): its local address when you are on the same network, and its
Cloudflare tunnel from anywhere. Type `help` in the backend's window for the Local network and Tunnel
switches; they are also in the app under Settings > Backend access. How it works: `docs/backend_discovery.md`.

Run the start scripts from the project folder (where `scripts` and `.venv` are), not from `backend`. The browser
setup needs `flutter build web` in `app` first. If PowerShell says a script "is not digitally signed", run
`Get-ChildItem scripts -File | Unblock-File` once (details in docs/setups.md).

Real traffic of this laptop (Npcap installed): `cd backend && ..\.venv\Scripts\python.exe main.py --auth none`.
The laptop then shows on the topology map as "This computer".

Real or fake traffic can be switched in the app: Home, "Traffic source", **Real traffic** or **Fake (test)**.
Fake traffic is made up for testing; the app shows a "Fake traffic" notice on every page while it runs.
`--source simulate` starts the backend in fake mode.

## Intrusion detection (IDS)

The backend also watches the traffic for attacks, in three small layers (`backend/ids/`):

| Layer | What it looks at | Engine |
|---|---|---|
| Header rules | addresses, ports, TCP flags, ARP: port scan, host sweep, SYN flood, ICMP flood, ARP spoofing, new device | built-in, always on |
| Payload signatures | text inside unencrypted packets: SQL injection, command injection, directory traversal, attack tools, passwords in clear text, EICAR | yara-x, else yara-python, else Python `re` |
| Anomaly score | the numbers of every interval, compared with what it learned as normal | PyOD, else scikit-learn, else a built-in z-score |

The extra engines are optional: `pip install -r backend/requirements-ids.txt`. Without them the backend
still runs and uses the built-in fallbacks. The app has an **Alerts** page, an IDS card on Home, a red ring
on the topology map and, with fake traffic, test attack buttons in Settings. Alerts from fake traffic are
always tagged **Simulated**. How to show it: `docs/ids_demo.md`.
Honest limits (HTTPS is not scanned, hand-picked thresholds, the anomaly score can be wrong, Termux not
tested, procnet limited): `docs/ids_demo.md`, section "Honest limits".

## Diagrams

Class and functional diagrams of the front end, the back end, traffic capturing, storing, the traffic
flow and the IDS: `workbooks/05_class_and_functional_diagrams.md`. Sequence diagrams and the project
tree: `workbooks/04_architecture_workbook.md`.

## Quality

- Tests: backend (pytest), app unit and widget tests (flutter test), Firestore rules (emulator).
  See docs/testing.md for the automated suites and the manual device checklist.
- CI: `.github/workflows/ci.yml` runs all of them and builds the APK and the web app on every push.
- Changes: CHANGELOG.md.

Use NetGuard only on networks you own or have permission to monitor.
