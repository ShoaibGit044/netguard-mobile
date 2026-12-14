# Finding your backend by itself (version 2.3)

Before 2.3 the app needed the laptop's address: scan the QR code at `/pair` or type the IP. Now the
backend tells Firebase where it can be reached, and the app reads that and suggests it.

## How it works

1. **The backend logs in.** At start it asks for the NetGuard email and password (the same account as in
   the app). It uses the Firebase REST login, so no service-account key is needed and the Firestore rules
   still apply: the backend can only write under its own user.
   **No account yet?** Type `new` as the email. The backend asks for a name, an email and the password
   twice, creates the account (the same kind the app's Register screen makes), writes the profile
   `users/{uid}` with role `user`, and logs in with it. Use the same email and password in the app (2.3.1).
2. **It saves where it can be reached**, while it runs:

       users/{uid}/backends/{backendId}
         name           "ZIA-LAPTOP"
         platform       "windows"
         port           8765
         version        1
         auth           "google-auth"
         source         "real" or "simulate"
         localEnabled   true
         lanHosts       [{ip: "10.120.11.90", prefix: 16}]     (empty when the local network is off)
         tunnelEnabled  true
         tunnelUrl      "https://random-words.trycloudflare.com"  (null while the tunnel starts)
         startedAt      when the backend started
         lastSeen       Firebase's own time of the last write
         expireAt       lastSeen + 10 minutes

   `backendId` is a random id kept in `backend/.backend_id` (git-ignored), so the same laptop always
   updates the same record.
3. **Only while it runs.** The record is written every 30 seconds. On a normal stop (Ctrl+C) the backend
   deletes it. After a crash nobody deletes it, so:
   * the app ignores a record whose `lastSeen` is older than 90 seconds, and
   * when the app reads the list, it deletes the user's records whose `expireAt` has passed. (A Firestore
     TTL policy would do this on the server, but it needs the paid Blaze plan; the deploy was refused on the
     free Spark plan on 2026-12-14.) A restarted backend also overwrites its old record, because it keeps its id.
4. **The tunnel starts by default.** The backend runs `cloudflared tunnel --url http://127.0.0.1:8765` and
   saves the address. `--no-tunnel` (or `-NoTunnel` in the start scripts) leaves it off. The tunnel never
   starts with `--auth none`, because it opens the backend to the whole internet.
5. **The app suggests** (pairing screen, tab **Suggested**), whenever the setup changes:

   | Setup | Suggested, in this order |
   |---|---|
   | Laptop over Wi-Fi | each local address, only if this device is on the same network; then the tunnel |
   | Laptop browser | 127.0.0.1 on this computer; then the tunnel |
   | This phone (rooted) | nothing (the backend is on the phone itself) |

   The same-network check compares this device's IPv4 addresses with the backend's address and subnet
   size (`prefix`). In the browser a page cannot read its own address, so there only step 6 decides.
6. **Every suggestion is tried** with `GET /health` (3 second limit) before it is offered. This matters on
   networks like university Wi-Fi: the subnet matches, but devices are not allowed to reach each other.
   When exactly one backend answers, the app connects by itself. With more, it shows the list.
   Scan QR and Enter address stay as a fallback.

## The two switches

While the backend runs you can turn **Local network** and **Tunnel** on and off without logging out:

* in the backend's terminal: type `local off`, `local on`, `tunnel off`, `tunnel on`, `status` or `help`;
* in the app: Settings > **Backend access**.

Off really stops it: with the local network off, every client that is not on the laptop itself gets 403
(the tunnel arrives through 127.0.0.1, so it keeps working); with the tunnel off, cloudflared is stopped.
The Firebase record changes at once, so other devices stop being offered that address. Turning off the
way the app itself is connected asks first, because the app then loses its connection.

## Who may connect

When the backend is logged in, only that same account may connect (`OwnerOnlyVerifier` in `auth.py`).
Another NetGuard user of the same Firebase project is refused, even with a valid login and the address.

## Things found while testing (2026-12-14)

* A new tunnel address only exists in DNS once cloudflared prints "Registered tunnel connection", about
  15 to 20 seconds after it printed the address. The backend passes the address on only then, so the app
  never asks DNS too early (a "no such name" answer is cached for minutes).
* cloudflared adds an `X-Forwarded-For` header. uvicorn trusted it by default, so tunnel visitors looked
  like network devices and got 403 when the local network was off. The backend now runs with
  `proxy_headers=False`. The emulator test checks this.
* On the university Wi-Fi the laptop's own DNS did not find new `trycloudflare.com` names, while public DNS
  did. A phone on mobile data (or with Android's Private DNS set to `dns.google`) reaches the tunnel.
* Cloudflare refused new quick tunnels after many starts in a few minutes (cloudflared exits with code 1).
  The backend then shows "Tunnel: cloudflared stopped (exit code 1)" and the tunnel switch goes off.
  Wait a few minutes and type `tunnel on`.

## Honest limits

* Quick tunnels have no uptime guarantee and a new address at every start. A named Cloudflare tunnel
  (needs a Cloudflare account and a domain) would keep one address.
* The record is only as fresh as the last write: a backend that loses internet stays "running" for up to
  90 seconds in the app (and the `/health` check then fails, so it is not offered).
* The browser version cannot do the same-network check itself; it relies on `/health`.
* The password is typed into the backend's terminal at every start and kept only in memory; the backend
  keeps the refresh token in memory too, never on disk.
