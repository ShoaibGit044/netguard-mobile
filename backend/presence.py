"""This backend's entry in Firebase, and its two switches: Local network and Tunnel.

While the backend runs, one document says where the app can reach it:

    users/{uid}/backends/{backendId}
        name, platform, port, version, auth, source
        localEnabled, lanHosts [{ip, prefix}]   (empty when the local network is off)
        tunnelEnabled, tunnelUrl                (null until cloudflared gives an address)
        startedAt, lastSeen (Firebase's clock), expireAt

* It is written at start, again every 30 s (lastSeen = "still running"), and whenever a
  switch changes. The app ignores a record whose lastSeen is older than 90 s.
* On a normal stop it is deleted. After a crash nobody deletes it, so expireAt is set
  10 minutes ahead; the app deletes the user's records whose expireAt has passed (a Firestore TTL
  policy would do the same, but needs the paid Blaze plan).
* The switches can be flipped in the backend's terminal (console commands in main.py)
  or from the app (WebSocket action set_access). Off really stops the access: the local
  switch refuses every client that is not on this computer (the tunnel arrives through
  127.0.0.1, so it is not affected), and the tunnel switch stops cloudflared.
"""
import datetime as dt
import ipaddress
import os
import platform
import threading
import uuid
from typing import Callable, List, Optional

from cloud_account import CloudAccount, CloudError

HEARTBEAT_SEC = 30
EXPIRE_AFTER = dt.timedelta(minutes=10)
ID_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".backend_id")


def backend_id(path: str = ID_FILE) -> str:
    """A random id kept in backend/.backend_id, so this computer always updates the same
    record instead of adding a new one at every start."""
    try:
        with open(path, encoding="utf-8") as handle:
            value = handle.read().strip()
        if value:
            return value
    except OSError:
        pass
    value = uuid.uuid4().hex[:20]
    try:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(value)
    except OSError:
        pass                                         # read-only folder: a new id each start
    return value


def is_loopback(host: Optional[str]) -> bool:
    if not host:
        return False
    if host in ("localhost", "testclient"):           # testclient: FastAPI's test client
        return True
    try:
        return ipaddress.ip_address(host.split("%")[0]).is_loopback
    except ValueError:
        return False


