# IDS demo: how to show real alerts and test alerts

NetGuard has a small intrusion detection system (IDS) with three layers:

1. **Rules** on packet headers: port scan, host sweep, SYN flood, ICMP flood, ARP spoofing, new device.
2. **Signatures** in cleartext payloads: SQL injection, command injection, directory traversal,
   attack tools in the User-Agent, HTTP Basic Auth in clear text, the EICAR test file.
3. **Anomaly score**: it learns what your normal traffic looks like, then says when an interval is unusual.

There are two ways to show it. Fake attacks are quick and safe for a class demo. Real attacks prove that the
IDS works on a real network, but they need a second device and a network you are allowed to test.

> **Warning: only test networks you own or have written permission to test.**
> Scanning or flooding someone else's network (university Wi-Fi, a cafe, your neighbour) can be illegal and
> can break things for other people. Use your home Wi-Fi or a phone hotspot, and only target your own laptop.

## A. Fake attacks (no second device needed)

1. Start the backend with fake traffic, or switch the app to **Fake (test)** on the Home page:

   ```powershell
   cd backend
   ..\.venv\Scripts\python.exe main.py --source simulate --auth none
   ```

2. In the app, open **Settings** and press one of the attack buttons. They are only shown in simulation mode.
   Or send the action yourself over the WebSocket:

   ```json
   {"action": "simulate_attack", "kind": "portscan"}
   ```

   | kind | what is sent | alert you should see |
   |---|---|---|
   | `portscan` | 30 TCP SYN packets to 30 ports of one fake device | `port_scan` (high) |
   | `synflood` | 250 TCP SYN packets from made-up addresses to port 80 | `syn_flood` (high) |
   | `signature` | an HTTP request with `' OR 1=1` and an HTTP answer with the EICAR test file | `sql_injection` (high), `eicar_test_file` (high) |
   | `arpspoof` | a fake device claims the router's (or another device's) IP address with its own MAC | `arp_spoof` (high) |

3. Open the **Alerts** page. Every one of these alerts has the grey **Simulated** tag. Fake alerts and real
   alerts never look the same.

In real capture mode the backend refuses `simulate_attack` with the error
"simulate_attack works only in simulation mode (fake traffic)". That way a fake alert can never appear on top
of real traffic.

## B. Real attacks on your own Wi-Fi (second device needed)

Status: the fake attacks in part A are covered by automatic tests. The real tests below follow from how the
rules work, but they have not been run with a second device yet. When you run them, write the result in
`docs/testing.md`.

### What you need

- The laptop running the backend with **real traffic** (not `--source simulate`), connected to your own Wi-Fi.
  Find its IP address with `ipconfig` (for example `192.168.1.29`). Below it is written as `<laptop ip>`.
- A second device on the same Wi-Fi that can run `nmap`, `ping` and `curl`. This can be another laptop
  (Linux, macOS or Windows with nmap installed) or an Android phone with Termux (`pkg install nmap curl`).
  Termux should work but was **not tested** in this project.
- For the anomaly test, wait until the Home page says the IDS is **active** (it learns from the first
  60 intervals with traffic, so about one minute).

Start the backend on the laptop:

```powershell
cd backend
..\.venv\Scripts\python.exe main.py --auth none
```

The start-up message shows which engines are on, for example
`IDS: rules=builtin  signatures=yara-x  anomaly=pyod`.

### 1. Port scan

On the second device:

```bash
nmap <laptop ip>
```

nmap tries the 1000 most common ports. Expect a **port_scan** alert (high) with the second device as the source.
`nmap -sn 192.168.1.0/24` (find every device on the network) usually gives a **host_sweep** alert (medium),
because it sends ARP requests to many addresses.

### 2. Flood and anomaly

Only for a few seconds. Stop it with Ctrl+C.

```bash
sudo ping -f <laptop ip>                 # ICMP flood (Linux/macOS, needs root)
sudo hping3 -S --flood -p 80 <laptop ip> # SYN flood (Linux, needs root and hping3)
```

Expect **icmp_flood** (medium) or **syn_flood** (high). If the IDS is already active, keep the flood going for
about 5 seconds: after 3 unusual intervals in a row you also get a **traffic_anomaly** alert, and the Home card
shows a reason such as "packets/s 40x normal".

Windows `ping` cannot flood. Use `ping -t -l 1000 <laptop ip>` from several windows only if you have nothing
else; it may not reach the threshold (100 ICMP packets in 5 seconds).

### 3. SQL injection signature

On the laptop, start a small web server in a second terminal (Windows may ask to allow it through the
firewall; allow it for private networks only):

```powershell
python -m http.server 8000
```

On the second device:

```bash
curl "http://<laptop ip>:8000/?id=1%27%20OR%201=1--"
```

The web server just answers with its file list, but the IDS reads the request and raises **sql_injection**
(high). This works because plain HTTP is not encrypted. The same request over HTTPS could not be read.

Stop the web server with Ctrl+C when you are done.

### What the real alerts look like

- No **Simulated** tag.
- The source is the second device's real IP address.
- `simulated: false` in the alert JSON (see `docs/api_contract.md`).

## Honest limits (say these in the demo)

This is the one list of what the IDS cannot do. The README and the workbooks point here.

- **HTTPS is not scanned.** Signatures only see cleartext traffic (HTTP, DNS, FTP, Telnet). For HTTPS, only
  the header rules (layer 1) and the anomaly score (layer 3) help.
- **Thresholds are hand-picked** (for example 20 ports in 10 seconds). A slow scan stays under them, and a busy
  but harmless device can pass them.
- **The anomaly score learns "normal" from your own traffic.** If something bad was already going on while it
  learned, that becomes "normal". A new game or a big download can also look unusual. Press
  **Re-learn normal traffic** in Settings after a big change.
- **procnet mode is limited.** Without packet capture (`--source procnet`, Android without root) there are no TCP
  flags, ICMP, ARP or payloads, so layers 1 and 2 show as "limited".
- **Termux (rooted Android) should work, but it was not tested** in this project.
- **ARP spoofing** is only shown with the fake attack. A real ARP spoofing test needs attack tools that can cut
  other people off the network, so this guide does not include one.
- **One alert per minute per attack.** The same rule for the same source stays quiet for 60 seconds, so a long
  attack shows as one alert, not thousands.
- **Scanning has limits so the backend stays fast:** at most 200 payloads per second, a queue of 200 packets,
  and a time limit per scan (50 ms counted as "slow" for every engine; YARA engines only accept whole seconds,
  so their hard limit is 1 second). Skipped and dropped packets are counted in `/health`.
- **The packet details hex view** (an older feature) shows the first 96 bytes of each frame, which can include
  about 30 bytes of payload. The IDS itself never sends payload or matched text to the app.
- **yara-python** has no Python 3.14 wheel, so on this laptop the YARA engine is yara-x. yara-python was not tested.
- On Wi-Fi a laptop normally sees only its **own** traffic plus broadcasts, not the traffic between two other
  devices. That is why every real test above targets the laptop.
