# NetGuard Mobile 2.0 - Real-Time Network Traffic Visualizer

CSC303 Mobile Application Development, COMSATS University Islamabad, Wah Campus.
Muhammad Shoaib Ahmed (FA24-BCS-044) and Muhammad Hamid Ali (FA24-BCS-039).

A Python backend captures network traffic and sends a summary every second; a Flutter app (Android and
web) shows it as live charts, a Wireshark-style packet view, top talkers, an adjacency heatmap and a
topology map. Firebase handles login, the Owner role and saved sessions.

    app_claude/   Flutter app                                  app_claude/README.md
    backend/      Python FastAPI + scapy                       backend/README.md
    firebase/     Firestore rules, indexes, rules tests        docs/firebase_setup.md
    scripts/      start scripts for the three setups           docs/setups.md
    docs/         setups, API contract, Firebase, test plan, setup log
    .github/      CI pipeline (tests and builds on every push)

## Three ways to run it (docs/setups.md)

| Setup | Backend | App | Start |
|---|---|---|---|
| This phone (rooted) | Termux on the phone | same phone | `bash scripts/start_termux.sh` |
| Laptop over Wi-Fi | laptop | phone, paired by QR code | `.\scripts\start_laptop_wifi.ps1 -Venv <venv>` |
| Laptop browser | laptop | Chrome on the laptop | `.\scripts\start_laptop_browser.ps1 -Venv <venv>` |

Quick test with fake traffic: `cd backend && python main.py --source simulate --auth none`.

## Quality

- Tests: backend (pytest), app unit and widget tests (flutter test), Firestore rules (emulator).
  See docs/testing.md for the automated suites and the manual device checklist.
- CI: `.github/workflows/ci.yml` runs all of them and builds the APK and the web app on every push.
- Changes: CHANGELOG.md.

Use NetGuard only on networks you own or have permission to monitor.