class Presence:
    def __init__(self, *, port: int, host: str, name: str, version: int, auth: str,
                 source_mode: Callable[[], str], lan_networks: Callable[[], List[dict]],
                 account: Optional[CloudAccount] = None, tunnel_factory=None,
                 tunnel: bool = True, log: Callable[[str], None] = print,
                 doc_id: Optional[str] = None, now: Callable[[], dt.datetime] = None):
        self.port = port
        self.name = name
        self.version = version
        self.auth = auth
        self.source_mode = source_mode
        self.lan_networks = lan_networks
        self.account = account
        self.log = log
        self.now = now or (lambda: dt.datetime.now(dt.timezone.utc))
        self.doc_id = doc_id or backend_id()
        self.started_at = self.now()
        # A backend bound to 127.0.0.1 cannot be reached from the network at all.
        self.local_available = host not in ("127.0.0.1", "localhost")
        self.local_enabled = self.local_available
        # A tunnel opens the backend to the internet: never without a login check.
        self.tunnel_available = auth != "none" and tunnel_factory is not None
        self.tunnel_enabled = False
        self.tunnel_url: Optional[str] = None
        self.tunnel_error: Optional[str] = None if auth != "none" else "needs a login check (not --auth none)"
        self._tunnel = tunnel_factory(port, self._tunnel_changed) if self.tunnel_available else None
        self._want_tunnel = tunnel and self.tunnel_available
        self.cloud_error: Optional[str] = None
        self._listeners: List[Callable[[dict], None]] = []
        self._stop = threading.Event()
        self._write_lock = threading.Lock()
        self._thread: Optional[threading.Thread] = None

    # ---- what the app sees -------------------------------------------------------------
    @property
    def path(self) -> Optional[str]:
        if self.account is None or not self.account.signed_in:
            return None
        return f"users/{self.account.uid}/backends/{self.doc_id}"

    def state(self) -> dict:
        return {
            "backend_id": self.doc_id,
            "name": self.name,
            "owner": self.account.email if self.account and self.account.signed_in else None,
            "local_available": self.local_available,
            "local_enabled": self.local_enabled,
            "lan_hosts": self.lan_networks() if self.local_enabled else [],
            "tunnel_available": self.tunnel_available,
            "tunnel_enabled": self.tunnel_enabled,
            "tunnel_url": self.tunnel_url,
            "tunnel_error": self.tunnel_error,
            "registered": self.path is not None and self.cloud_error is None,
            "cloud_error": self.cloud_error,
        }

    def record(self) -> dict:
        """The Firestore document (lastSeen is added by Firebase itself)."""
        state = self.state()
        return {
            "name": self.name[:64],
            "platform": platform.system().lower()[:20] or "unknown",
            "port": self.port,
            "version": self.version,
            "auth": self.auth,
            "source": "simulate" if self.source_mode() == "simulate" else "real",
            "localEnabled": self.local_enabled,
            "lanHosts": state["lan_hosts"][:8],
            "tunnelEnabled": self.tunnel_enabled,
            "tunnelUrl": self.tunnel_url,
            "startedAt": self.started_at,
            "expireAt": self.now() + EXPIRE_AFTER,
        }

    def add_listener(self, listener: Callable[[dict], None]) -> None:
        """Called with state() after every switch change (the hub tells connected apps)."""
        self._listeners.append(listener)

    def _changed(self) -> None:
        self.publish()
        state = self.state()
        for listener in list(self._listeners):
            try:
                listener(state)
            except Exception:
                pass

    # ---- the client check (used by the middleware in main.py) --------------------------
    def allows_client(self, host: Optional[str]) -> bool:
        return self.local_enabled or is_loopback(host)

    # ---- switches ----------------------------------------------------------------------
    def set_local(self, enabled: bool) -> str:
        if enabled and not self.local_available:
            raise ValueError("this backend listens only on 127.0.0.1; start it with "
                             "start_laptop_wifi.ps1 to use the local network")
        if enabled == self.local_enabled:
            return f"local network is already {'on' if enabled else 'off'}"
        self.local_enabled = enabled
        self._changed()
        return f"local network {'on' if enabled else 'off'}"

    def set_tunnel(self, enabled: bool) -> str:
        if enabled and not self.tunnel_available:
            raise ValueError(f"no tunnel: {self.tunnel_error or 'not available'}")
        if enabled == self.tunnel_enabled:
            return f"tunnel is already {'on' if enabled else 'off'}"
        self.tunnel_enabled = enabled
        if enabled:
            self.tunnel_error = None
            self._changed()                          # "starting": enabled, no address yet
            self._tunnel.start()
            if not self.tunnel_enabled:              # failed at once, e.g. cloudflared missing
                return f"tunnel could not start: {self.tunnel_error}"
            return "tunnel starting, the address follows in a few seconds"
        self._tunnel.stop()
        self.tunnel_url = None
        self._changed()
        return "tunnel off"

    def _tunnel_changed(self, url: Optional[str], error: Optional[str]) -> None:
        if self._stop.is_set():
            return                   # Ctrl+C also stops cloudflared: not an error, and no new write
        self.tunnel_url = url
        if error:
            self.tunnel_error = error
            self.tunnel_enabled = False
            self.log(f"Tunnel: {error}")
        elif url:
            self.log(f"Tunnel address: {url}")
        self._changed()

    # ---- Firebase ----------------------------------------------------------------------
    def publish(self) -> bool:
        """Writes the record now. Returns False (and remembers why) when Firebase refuses."""
        path = self.path
        if path is None:
            return False
        with self._write_lock:
            if self._stop.is_set():  # stopping: never write the record back after it is deleted
                return False
            try:
                self.account.set_doc(path, self.record(), server_time_fields=["lastSeen"])
            except CloudError as error:
                if str(error) != self.cloud_error:
                    self.log(f"Firebase: could not save this backend ({error})")
                self.cloud_error = str(error)
                return False
        if self.cloud_error:
            self.log("Firebase: this backend is saved again")
        self.cloud_error = None
        return True

    def start(self) -> None:
        if self._want_tunnel:
            self.set_tunnel(True)
        else:
            self.publish()
        if self.path is not None:
            self._thread = threading.Thread(target=self._heartbeat, daemon=True)
            self._thread.start()
        self.log(self.status_text())

    def _heartbeat(self) -> None:
        while not self._stop.wait(HEARTBEAT_SEC):
            self.publish()

    def stop(self) -> None:
        """Normal shutdown: stop the tunnel and remove the record."""
        self._stop.set()
        if self._tunnel is not None:
            self._tunnel.stop()
        path = self.path
        if path is not None:
            try:
                with self._write_lock:
                    self.account.delete_doc(path)
            except CloudError as error:
                self.log(f"Firebase: could not remove this backend ({error}); it expires by itself")

    # ---- the terminal ------------------------------------------------------------------
    def command(self, line: str) -> str:
        """One console command, for example 'tunnel off'. Returns the answer to print."""
        words = line.strip().lower().split()
        if not words:
            return ""
        if words[0] in ("help", "?"):
            return HELP
        if words[0] == "status":
            return self.status_text()
        if len(words) == 2 and words[0] in ("local", "tunnel") and words[1] in ("on", "off"):
            try:
                if words[0] == "local":
                    return self.set_local(words[1] == "on")
                return self.set_tunnel(words[1] == "on")
            except ValueError as error:
                return str(error)
        return f"unknown command: {line.strip()}  (type help)"

    def status_text(self) -> str:
        s = self.state()
        lan = ", ".join(f"{h['ip']}/{h['prefix']}" for h in s["lan_hosts"]) or "-"
        if not s["local_available"]:
            local = "not available (listening on 127.0.0.1 only)"
        else:
            local = f"{'on' if s['local_enabled'] else 'off'}  {lan if s['local_enabled'] else ''}".rstrip()
        if s["tunnel_enabled"]:
            tunnel = f"on  {s['tunnel_url'] or '(starting)'}"
        else:
            tunnel = "off" + (f"  ({s['tunnel_error']})" if s["tunnel_error"] else "")
        if s["owner"]:
            saved = "saved" if s["registered"] else f"NOT saved: {s['cloud_error']}"
            account = f"{s['owner']}, {saved}"
        else:
            account = "not signed in (this backend is not saved in Firebase)"
        return (f"Local network: {local}\nTunnel:        {tunnel}\n"
                f"Account:       {account}")


HELP = """Commands (type and press Enter):
  status        what is on, and the addresses
  local on|off  allow or refuse devices on the local network
  tunnel on|off start or stop the Cloudflare tunnel
  help          this list
Ctrl+C stops the backend and removes it from your account."""
