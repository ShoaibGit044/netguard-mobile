"""IdsEngine: alerts, the snapshot's ids object, capabilities, resets and the new WebSocket actions."""
import json
import sys
import time

import pytest
from fastapi.testclient import TestClient

import main
from config import Config
from discovery import EndpointRegistry
from ids import ALERT_FIELDS, MAX_ALERTS, IdsEngine
from main import create_app, parse_args
from models import PacketEvent
from snapshot import SnapshotBuilder
from test_api import FakeVerifier, read_until

SQLI = b"GET /?id=1%27%20OR%201=1-- HTTP/1.1\r\n\r\n"


def syn(ts, port, src="192.168.1.66", dst="192.168.1.29", payload=None):
    return PacketEvent(ts=ts, src=src, dst=dst, proto="TCP", length=60, sport=40000, dport=port,
                       flags="S" if payload is None else "PA", payload=payload)


def wired(source="simulate", **kwargs):
    ids = IdsEngine(**kwargs)
    ids.source_name = lambda: source
    builder = SnapshotBuilder(EndpointRegistry())
    builder.ids = ids
    ids.tag_packet = builder.tag_packet
    return ids, builder


def test_alert_has_every_field_and_says_if_it_is_simulated():
    for source, simulated in (("simulate", True), ("scapy", False)):
        ids, builder = wired(source)
        for i in range(25):
            builder.add_packet(syn(1000 + i * 0.1, 1 + i))
        alerts = ids.all_alerts()
        assert len(alerts) == 1 and tuple(alerts[0]) == ALERT_FIELDS
        assert alerts[0]["rule"] == "port_scan" and alerts[0]["simulated"] is simulated
        assert isinstance(alerts[0]["id"], int) and alerts[0]["ts"] == pytest.approx(1001.9)   # the 20th port (i = 19)


def test_packet_list_links_alerts_and_the_ids_object_counts_them():
    ids, builder = wired()
    for i in range(25):
        builder.add_packet(syn(1000 + i * 0.1, 1 + i))
    snapshot = builder.build(1.0, 1.0)
    linked = [p for p in snapshot["packets"] if p["alert_ids"]]
    assert len(linked) == 1 and linked[0]["dport"] == 20                  # the 20th port caused it
    assert all(p["alert_ids"] == [] for p in snapshot["packets"] if p is not linked[0])
    part = ids.interval(builder.last_window_stats, time.time())
    assert part["alert_count"] == 1 and part["high_alert_count"] == 1
    assert [a["rule"] for a in part["new_alerts"]] == ["port_scan"]
    assert part["status"] == "warming_up" and part["warmup_progress"] == 1
    assert part["layers"] == {"rules": "active", "signature": "active", "anomaly": "active"}
    assert ids.interval({}, time.time())["new_alerts"] == []               # only new ones each time


def test_signature_alert_is_tagged_on_its_packet_and_payload_never_leaves(tmp_path):
    ids, builder = wired(rules_dir=str(tmp_path))
    ids.start()
    try:
        builder.add_packet(syn(1000, 8000, payload=SQLI))
        deadline = time.time() + 5
        while not ids.all_alerts() and time.time() < deadline:
            time.sleep(0.02)
    finally:
        ids.stop()
    snapshot = builder.build(1.0, 1.0)
    snapshot["ids"] = ids.interval(builder.last_window_stats, time.time())
    alert = snapshot["ids"]["new_alerts"][0]
    assert alert["rule"] == "sql_injection" and alert["layer"] == "signature"
    assert snapshot["packets"][0]["alert_ids"] == [alert["id"]]
    text = json.dumps(snapshot)
    assert "OR%201=1" not in text and "payload" not in text


def test_filter_does_not_hide_an_attack():
    ids, builder = wired()
    from capture_filter import CaptureFilter
    builder.set_filter(CaptureFilter.from_message({"proto": "DNS"}))
    for i in range(25):
        builder.add_packet(syn(1000 + i * 0.1, 1 + i))
    assert builder.build(1.0, 1.0)["packets"] == [] and len(ids.all_alerts()) == 1


def test_capture_off_pauses_the_ids():
    ids, builder = wired()
    builder.set_enabled(False)
    for i in range(25):
        builder.add_packet(syn(1000 + i * 0.1, 1 + i))
    assert ids.all_alerts() == []


def test_ring_buffer_keeps_the_last_100():
    ids, _ = wired()
    for i in range(130):
        ids.add_external({"ts": i, "layer": "rules", "severity": "low", "rule": "x"}, simulated=True)
    alerts = ids.all_alerts()
    assert len(alerts) == MAX_ALERTS and alerts[0]["id"] == 31 and alerts[-1]["id"] == 130
    assert ids.alert_count == 130


