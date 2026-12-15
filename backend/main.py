"""NetGuard backend: FastAPI service that streams live traffic snapshots over a WebSocket.

The three supported setups (scripts/ has a ready start script for each):
    1  rooted phone   app + backend on one phone (Termux)   --host 127.0.0.1
    2  laptop + phone backend on laptop, app on phone        --host 0.0.0.0  (scan the QR at /pair)
    3  laptop only    backend serves the web app             --host 127.0.0.1 --web-dir ../app/build/web

Examples
    python main.py --source simulate --auth none                  # quick test, fake traffic
    python main.py --auth google-auth --project-id netguard-a991d # real capture, real login check
    python main.py --list-ifaces                                  # which network cards can be captured
    python main.py --ids off                                      # no intrusion detection
    python main.py --account none --no-tunnel                     # no login, no tunnel

At start the backend asks for the NetGuard email and password (the app's login). It then
saves where it can be reached (local addresses and the tunnel) under that account, so the
app can suggest it; see presence.py. Type 'help' in the terminal for the switches.
"""
import argparse
import asyncio
import getpass
import sys
import threading
from contextlib import asynccontextmanager
from typing import Optional

import os
import socket

from fastapi import FastAPI, Header, HTTPException, Query, WebSocket
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse
from starlette.websockets import WebSocketDisconnect

from auth import AuthError, OwnerOnlyVerifier, Verifier, build_verifier
from cloud_account import MIN_PASSWORD, CloudAccount, CloudError, find_web_api_key
from config import Config, DEFAULT_PROJECT_ID, PROTOCOL_VERSION
from discovery import EndpointRegistry
from ids import IdsEngine
import netinfo
import pairing_page
from presence import Presence
from capture.switcher import SourceSwitcher
from snapshot import SnapshotBuilder
from streaming import StreamHub


def make_source(config: Config, builder: SnapshotBuilder):
    """Pick the capture source from --source, wired straight to the builder."""
    mode = "simulate" if config.source == "simulate" else "real"
    return source_factory(config)(mode, builder.add_packet, builder.add_bytes_only)


def source_factory(config: Config):
    """Returns factory(mode, on_packet, on_bytes) for the source switcher.

    'real' uses --source scapy / procnet when given, else tries scapy first, then /proc/net.
    'simulate' makes fake traffic.
    """
    def factory(mode, on_packet, on_bytes):
        if mode == "simulate":
            from capture.simulator import Simulator
            return Simulator(on_packet)
        source = config.source if config.source in ("scapy", "procnet") else "auto"
        return _real_source(source, config, on_packet, on_bytes)
    return factory


def _real_source(source: str, config: Config, on_packet, on_bytes):
    if source == "auto":
        from capture.scapy_capture import can_sniff
        from capture.proc_net_capture import can_read_proc_net
        if can_sniff():
            source = "scapy"
        elif can_read_proc_net():
            source = "procnet"
        else:
            raise RuntimeError("No capture source works here. Run as administrator/root, "
                               "or use --source simulate for fake data.")
    if source == "scapy":
        from capture.scapy_capture import ScapyCapture
        return ScapyCapture(on_packet, iface=config.iface)
    if source == "procnet":
        from capture.proc_net_capture import ProcNetCapture
        return ProcNetCapture(on_packet, on_bytes)
    raise RuntimeError(f"unknown source: {source}")


class LocalNetworkSwitch:
    """Refuses every client that is not on this computer while the Local network switch
    is off. The tunnel arrives from cloudflared on 127.0.0.1, so it is not affected."""

    def __init__(self, app, presence: Presence):
        self.app = app
        self.presence = presence

    async def __call__(self, scope, receive, send):
        if scope["type"] in ("http", "websocket"):
            client = scope.get("client")
            if not self.presence.allows_client(client[0] if client else None):
                if scope["type"] == "websocket":
                    await send({"type": "websocket.close", "code": 1008})
                    return
                await send({"type": "http.response.start", "status": 403,
                            "headers": [(b"content-type", b"text/plain")]})
                await send({"type": "http.response.body",
                            "body": b"NetGuard: the local network is switched off on this backend"})
                return
        await self.app(scope, receive, send)


