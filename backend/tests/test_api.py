import json
import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from auth import AuthError, NoAuthVerifier, Verifier
from config import Config
from main import create_app, parse_args


class FakeVerifier(Verifier):
    name = "fake"

    def verify(self, token):
        if token == "good-token":
            return {"uid": "user1"}
        raise AuthError("bad token")


@pytest.fixture
def client():
    app = create_app(Config(source="simulate", interval_sec=0.5), FakeVerifier())
    with TestClient(app) as c:
        yield c


def read_until(ws, wanted_type, limit=20):
    for _ in range(limit):
        message = ws.receive_json()
        if message["type"] == wanted_type:
            return message
    raise AssertionError(f"no {wanted_type} message received")


def test_health_needs_token(client):
    assert client.get("/health").status_code == 401
    assert client.get("/health?token=nope").status_code == 401
    ok = client.get("/health?token=good-token")
    assert ok.status_code == 200 and ok.json()["status"] == "ok" and ok.json()["source"] == "simulate"
    bearer = client.get("/health", headers={"Authorization": "Bearer good-token"})
    assert bearer.status_code == 200


def test_cors_headers_present(client):
    r = client.get("/health?token=good-token", headers={"Origin": "https://example.com"})
    assert r.headers.get("access-control-allow-origin") == "*"


def test_ws_refused_without_valid_token(client):
    for url in ("/ws", "/ws?token=wrong"):
        with pytest.raises(WebSocketDisconnect):
            with client.websocket_connect(url):
                pass


def test_ws_hello_then_snapshots(client):
    with client.websocket_connect("/ws?token=good-token") as ws:
        hello = ws.receive_json()
        assert hello.pop("ids_capabilities")["enabled"] is True    # checked in test_ids_engine.py
        assert hello == {"type": "hello", "version": 1, "source": "simulate", "interval_sec": 0.5,
                         "can_switch_source": True,
                         "capture": {"enabled": True, "filter": {"src": "", "dst": "", "proto": ""}}}
        snap = read_until(ws, "snapshot")
        assert snap["interval_sec"] == 0.5
        for key in ("total_kbps", "packets_per_sec", "by_protocol", "endpoints", "links", "packets", "gateway"):
            assert key in snap


def test_set_interval_changes_timer_and_is_acknowledged(client):
    with client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text(json.dumps({"action": "set_interval", "interval_sec": 2}))
        ack = read_until(ws, "interval")
        assert ack["interval_sec"] == 2.0
        snap = read_until(ws, "snapshot")
        assert snap["interval_sec"] == 2.0
    assert client.get("/health?token=good-token").json()["interval_sec"] == 2.0


@pytest.mark.parametrize("payload", [
    {"action": "set_interval", "interval_sec": 0.1},
    {"action": "set_interval", "interval_sec": 60},
    {"action": "set_interval", "interval_sec": "fast"},
    {"action": "set_interval"},
    {"action": "dance"},
])
def test_bad_messages_give_error_and_keep_connection(client, payload):
    with client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text(json.dumps(payload))
        assert read_until(ws, "error")["message"]
        ws.send_text(json.dumps({"action": "ping"}))
        assert read_until(ws, "pong")["type"] == "pong"       # connection still alive


def test_non_json_message_is_an_error_not_a_crash(client):
    with client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text("this is not json")
        assert read_until(ws, "error")
        ws.send_text("[1, 2, 3]")
        assert read_until(ws, "error")["message"] == "message must be a JSON object"


def test_interval_change_reaches_all_clients(client):
    with client.websocket_connect("/ws?token=good-token") as a, client.websocket_connect("/ws?token=good-token") as b:
        a.receive_json(); b.receive_json()
        a.send_text(json.dumps({"action": "set_interval", "interval_sec": 5}))
        assert read_until(b, "interval")["interval_sec"] == 5.0


