# The three NetGuard setups

NetGuard has two parts: the **backend** (Python, captures traffic) and the **app** (Flutter, shows it).
They can run in three ways. The app asks which one on its first screen after login
(change it later in Settings -> Change setup).

| # | Setup | Backend runs on | App runs on | App connects to | Start script |
|---|---|---|---|---|---|
| 1 | This phone (rooted) | Android phone, in Termux | the same phone | `127.0.0.1:8765` | `scripts/start_termux.sh` |
| 2 | Laptop over Wi-Fi | Windows/Linux laptop | Android phone | the laptop's IPv4, found by **scanning a QR code** | `scripts/start_laptop_wifi.ps1` |
| 3 | Laptop browser | Windows/Linux laptop | Chrome on the same laptop | `127.0.0.1:8765` (the backend also serves the app) | `scripts/start_laptop_browser.ps1` |

**What you will see.** The backend only sees traffic that passes through its own network card.
- Setup 1: everything this phone sends and receives (with root; without root only totals).
- Setups 2 and 3 on normal Wi-Fi: the laptop's own traffic.
- To see *other* phones too, turn on the laptop's **Mobile hotspot** and connect them to it:
  their traffic now passes through the laptop. (In setup 2 the QR code then also lists the hotspot
  address `192.168.137.1`, and the app tries it automatically.)
- University Wi-Fi usually blocks phone-to-laptop connections. Use the laptop hotspot there.

Use NetGuard only on networks you own or have permission to monitor.

---

## One-time preparation (laptop)

1. Install Python 3.11+ and create the virtual environment once, inside the project folder
   (`E:\mobileapplicationdevelopment\project\NetGuard_Project\netguard_code\netguard`):

       python -m venv .venv
       .venv\Scripts\python.exe -m pip install -r backend\requirements.txt -r backend\requirements-ids.txt

   `requirements-ids.txt` adds the optional IDS engines (yara-x, scikit-learn, PyOD); the backend also runs without them.
   If the project folder is moved or renamed, create `.venv` again: its activate script stores the folder path.