def create_app(config: Config, verifier: Verifier, source=None, presence: Optional[Presence] = None) -> FastAPI:
    registry = EndpointRegistry()
    builder = SnapshotBuilder(registry, max_packets=config.max_packets)
    # The switcher holds the source in use; the app can swap real <-> fake traffic.
    # In real mode the laptop's own addresses are shown as "This computer".
    # A custom source (tests) must be wired to the builder by the caller.
    capture = SourceSwitcher(
        builder, source_factory(config),
        own_ips=netinfo.own_ip_addresses() if source is None else (),
        capture=source,
        mode="simulate" if config.source == "simulate" else "real")
    # Intrusion detection: sees every packet the builder gets (also ARP), see ids/__init__.py
    ids = IdsEngine(enabled=config.ids, model=config.ids_model, rules_dir=config.rules_dir,
                    warmup=config.ids_warmup)
    ids.source_name = lambda: capture.name
    ids.tag_packet = builder.tag_packet
    builder.ids = ids if config.ids else None
    hub_holder = {}
    if presence is not None:
        # only the account this backend is logged in to may connect
        verifier = OwnerOnlyVerifier(verifier, lambda: presence.account.uid if presence.account else None)

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        hub = StreamHub(builder, lambda: capture.name, config.interval_sec, switcher=capture, ids=ids,
                        presence=presence)
        hub_holder["hub"] = hub
        app.state.hub = hub
        ids.start()
        capture.start()
        hub.start()
        if presence is not None:
            loop = asyncio.get_running_loop()
            presence.add_listener(
                lambda state: asyncio.run_coroutine_threadsafe(hub.access_changed(state), loop))
            await asyncio.to_thread(presence.start)   # Firebase record, heartbeat, tunnel
        try:
            yield
        finally:
            if presence is not None:
                await asyncio.to_thread(presence.stop)
            await hub.stop()
            capture.stop()
            ids.stop()

    app = FastAPI(title="NetGuard backend", version=str(PROTOCOL_VERSION), lifespan=lifespan)
    app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])
    if presence is not None:
        app.add_middleware(LocalNetworkSwitch, presence=presence)
    app.state.presence = presence
    app.state.builder = builder
    app.state.capture = capture
    if presence is not None:
        presence.source_mode = lambda: capture.mode   # real or fake right now
    app.state.ids = ids

    async def check_token(token: Optional[str]):
        # firebase verification may use the network, so keep it off the event loop
        return await asyncio.to_thread(verifier.verify, token)

    @app.get("/health")
    async def health(token: Optional[str] = Query(None), authorization: Optional[str] = Header(None)):
        if token is None and authorization and authorization.lower().startswith("bearer "):
            token = authorization[7:]
        try:
            await check_token(token)
        except AuthError as error:
            raise HTTPException(status_code=401, detail=str(error))
        hub = hub_holder.get("hub")
        return {
            "status": "ok",
            "version": PROTOCOL_VERSION,
            "source": capture.name,
            "mode": capture.mode,                 # "real" or "simulate"
            "auth": verifier.name,
            "interval_sec": hub.interval_sec if hub else config.interval_sec,
            "clients": len(hub.clients) if hub else 0,
            "capture_error": capture.error,
            "ids_capabilities": ids.capabilities(with_stats=True),   # engines, bad rule files, scan counts
            "access": presence.state() if presence is not None else None,
        }

    def pairing_hosts():
        if presence is not None and not presence.local_enabled:
            return []                       # local network switched off
        # a backend bound to 127.0.0.1 can only be reached from this device
        if config.host in ("127.0.0.1", "localhost"):
            return ["127.0.0.1"]
        if config.host not in ("0.0.0.0", ""):
            return [config.host]
        return netinfo.lan_ipv4_addresses()

    # Pairing (setup 2). Shows no secret: only the address the phone must use.
    # The live data still needs a Firebase login.
    @app.get("/pair.json")
    async def pair_json():
        hosts = pairing_hosts()
        name = netinfo.device_name()
        return {
            "name": name,
            "hosts": hosts,
            "port": config.port,
            "version": PROTOCOL_VERSION,
            "auth": verifier.name,
            "payload": netinfo.pairing_payload(hosts, config.port, name) if hosts else None,
        }

    @app.get("/pair", response_class=HTMLResponse)
    async def pair_page():
        import segno
        hosts = pairing_hosts()
        name = netinfo.device_name()
        qr_svg = ""
        if hosts:
            qr = segno.make(netinfo.pairing_payload(hosts, config.port, name), error="m")
            qr_svg = qr.svg_inline(scale=6, dark="#0e1621", light="#ffffff")
        return pairing_page.render(qr_svg, name, hosts, config.port,
                                   local_only=config.host in ("127.0.0.1", "localhost"))

    @app.websocket("/ws")
    async def stream(websocket: WebSocket):
        try:
            await check_token(websocket.query_params.get("token"))
        except AuthError:
            await websocket.close(code=1008)       # policy violation: refused before accepting
            return
        await websocket.accept()
        hub: StreamHub = app.state.hub
        await websocket.send_json(hub.hello())
        hub.clients.add(websocket)
        try:
            while True:
                text = await websocket.receive_text()
                await hub.handle_message(websocket, text)
        except WebSocketDisconnect:
            pass
        finally:
            hub.clients.discard(websocket)

    # Setup 3: the backend also hands out the Flutter web app, so the browser
    # opens http://localhost:8765 and the app talks to the same address.
    if config.web_dir:
        from fastapi.staticfiles import StaticFiles
        if not os.path.isfile(os.path.join(config.web_dir, "index.html")):
            raise RuntimeError(f"--web-dir {config.web_dir} has no index.html. "
                               "Build the app first: flutter build web")
        app.mount("/", StaticFiles(directory=config.web_dir, html=True), name="web")

    return app