def test_no_auth_mode_accepts_anything():
    app = create_app(Config(source="simulate", interval_sec=0.5), NoAuthVerifier())
    with TestClient(app) as c, c.websocket_connect("/ws") as ws:
        assert ws.receive_json()["type"] == "hello"


def test_cli_parsing():
    cfg = parse_args(["--source", "simulate", "--auth", "none", "--port", "9000", "--interval", "2"])
    assert (cfg.source, cfg.auth, cfg.port, cfg.interval_sec) == ("simulate", "none", 9000, 2.0)


def test_set_filter_and_capture_switch_are_acknowledged_to_everyone(client):
    with client.websocket_connect("/ws?token=good-token") as a, client.websocket_connect("/ws?token=good-token") as b:
        a.receive_json(); b.receive_json()
        a.send_text(json.dumps({"action": "set_filter", "src": "192.168.1.", "proto": "tcp"}))
        state = read_until(b, "capture_state")
        assert state["filter"] == {"src": "192.168.1.", "dst": "", "proto": "TCP"} and state["enabled"] is True
        a.send_text(json.dumps({"action": "set_capture", "enabled": False}))
        assert read_until(b, "capture_state")["enabled"] is False
        a.send_text(json.dumps({"action": "clear_filter"}))
        assert read_until(b, "capture_state")["filter"] == {"src": "", "dst": "", "proto": ""}


@pytest.mark.parametrize("bad", [
    {"action": "set_filter", "proto": "FTPX"},
    {"action": "set_filter", "src": "not an ip!"},
    {"action": "set_filter", "dst": "300.1.1.0/99"},
    {"action": "set_capture", "enabled": "yes"},
    {"action": "set_capture"},
])
def test_bad_filter_messages_get_an_error_and_the_server_keeps_working(client, bad):
    with client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text(json.dumps(bad))
        assert read_until(ws, "error")["type"] == "error"
        ws.send_text(json.dumps({"action": "ping"}))
        assert read_until(ws, "pong")["type"] == "pong"


def test_set_source_switches_for_every_client_and_reports_failures(monkeypatch):
    import main
    from capture.simulator import Simulator

    class FakeReal(Simulator):                 # behaves like the simulator, but calls itself scapy
        def __init__(self, on_packet):
            super().__init__(on_packet)
            self.name = "scapy"

    allow_real = {"ok": True}

    def factory_for(config):
        def factory(mode, on_packet, on_bytes):
            if mode == "simulate":
                return Simulator(on_packet)
            if not allow_real["ok"]:
                raise RuntimeError("Packet capture needs Npcap")
            return FakeReal(on_packet)
        return factory

    monkeypatch.setattr(main, "source_factory", factory_for)
    app = create_app(Config(source="simulate", interval_sec=0.5), FakeVerifier())
    with TestClient(app) as c:
        with c.websocket_connect("/ws?token=good-token") as a, \
                c.websocket_connect("/ws?token=good-token") as b:
            hello = a.receive_json()
            b.receive_json()
            assert hello["source"] == "simulate" and hello["can_switch_source"] is True
            a.send_text(json.dumps({"action": "set_source", "source": "real"}))
            for ws in (a, b):                  # both apps hear about the switch
                state = read_until(ws, "source")
                assert state["mode"] == "real" and state["source"] == "scapy" and state["error"] is None
            assert c.get("/health?token=good-token").json()["mode"] == "real"

            a.send_text(json.dumps({"action": "set_source", "source": "simulate"}))
            assert read_until(a, "source")["mode"] == "simulate"

            allow_real["ok"] = False           # real capture impossible: the old mode stays
            a.send_text(json.dumps({"action": "set_source", "source": "real"}))
            failed = read_until(a, "source")
            assert failed["mode"] == "simulate" and "Npcap" in failed["error"]

            a.send_text(json.dumps({"action": "set_source", "source": "nonsense"}))
            assert "real" in read_until(a, "error")["message"]