2. Windows only: install **Npcap** (https://npcap.com). It is already there if you installed Nmap/Wireshark.
   Check: `Get-Service npcap` shows `Running`.
3. PowerShell may block scripts the first time. Allow scripts for your user once:

       Set-ExecutionPolicy -Scope CurrentUser RemoteSigned

   If it still says a script "is not digitally signed", the files carry Windows' "downloaded from the
   internet" mark (for example after unpacking a zip). Remove the mark once, in the project folder:

       Get-ChildItem scripts -File | Unblock-File

4. Choose the network card if the laptop has both Ethernet and Wi-Fi:

       cd backend
       python main.py --list-ifaces

   The line marked `*` is used by default. To use another one add `-Iface "<name>"` to the start script.

## Setup 2: laptop backend + phone app (main demo)

1. Open **PowerShell as Administrator** in the project folder (`...\netguard`, not `backend`) and run

       .\scripts\start_laptop_wifi.ps1 -Venv .venv

   - **Version 2.3:** it asks for your NetGuard email and password (the same as in the app; no account
     yet? type `new` as the email and create it here). Then the
     backend saves where it can be reached in your account and starts the Cloudflare tunnel
     (`-NoTunnel` to skip it). Type `help` in this window for `status`, `local on|off`, `tunnel on|off`.

   - It checks Administrator rights and Npcap, adds the firewall rule for port 8765 once,
     and starts the backend with real capture and the Firebase login check.
   - Add `-Simulate` to start with fake traffic, or `-NoAuth` to skip the login check while testing.
   - Real or fake traffic can also be switched later in the app: Home > **Traffic source**.
2. On the phone: log in with the same account and choose **Laptop over Wi-Fi**. The tab **Suggested** shows
   the laptop: its local address when the phone is on the same network, and the tunnel from anywhere. When
   only one backend answers, the app connects by itself (`docs/backend_discovery.md`).
3. Fallback without Firebase: on the laptop open **http://localhost:8765/pair** (QR code), then on the phone
   **Scan QR**.
   The app checks the address with `/health` and connects. No `ipconfig`, no typing.
   No camera? Use the **Enter address** tab and type the address the backend printed.
4. If the laptop's address changes (another network), open Settings -> **Find backends**.

## Setup 3: laptop backend + app in the browser

1. Build the web app once (in `app`):

       flutterfire configure      # tick android AND web
       flutter build web

2. In PowerShell as Administrator:

       .\scripts\start_laptop_browser.ps1 -Venv .venv

   It asks for your NetGuard email and password first (no account yet? type `new` as the email), then
   starts the tunnel (`-NoTunnel` to skip it).
   The backend listens only on `127.0.0.1` (nothing on the network can connect; the tunnel still can),
   serves the app, and opens **http://localhost:8765** in Chrome once it is up. Use `localhost`, not
   `127.0.0.1`: Firebase login allows `localhost`.
3. Log in and choose **Laptop browser**. The Suggested tab finds "This computer" and connects by itself.

For development you can also run `flutter run -d chrome` while the backend runs; the app still connects
to `127.0.0.1:8765`.

## Setup 1: everything on one rooted phone (Termux)

Status: written from the library requirements, not yet tried on a real rooted phone.

1. Install **Termux from F-Droid** (the Play Store version is old).
2. In Termux:

       pkg update && pkg upgrade
       pkg install python rust binutils git
       pip install fastapi uvicorn websockets scapy segno google-auth requests

   The first install compiles pydantic-core: 10 to 20 minutes and about 1 GB free space.
3. Copy the project to the phone (`git clone`, or `termux-setup-storage` and copy the folder).
4. Start it:

       bash scripts/start_termux.sh            # root: full capture; no root: totals only
       bash scripts/start_termux.sh simulate   # fake traffic, no root needed

5. In the NetGuard app choose **This phone (rooted)**. Keep Termux running (the script takes a wake lock).

Root check: `su -c id` must print `uid=0(root)`. Android 10+ blocks `/proc/net` for normal apps,
so without root the dashboard may stay empty; then use setup 2.

## Troubleshooting

| What you see | Cause | Fix |
|---|---|---|
| `No capture source works` | not Administrator/root, or no Npcap | run PowerShell as Administrator; install Npcap |
| `only one usage of each socket address` | an older backend still holds port 8765 | `netstat -ano \| findstr 8765`, then `taskkill /PID <pid> /F` |
| App: "Connection refused" | backend not running, wrong address | start the backend; Settings > Find backends |
| App: "No answer after 6 seconds" | different network or firewall | same Wi-Fi or hotspot; the start script adds the firewall rule |
| App: "refused your login token (401)" | backend started for another Firebase project | the scripts use `netguard-a991d`; check `--project-id` |
| Only one device in the charts | normal Wi-Fi only shows the laptop | use the laptop hotspot (see top of this page) |
| `/pair` warns "this device only" | backend started with `--host 127.0.0.1` | use the setup 2 script |
| Backend: "Login failed: wrong email or password" | not the app's account, or no account yet | use the email and password you log in with in the app, or type `new` as the email to create an account |
| Backend: "this email already has an account" | you typed `new` for an email that is registered | log in with it instead (the same password as in the app) |
| Backend: "Firebase refused the write (permission denied ...)" | the live rules are older than 2.3 (they were deployed on 2026-12-14) | `docs/firebase_setup.md`, version 2.3 |
| Suggested: "No running backend found" | backend started with `--account none`, or another account | start it with the script and log in with the same account |
| Suggested shows only the tunnel | the phone is on another network, or the network blocks devices from each other (university Wi-Fi) | use the tunnel, or the laptop's hotspot |
| Tunnel suggested but "No answer" | this network's DNS does not find new `trycloudflare.com` names yet | wait a minute; or use mobile data, or Android Settings > Private DNS = `dns.google` |
| Backend: "Tunnel: cloudflared stopped (exit code 1)" | Cloudflare refused a new quick tunnel (too many starts), or no internet | wait a few minutes, then type `tunnel on` |
| App: "local network switched off (403)" | someone typed `local off` | `local on` in the backend window, or use the tunnel |
| Scan QR: "Camera access is off" | camera permission was refused once | Android Settings > Apps > NetGuard > Permissions > Camera > Allow, then come back (it starts again by itself) |
| Scan QR: "...invoke virtual method ... on a null object reference" | APK built before 16 Dec 2026: the shrinker removed parts of Google's QR reader | install the APK built after the fix (`proguard-rules.pro`) |
| Scan QR: "The camera could not start (genericError)" | app 2.3.0: a camera start was cut off when the view slid past Scan QR | install app 2.3.1; in 2.3.1 press **Try again**, or close other apps that use the camera |
| Enter address: no answer, backend prints "Invalid HTTP request received" | Secure tunnel was on for a laptop address (app 2.3.0) | turn Secure tunnel off for an IP address (2.3.1 does it by itself) |
| Address 192.168.56.x does not answer | that is VirtualBox's card inside the laptop, not the Wi-Fi | use the Wi-Fi address from "Phone pairing: address ..." (2.3.1 no longer lists it) |
| "Tunnel: cloudflared stopped (exit code 1): ..." | Cloudflare refused or the internet dropped for a moment ("context deadline exceeded" = no answer in time) | wait a minute and type `tunnel on` |
| "ERROR: port 8765 is already in use" | another backend is still running (only one at a time) | Ctrl+C in the other window, or start with `-Port 8766` |