def parse_args(argv=None) -> Config:
    parser = argparse.ArgumentParser(description="NetGuard traffic backend")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--source", choices=["auto", "scapy", "procnet", "simulate"], default="auto")
    parser.add_argument("--iface", default=None, help="network interface for scapy")
    parser.add_argument("--interval", type=float, default=1.0, help="starting interval in seconds")
    parser.add_argument("--auth", choices=["firebase-admin", "google-auth", "none"], default="firebase-admin")
    parser.add_argument("--service-account", default=None, help="Firebase service-account JSON (firebase-admin)")
    parser.add_argument("--project-id", default=os.environ.get("NETGUARD_PROJECT_ID"),
                        help="Firebase project id (google-auth); or set NETGUARD_PROJECT_ID")
    parser.add_argument("--web-dir", default=None, help="serve this Flutter web build at / (setup 3)")
    parser.add_argument("--no-qr", action="store_true", help="do not print the pairing QR code")
    parser.add_argument("--list-ifaces", action="store_true", help="list network cards and exit")
    parser.add_argument("--ids", choices=["on", "off"], default="on", help="intrusion detection (default on)")
    parser.add_argument("--ids-model", choices=["auto", "pyod", "sklearn", "zscore"], default="auto",
                        help="anomaly engine; auto = PyOD, then scikit-learn, then built-in z-score")
    parser.add_argument("--rules-dir", default=None, help="folder with extra .yar rules (default backend/rules)")
    parser.add_argument("--account", choices=["ask", "none"], default=None,
                        help="ask = log in at start so the app can find this backend "
                             "(default, except with --auth none)")
    parser.add_argument("--no-tunnel", action="store_true",
                        help="do not start the Cloudflare tunnel (it starts by default)")
    parser.add_argument("--ids-warmup", type=int, default=60,
                        help="intervals with traffic the anomaly layer learns from (default 60)")
    args = parser.parse_args(argv)
    config = Config(host=args.host, port=args.port, source=args.source, iface=args.iface,
                    interval_sec=args.interval, auth=args.auth,
                    service_account=args.service_account, project_id=args.project_id,
                    web_dir=args.web_dir, show_qr=not args.no_qr, list_ifaces=args.list_ifaces,
                    ids=args.ids == "on", ids_model=args.ids_model, rules_dir=args.rules_dir,
                    ids_warmup=args.ids_warmup, tunnel=not args.no_tunnel,
                    # --auth none is test mode: no login unless asked for
                    account=args.account or ("none" if args.auth == "none" else "ask"))
    return config


