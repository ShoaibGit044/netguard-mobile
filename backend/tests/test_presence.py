"""Version 2.3: the backend logs in, saves where it can be reached in Firebase, and has
the Local network and Tunnel switches. Firebase and cloudflared are faked here; the
real emulator run is in docs/testing.md (M33 to M38)."""
import datetime as dt
import io
import json

import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

import netinfo
from auth import AuthError, NoAuthVerifier, OwnerOnlyVerifier, Verifier
from cloud_account import CloudAccount, CloudError, find_web_api_key, to_value
from config import Config
from main import create_app, parse_args, register
from presence import Presence, backend_id, is_loopback
from tunnel import Tunnel


# ---------------------------------------------------------------- fakes
class FakeResponse:
    def __init__(self, status, body):
        self.status_code = status
        self._body = body

    def json(self):
        return self._body


class FakeHttp:
    """Plays Firebase: login, token refresh, commit and delete."""

    def __init__(self, password="right"):
        self.password = password
        self.calls = []
        self.fail_writes = False
        self.existing = {"alice@example.com"}

    def post(self, url, json=None, data=None, headers=None, timeout=None):
        self.calls.append(("POST", url, json, data, headers))
        if "signInWithPassword" in url:
            if json["password"] != self.password:
                return FakeResponse(400, {"error": {"message": "INVALID_LOGIN_CREDENTIALS"}})
            return FakeResponse(200, {"idToken": "id1", "refreshToken": "r1", "expiresIn": "3600",
                                      "localId": "alice", "email": json["email"]})
        if "accounts:signUp" in url:
            if json["email"] in self.existing:
                return FakeResponse(400, {"error": {"message": "EMAIL_EXISTS"}})
            return FakeResponse(200, {"idToken": "idN", "refreshToken": "rN", "expiresIn": "3600",
                                      "localId": "newbie", "email": json["email"].lower()})
        if url.endswith("/v1/token?key=KEY"):
            return FakeResponse(200, {"id_token": "id2", "refresh_token": "r2", "expires_in": "3600"})
        if url.endswith("documents:commit"):
            if self.fail_writes:
                return FakeResponse(403, {"error": {"status": "PERMISSION_DENIED"}})
            return FakeResponse(200, {})
        return FakeResponse(404, {})

    def delete(self, url, headers=None, timeout=None):
        self.calls.append(("DELETE", url, None, None, headers))
        return FakeResponse(200, {})

    def writes(self):
        return [c for c in self.calls if c[1].endswith("documents:commit")]


class Clock:
    def __init__(self):
        self.t = 1000.0

    def __call__(self):
        return self.t


class FakeTunnel:
    def __init__(self, port, on_change):
        self.port = port
        self.on_change = on_change
        self.started = 0
        self.stopped = 0

    def start(self):
        self.started += 1

    def stop(self):
        self.stopped += 1

    def give_url(self, url="https://blue-cat.trycloudflare.com"):
        self.on_change(url, None)


@pytest.fixture
def account():
    acc = CloudAccount("KEY", "demo-netguard", session=FakeHttp(), clock=Clock())
    acc.sign_in("alice@example.com", "right")
    return acc


def make_presence(account=None, host="0.0.0.0", auth="google-auth", tunnel=True, log=None):
    holder = {}

    def factory(port, on_change):
        holder["tunnel"] = FakeTunnel(port, on_change)
        return holder["tunnel"]
    p = Presence(port=8765, host=host, name="LAPTOP", version=1, auth=auth,
                 source_mode=lambda: "real",
                 lan_networks=lambda: [{"ip": "10.120.11.90", "prefix": 16}],
                 account=account, tunnel_factory=factory, tunnel=tunnel,
                 log=log or (lambda text: None), doc_id="abc123",
                 now=lambda: dt.datetime(2026, 12, 14, 12, 0, tzinfo=dt.timezone.utc))
    return p, holder.get("tunnel")


# ---------------------------------------------------------------- cloud_account.py
def test_to_value_covers_every_type():
    when = dt.datetime(2026, 12, 14, 12, 0, tzinfo=dt.timezone.utc)
    assert to_value(True) == {"booleanValue": True}            # not an integer
    assert to_value(8765) == {"integerValue": "8765"}
    assert to_value(1.5) == {"doubleValue": 1.5}
    assert to_value(None) == {"nullValue": None}
    assert to_value(when) == {"timestampValue": "2026-12-14T12:00:00.000000Z"}
    assert to_value([{"ip": "1.2.3.4", "prefix": 24}]) == {"arrayValue": {"values": [
        {"mapValue": {"fields": {"ip": {"stringValue": "1.2.3.4"}, "prefix": {"integerValue": "24"}}}}]}}
    with pytest.raises(TypeError):
        to_value(object())