def test_procnet_makes_layers_one_and_two_limited():
    ids, _ = wired("procnet")
    caps = ids.capabilities()
    assert caps["rules"]["status"] == "limited" and "procnet" in caps["rules"]["reason"]
    assert caps["signature"]["status"] == "limited" and caps["anomaly"]["status"] == "active"


def test_ids_off():
    ids, builder = wired(enabled=False)
    for i in range(25):
        builder.add_packet(syn(1000 + i * 0.1, 1 + i))
    part = ids.interval({}, 0)
    assert part["enabled"] is False and part["status"] == "off" and part["alert_count"] == 0
    assert ids.capabilities()["signature"]["status"] == "off" and "off" in ids.summary()


def test_cli_flags():
    config = parse_args(["--ids", "off", "--ids-model", "zscore", "--rules-dir", "x", "--ids-warmup", "30"])
    assert (config.ids, config.ids_model, config.rules_dir, config.ids_warmup) == (False, "zscore", "x", 30)
    config = parse_args([])
    assert (config.ids, config.ids_model, config.rules_dir, config.ids_warmup) == (True, "auto", None, 60)


def test_starts_and_streams_with_no_optional_library(monkeypatch):
    for name in ("yara_x", "yara", "pyod", "numba", "sklearn"):
        monkeypatch.setitem(sys.modules, name, None)                    # "import yara_x" now fails
    app = create_app(Config(source="simulate", interval_sec=0.5), FakeVerifier())
    with TestClient(app) as client:
        health = client.get("/health?token=good-token").json()
        caps = health["ids_capabilities"]
        assert caps["signature"]["engine"] == "builtin" and caps["anomaly"]["engine"] == "zscore"
        assert "yara-x not installed" in caps["signature"]["reason"]
        assert "signature_stats" in caps
        with client.websocket_connect("/ws?token=good-token") as ws:
            hello = ws.receive_json()
            assert hello["ids_capabilities"]["rules"]["status"] == "active"
            snap = read_until(ws, "snapshot")
            assert snap["ids"]["enabled"] is True and snap["total_kbps"] > 0
            assert "IDS: rules=builtin  signatures=builtin  anomaly=zscore" in app.state.ids.summary()


@pytest.fixture
def app_and_resets(monkeypatch):
    from capture.simulator import Simulator

    class RealLooking(Simulator):
        def __init__(self, on_event):
            super().__init__(on_event)
            self.name = "scapy"

    def factory_for(config):
        def factory(mode, on_packet, on_bytes):
            return Simulator(on_packet) if mode == "simulate" else RealLooking(on_packet)
        return factory

    monkeypatch.setattr(main, "source_factory", factory_for)
    app = create_app(Config(source="simulate", interval_sec=0.5), FakeVerifier())
    resets = []
    original = app.state.ids.anomaly.reset
    monkeypatch.setattr(app.state.ids.anomaly, "reset", lambda: (resets.append(1), original()))
    return app, resets


def test_every_trigger_resets_the_baseline(app_and_resets):
    app, resets = app_and_resets
    with TestClient(app) as client, client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()

        def send(message, reply):
            ws.send_text(json.dumps(message))
            return read_until(ws, reply)

        send({"action": "set_interval", "interval_sec": 0.5}, "interval")
        assert len(resets) == 0                         # same value (sent on every connect): no reset
        send({"action": "set_interval", "interval_sec": 1}, "interval")
        assert len(resets) == 1
        send({"action": "set_filter", "proto": "TCP"}, "capture_state")
        assert len(resets) == 2
        send({"action": "clear_filter"}, "capture_state")
        assert len(resets) == 3
        send({"action": "set_capture", "enabled": False}, "capture_state")
        send({"action": "set_capture", "enabled": True}, "capture_state")
        assert len(resets) == 5
        send({"action": "reset_ids_baseline"}, "ids_baseline_reset")
        assert len(resets) == 6
        source = send({"action": "set_source", "source": "real"}, "source")
        assert source["mode"] == "real" and len(resets) == 7
        assert source["ids_capabilities"]["enabled"] is True
        snap = read_until(ws, "snapshot")
        assert snap["ids"]["status"] == "warming_up"


def test_get_alerts_returns_the_ring_buffer(app_and_resets):
    app, _ = app_and_resets
    app.state.ids.add_external({"ts": 5, "layer": "rules", "severity": "high", "rule": "port_scan",
                                "description": "test"}, simulated=True)
    with TestClient(app) as client, client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text(json.dumps({"action": "get_alerts"}))
        reply = read_until(ws, "alerts")
        assert [a["rule"] for a in reply["alerts"]] == ["port_scan"] and reply["alerts"][0]["simulated"]