def log_in(config: Config) -> Optional[CloudAccount]:
    """Asks for the NetGuard email and password, so this backend is saved under that
    account. NETGUARD_EMAIL / NETGUARD_PASSWORD are used instead when set (tests only)."""
    if config.account == "none":
        print("Account: not signed in (--account none). The app cannot suggest this backend.")
        return None
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    try:
        account = CloudAccount(find_web_api_key(root), config.project_id or DEFAULT_PROJECT_ID)
    except CloudError as error:
        raise RuntimeError(f"cannot log in: {error}. Or start with --account none.")
    email = os.environ.get("NETGUARD_EMAIL")
    password = os.environ.get("NETGUARD_PASSWORD")
    if email and password:
        account.sign_in(email, password)
        print(f"Account: signed in as {account.email}")
        return account
    if not sys.stdin.isatty():
        raise RuntimeError("cannot ask for the login here (no terminal). Use --account none.")
    print("Log in with your NetGuard account (the same email and password as in the app).")
    print("No account yet? Type new as the email to create one here.")
    for attempt in range(3):
        email = input("Email: ").strip()
        try:
            if email.lower() == "new":
                return register(account)
            password = getpass.getpass("Password (not shown): ")
            account.sign_in(email, password)
            print(f"Account: signed in as {account.email}")
            return account
        except CloudError as error:
            print(f"Login failed: {error}." + (" Try again." if attempt < 2 else ""))
    raise RuntimeError("login failed 3 times. Start again, or use --account none.")


def register(account: CloudAccount, ask=input, ask_secret=getpass.getpass) -> CloudAccount:
    """Creates a new NetGuard account from the backend window (the same as Register in the
    app), logs in with it and writes the user's profile. Raises CloudError."""
    print("Create a NetGuard account. You log in to the app with the same email and password.")
    name = ask("Your name (optional): ").strip()
    email = ask("Email: ").strip()
    password = ask_secret(f"Password, at least {MIN_PASSWORD} characters (not shown): ")
    if ask_secret("Password again: ") != password:
        raise CloudError("the two passwords are not the same")
    account.sign_up(email, password)
    try:
        account.create_profile(name)
    except CloudError as error:
        # The account exists and works; the app writes the profile on its first login instead.
        print(f"Account created, but the profile was not saved yet ({error}).")
    print(f"Account: created and signed in as {account.email}")
    return account


def run_console(presence: Presence) -> None:
    """Reads commands like 'tunnel off' typed in the backend's terminal."""
    def loop():
        while True:
            try:
                line = sys.stdin.readline()
            except (OSError, ValueError):
                return
            if not line:                     # stdin closed
                return
            answer = presence.command(line)
            if answer:
                print(answer, flush=True)
    threading.Thread(target=loop, daemon=True).start()


def make_presence(config: Config, verifier: Verifier, account: Optional[CloudAccount]) -> Presence:
    from tunnel import Tunnel
    presence = Presence(
        port=config.port, host=config.host, name=netinfo.device_name(), version=PROTOCOL_VERSION,
        auth=verifier.name,
        source_mode=lambda: "simulate" if config.source == "simulate" else "real",  # create_app sets the live one
        lan_networks=lambda: netinfo.lan_networks(netinfo.lan_ipv4_addresses()),
        account=account, tunnel_factory=lambda port, on_change: Tunnel(port, on_change),
        tunnel=config.tunnel)
    if config.tunnel and not presence.tunnel_available:
        print(f"Tunnel: not started ({presence.tunnel_error})")
    return presence