def test_web_api_key_comes_from_the_web_options(tmp_path, monkeypatch):
    monkeypatch.delenv("NETGUARD_FIREBASE_API_KEY", raising=False)
    lib = tmp_path / "app" / "lib"
    lib.mkdir(parents=True)
    (lib / "firebase_options.dart").write_text(
        "static const FirebaseOptions android = FirebaseOptions(\n apiKey: 'ANDROID',\n);\n"
        "static const FirebaseOptions web = FirebaseOptions(\n apiKey: 'WEBKEY',\n appId: 'x',\n);\n")
    assert find_web_api_key(str(tmp_path)) == "WEBKEY"
    monkeypatch.setenv("NETGUARD_FIREBASE_API_KEY", "FROMENV")
    assert find_web_api_key(str(tmp_path)) == "FROMENV"
    monkeypatch.delenv("NETGUARD_FIREBASE_API_KEY")
    assert find_web_api_key(str(tmp_path / "nowhere")) is None


def test_sign_in_and_wrong_password():
    http = FakeHttp()
    acc = CloudAccount("KEY", "demo-netguard", session=http, clock=Clock())
    with pytest.raises(CloudError, match="wrong email or password"):
        acc.sign_in("alice@example.com", "wrong")
    assert not acc.signed_in
    assert acc.sign_in("alice@example.com", "right") == "alice"
    assert acc.signed_in and acc.email == "alice@example.com"
    with pytest.raises(CloudError):
        CloudAccount("", "demo-netguard", session=http)


def test_sign_up_creates_the_account_and_its_profile():
    http = FakeHttp()
    acc = CloudAccount("KEY", "demo-netguard", session=http, clock=Clock())
    assert acc.sign_up("New@Example.com", "secret1") == "newbie"
    assert acc.email == "new@example.com" and acc.id_token() == "idN"
    acc.create_profile("Hamid")
    write = http.writes()[-1][2]["writes"][0]
    assert write["update"]["name"].endswith("/documents/users/newbie")
    fields = write["update"]["fields"]
    # exactly what the users/{uid} create rule allows: role user, email from the token
    assert fields["role"] == {"stringValue": "user"}
    assert fields["email"] == {"stringValue": "new@example.com"}
    assert fields["displayName"] == {"stringValue": "Hamid"}
    assert write["updateTransforms"] == [{"fieldPath": "createdAt", "setToServerValue": "REQUEST_TIME"}]
    assert write["currentDocument"] == {"exists": False}   # never overwrites a profile


def test_sign_up_errors_are_plain():
    acc = CloudAccount("KEY", "demo-netguard", session=FakeHttp(), clock=Clock())
    with pytest.raises(CloudError, match="at least 6"):
        acc.sign_up("x@example.com", "12345")                # checked before asking Firebase
    with pytest.raises(CloudError, match="already has an account"):
        acc.sign_up("alice@example.com", "secret1")
    with pytest.raises(CloudError, match="not signed in"):
        acc.create_profile()


def test_register_in_the_backend_window(capsys):
    http = FakeHttp()
    acc = CloudAccount("KEY", "demo-netguard", session=http, clock=Clock())
    answers = iter(["", "me@example.com"])
    secrets = iter(["secret1", "secret1"])
    assert register(acc, ask=lambda _: next(answers), ask_secret=lambda _: next(secrets)) is acc
    assert acc.uid == "newbie"
    assert http.writes()[-1][2]["writes"][0]["update"]["fields"]["displayName"] == {"stringValue": "me"}
    assert "created and signed in" in capsys.readouterr().out

    other = CloudAccount("KEY", "demo-netguard", session=FakeHttp(), clock=Clock())
    secrets = iter(["secret1", "secret2"])
    with pytest.raises(CloudError, match="not the same"):
        register(other, ask=lambda _: "x@example.com", ask_secret=lambda _: next(secrets))
    assert other.uid is None


def test_register_keeps_the_account_when_the_profile_fails(capsys):
    http = FakeHttp()
    http.fail_writes = True
    acc = CloudAccount("KEY", "demo-netguard", session=http, clock=Clock())
    answers = iter(["Ali", "ali@example.com"])
    register(acc, ask=lambda _: next(answers), ask_secret=lambda _: "secret1")
    out = capsys.readouterr().out
    assert acc.signed_in and "profile was not saved yet" in out


def test_token_is_refreshed_before_it_runs_out(account):
    assert account.id_token() == "id1"
    account.clock.t += 3600 - 200                # less than 5 minutes left
    assert account.id_token() == "id2"
    account.sign_out()
    with pytest.raises(CloudError, match="not signed in"):
        account.id_token()


def test_set_doc_uses_firebase_time_and_delete(account):
    account.set_doc("users/alice/backends/b1", {"port": 8765}, server_time_fields=["lastSeen"])
    _, url, body, _, headers = account.http.writes()[-1]
    write = body["writes"][0]
    assert write["update"]["name"].endswith("/documents/users/alice/backends/b1")
    assert write["update"]["fields"]["port"] == {"integerValue": "8765"}
    assert write["updateTransforms"] == [{"fieldPath": "lastSeen", "setToServerValue": "REQUEST_TIME"}]
    assert headers == {"Authorization": "Bearer id1"}
    account.delete_doc("users/alice/backends/b1")
    assert account.http.calls[-1][0] == "DELETE"
    account.http.fail_writes = True
    with pytest.raises(CloudError, match="permission denied"):
        account.set_doc("users/alice/backends/b1", {})


def test_emulator_hosts_are_used_when_set(monkeypatch):
    monkeypatch.setenv("FIREBASE_AUTH_EMULATOR_HOST", "127.0.0.1:9099")
    monkeypatch.setenv("FIRESTORE_EMULATOR_HOST", "127.0.0.1:8080")
    acc = CloudAccount("KEY", "demo-netguard", session=FakeHttp())
    assert acc.auth_host == "http://127.0.0.1:9099/identitytoolkit.googleapis.com"
    assert acc.store_host == "http://127.0.0.1:8080"


# ---------------------------------------------------------------- netinfo.py
def test_prefix_length_from_the_route_table():
    routes = [
        (0, 0, "10.120.0.1", "wifi", "10.120.11.90", 40),                       # default route
        (0x0A780000, 0xFFFF0000, "0.0.0.0", "wifi", "10.120.11.90", 296),       # 10.120.0.0/16
        (0x0A780B5A, 0xFFFFFFFF, "0.0.0.0", "wifi", "10.120.11.90", 296),       # host route
        (0xE0000000, 0xF0000000, "0.0.0.0", "wifi", "10.120.11.90", 296),       # multicast
    ]
    assert netinfo.prefix_length("10.120.11.90", routes) == 16
    assert netinfo.prefix_length("192.168.0.5", routes) == 24                  # unknown: guess /24
    assert netinfo.lan_networks(["10.120.11.90"], routes) == [{"ip": "10.120.11.90", "prefix": 16}]


# ---------------------------------------------------------------- presence.py
def test_backend_id_is_kept_in_a_file(tmp_path):
    path = tmp_path / ".backend_id"
    first = backend_id(str(path))
    assert len(first) == 20 and backend_id(str(path)) == first


def test_is_loopback():
    assert is_loopback("127.0.0.1") and is_loopback("::1") and is_loopback("testclient")
    assert not is_loopback("10.120.11.90") and not is_loopback(None) and not is_loopback("nonsense")


def test_record_and_start_with_the_tunnel(account):
    p, tunnel = make_presence(account)
    p.start()
    assert tunnel.started == 1 and p.tunnel_enabled
    tunnel.give_url()
    record = account.http.writes()[-1][2]["writes"][0]["update"]["fields"]
    assert record["tunnelUrl"] == {"stringValue": "https://blue-cat.trycloudflare.com"}
    assert record["localEnabled"] == {"booleanValue": True}
    assert record["lanHosts"]["arrayValue"]["values"][0]["mapValue"]["fields"]["prefix"] == {"integerValue": "16"}
    assert record["expireAt"] == {"timestampValue": "2026-12-14T12:10:00.000000Z"}
    assert p.path == "users/alice/backends/abc123"
    assert p.state()["registered"] is True
    p.stop()
    assert tunnel.stopped == 1
    assert account.http.calls[-1][0] == "DELETE"


def test_local_switch_refuses_other_devices(account):
    p, _ = make_presence(account, tunnel=False)
    seen = []
    p.add_listener(seen.append)
    assert p.allows_client("10.120.5.5")
    assert p.set_local(False) == "local network off"
    assert not p.allows_client("10.120.5.5") and p.allows_client("127.0.0.1")
    assert seen[-1]["local_enabled"] is False and seen[-1]["lan_hosts"] == []
    fields = account.http.writes()[-1][2]["writes"][0]["update"]["fields"]
    assert fields["lanHosts"] == {"arrayValue": {"values": []}}
    assert p.set_local(False) == "local network is already off"
    p.set_local(True)
    assert p.allows_client("10.120.5.5")