def print_interfaces() -> None:
    rows = netinfo.interface_table()
    if not rows:
        print("scapy is not installed or cannot list network cards.")
        return
    print(f"{'':2}{'IP address':16}  Name / description")
    for row in rows:
        mark = "* " if row["default"] else "  "
        print(f"{mark}{row['ip'] or '-':16}  {row['name']}  {row['description']}")
    print("* = used when --iface is not given. Use --iface \"<name>\" to choose another one.")


def print_pairing(config: Config) -> None:
    if config.host in ("127.0.0.1", "localhost"):
        print("Only this device can connect (setups 1 and 3). App address: 127.0.0.1:%d" % config.port)
        return
    hosts = netinfo.lan_ipv4_addresses() if config.host in ("0.0.0.0", "") else [config.host]
    if not hosts:
        print("No Wi-Fi/LAN address found: connect this computer to a network for setup 2.")
        return
    print(f"Phone pairing (setup 2): address {hosts[0]}:{config.port}")
    print(f"  QR page on this computer: http://localhost:{config.port}/pair")
    if config.show_qr:
        try:
            import segno
            segno.make(netinfo.pairing_payload(hosts, config.port, netinfo.device_name()),
                       error="m").terminal(compact=True)
        except Exception:
            pass


def port_in_use(port: int) -> bool:
    """True when something already answers on this port on this computer. Checked before
    the login: Windows lets a second server listen on 127.0.0.1 while another one listens
    on 0.0.0.0 with the same port, and then requests reach either of them."""
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.settimeout(0.5)
        return sock.connect_ex(("127.0.0.1", port)) == 0


def main(argv=None) -> None:
    import uvicorn
    config = parse_args(argv)
    if config.list_ifaces:
        print_interfaces()
        return
    if port_in_use(config.port):
        print(f"ERROR: port {config.port} is already in use, most likely by another NetGuard backend. "
              f"Stop that one first (Ctrl+C in its window), or start this one on another port "
              f"(-Port {config.port + 1} with the start scripts).")
        sys.exit(1)
    try:
        verifier = build_verifier(config.auth, config.service_account, config.project_id)
        account = log_in(config)
        presence = make_presence(config, verifier, account)
        app = create_app(config, verifier, presence=presence)
    except (AuthError, RuntimeError, CloudError) as error:
        print("ERROR:", error)
        sys.exit(1)
    if verifier.name == "none":
        print("WARNING: --auth none. Anyone who can reach this port can read the stream.")
    print(f"NetGuard backend: source={app.state.capture.name} auth={verifier.name} "
          f"port={config.port} interval={config.interval_sec}s")
    print(app.state.ids.summary())
    iface = getattr(app.state.capture, "iface_label", None)
    if iface:
        print(f"Capturing on: {iface}   (see --list-ifaces)")
    print_pairing(config)
    if config.web_dir:
        print(f"Web app (setup 3): open http://localhost:{config.port} in Chrome")
    if sys.stdin.isatty():
        print("Type help for the commands (tunnel on/off, local on/off, status).")
        run_console(presence)
    # keep-alive pings every 20 s so Cloudflare / carrier proxies do not drop idle streams
    # proxy_headers=False: the client address is the real connection, never a header a
    # proxy added. cloudflared adds X-Forwarded-For; trusting it would make tunnel
    # visitors look like network devices, and the Local network switch would refuse them.
    uvicorn.run(app, host=config.host, port=config.port, ws_ping_interval=20, ws_ping_timeout=20,
                log_level="warning", proxy_headers=False)


if __name__ == "__main__":
    main()