def test_browser_setup_has_no_local_network(account):
    p, _ = make_presence(account, host="127.0.0.1", tunnel=False)
    assert not p.local_available and not p.local_enabled
    with pytest.raises(ValueError, match="127.0.0.1"):
        p.set_local(True)


def test_no_tunnel_without_a_login_check(account):
    p, tunnel = make_presence(account, auth="none")
    assert tunnel is None and not p.tunnel_available
    with pytest.raises(ValueError, match="login check"):
        p.set_tunnel(True)
    p.start()
    assert not p.tunnel_enabled


def test_tunnel_off_and_on_and_failure(account):
    logs = []
    p, tunnel = make_presence(account, log=logs.append)
    p.start()
    tunnel.give_url()
    assert p.set_tunnel(False) == "tunnel off"
    assert p.tunnel_url is None and tunnel.stopped == 1
    assert "starting" in p.set_tunnel(True)
    tunnel.on_change(None, "cloudflared stopped (exit code 1)")
    assert not p.tunnel_enabled and p.tunnel_error.startswith("cloudflared stopped")
    assert any("cloudflared stopped" in line for line in logs)


def test_nothing_is_written_after_stop(account):
    # Ctrl+C reaches cloudflared too; its "stopped" event must not bring the record back
    p, tunnel = make_presence(account)
    p.start()
    tunnel.give_url()
    p.stop()
    writes = len(account.http.writes())
    tunnel.on_change(None, "cloudflared stopped (exit code 1)")
    assert p.publish() is False
    assert len(account.http.writes()) == writes
    assert account.http.calls[-1][0] == "DELETE"


def test_firebase_refusal_is_remembered_and_reported(account):
    logs = []
    p, _ = make_presence(account, tunnel=False, log=logs.append)
    account.http.fail_writes = True
    assert p.publish() is False and p.publish() is False
    assert p.state()["registered"] is False
    assert len([line for line in logs if "could not save" in line]) == 1      # said once, not every 30 s
    account.http.fail_writes = False
    assert p.publish() is True and "saved again" in logs[-1]


def test_without_an_account_nothing_is_written():
    p, _ = make_presence(None, tunnel=False)
    p.start()
    assert p.path is None and p.publish() is False
    assert "not signed in" in p.status_text()
    p.stop()


def test_console_commands(account):
    p, tunnel = make_presence(account)
    p.start()
    tunnel.give_url()
    assert "tunnel on|off" in p.command("help")
    status = p.command("status")
    assert "10.120.11.90/16" in status and "blue-cat" in status and "alice@example.com, saved" in status
    assert p.command("LOCAL OFF") == "local network off"
    assert p.command("tunnel off") == "tunnel off"
    assert p.command("tunnel maybe").startswith("unknown command")
    assert p.command("   ") == ""


# ---------------------------------------------------------------- tunnel.py
class FakeProcess:
    def __init__(self, lines, code=0):
        self.stderr = io.StringIO("".join(lines))
        self.returncode = code
        self.terminated = False

    def wait(self, timeout=None):
        return self.returncode

    def terminate(self):
        self.terminated = True

    def kill(self):
        pass


def test_tunnel_reads_the_address_from_cloudflared():
    events = []
    lines = ["INF Requesting new quick Tunnel on trycloudflare.com...\n",
             "INF |  https://red-fox-hill.trycloudflare.com  |\n"]
    process = FakeProcess(lines)
    t = Tunnel(8765, lambda url, err: events.append((url, err)), binary="cloudflared",
               popen=lambda *a, **k: process, url_timeout=30)
    t._process = process
    t._read_output(process)          # address printed, but not registered yet: not passed on
    assert events[0] == (None, "cloudflared stopped (exit code 0)")
    events.clear()
    process = FakeProcess(lines + ["INF Registered tunnel connection connIndex=0 location=sin01\n"])
    t._process = process
    t._read_output(process)
    assert events[0] == ("https://red-fox-hill.trycloudflare.com", None)


def test_tunnel_shows_a_failed_line_without_err():
    # the real line from the laptop on 16 Dec: no "ERR" and no "error" in it
    events = []
    process = FakeProcess(["2026-12-15T20:11:58Z INF Requesting new quick Tunnel on trycloudflare.com...\n",
                           'failed to request quick Tunnel: Post "https://api.trycloudflare.com/tunnel": '
                           "context deadline exceeded (Client.Timeout exceeded while awaiting headers)\n"], code=1)
    t = Tunnel(8765, lambda url, err: events.append((url, err)), binary="cloudflared",
               popen=lambda *a, **k: process, url_timeout=30)
    t._process = process
    t._read_output(process)
    assert events[0][1].startswith("cloudflared stopped (exit code 1): failed to request quick Tunnel")


def test_tunnel_says_why_cloudflared_stopped():
    events = []
    process = FakeProcess(["2026-12-14T10:46:01Z INF Requesting new quick Tunnel on trycloudflare.com...\n",
                           "2026-12-14T10:46:02Z ERR Error unmarshaling QuickTunnel response: "
                           "error code: 1015\n"], code=1)
    t = Tunnel(8765, lambda url, err: events.append((url, err)), binary="cloudflared",
               popen=lambda *a, **k: process, url_timeout=30)
    t._process = process
    t._read_output(process)
    assert events == [(None, "cloudflared stopped (exit code 1): Error unmarshaling QuickTunnel "
                             "response: error code: 1015")]


def test_tunnel_without_cloudflared(monkeypatch):
    import tunnel as tunnel_module
    monkeypatch.setattr(tunnel_module, "find_cloudflared", lambda: None)
    events = []
    t = Tunnel(8765, lambda url, err: events.append((url, err)))
    t.start()
    assert not t.running and "not installed" in events[-1][1]


# ---------------------------------------------------------------- auth.py
class UidVerifier(Verifier):
    name = "fake"

    def verify(self, token):
        if token in ("alice", "bob"):
            return {"uid": token}
        raise AuthError("bad token")


def test_only_the_owner_may_connect():
    v = OwnerOnlyVerifier(UidVerifier(), lambda: "alice")
    assert v.verify("alice")["uid"] == "alice"
    with pytest.raises(AuthError, match="another account"):
        v.verify("bob")
    assert OwnerOnlyVerifier(UidVerifier(), lambda: None).verify("bob")["uid"] == "bob"
    assert OwnerOnlyVerifier(NoAuthVerifier(), lambda: "alice").verify(None)


# ---------------------------------------------------------------- the server
def test_parse_args_defaults():
    assert parse_args([]).account == "ask" and parse_args([]).tunnel is True
    assert parse_args(["--auth", "none"]).account == "none"          # test mode: no login
    assert parse_args(["--auth", "none", "--account", "ask"]).account == "ask"
    assert parse_args(["--no-tunnel"]).tunnel is False


def server(account, client_host="127.0.0.1"):
    p, tunnel = make_presence(account)
    app = create_app(Config(source="simulate", interval_sec=0.5), UidVerifier(), presence=p)
    return TestClient(app, client=(client_host, 50000)), p, tunnel


def test_health_shows_the_switches_and_only_the_owner_gets_in(account):
    client, p, tunnel = server(account)
    with client:
        assert tunnel.started == 1                         # the tunnel starts with the backend
        body = client.get("/health?token=alice").json()
        assert body["access"]["local_enabled"] is True and body["access"]["owner"] == "alice@example.com"
        assert client.get("/health?token=bob").status_code == 401
    assert account.http.calls[-1][0] == "DELETE"           # removed from Firebase on stop


def test_local_network_off_refuses_lan_clients(account):
    client, p, _ = server(account, client_host="10.120.5.5")
    with client:
        assert client.get("/health?token=alice").status_code == 200
        p.set_local(False)
        refused = client.get("/health?token=alice")
        assert refused.status_code == 403 and b"local network is switched off" in refused.content
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect("/ws?token=alice") as ws:
                ws.receive_json()


def test_app_can_flip_the_switches_over_the_websocket(account):
    client, p, tunnel = server(account)
    with client:
        with client.websocket_connect("/ws?token=alice") as ws:
            hello = ws.receive_json()
            assert hello["type"] == "hello" and hello["access"]["tunnel_enabled"] is True
            ws.send_text(json.dumps({"action": "set_access", "tunnel": False}))
            for _ in range(30):
                message = ws.receive_json()
                if message["type"] == "access" and message["tunnel_enabled"] is False:
                    break
            else:
                raise AssertionError("no access message")
            assert tunnel.stopped == 1
            ws.send_text(json.dumps({"action": "set_access", "local": "yes"}))
            for _ in range(30):
                message = ws.receive_json()
                if message["type"] == "error":
                    assert "true or false" in message["message"]
                    break
            else:
                raise AssertionError("no error message")
