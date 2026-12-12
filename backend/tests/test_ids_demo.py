"""simulate_attack: every kind makes a simulated alert in fake traffic, and is refused in real capture."""
import json
import time

import pytest
from fastapi.testclient import TestClient

from capture.simulator import ATTACK_KINDS, Simulator
from discovery import EndpointRegistry
from ids import IdsEngine
from snapshot import SnapshotBuilder
from test_api import read_until
from test_ids_engine import app_and_resets  # noqa: F401  (fixture: fake source that can switch to "real")

EXPECTED = {"portscan": "port_scan", "synflood": "syn_flood", "signature": "sql_injection",
            "arpspoof": "arp_spoof"}


def collect_alerts(ws, wanted_rule, seconds=6):
    """Read snapshots until an alert with this rule arrives (signatures come from a worker thread)."""
    found = []
    end = time.time() + seconds
    while time.time() < end:
        message = ws.receive_json()
        if message["type"] == "snapshot":
            found += message["ids"]["new_alerts"]
            if any(a["rule"] == wanted_rule for a in found):
                return found
    return found


@pytest.mark.parametrize("kind", ATTACK_KINDS)
def test_each_attack_makes_a_simulated_alert(app_and_resets, kind):
    app, _ = app_and_resets
    with TestClient(app) as client, client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text(json.dumps({"action": "simulate_attack", "kind": kind}))
        reply = read_until(ws, "attack_sent")
        assert reply["kind"] == kind and reply["packets"] > 0 and reply["simulated"] is True
        alerts = collect_alerts(ws, EXPECTED[kind])
        mine = [a for a in alerts if a["rule"] == EXPECTED[kind]]
        assert mine, [a["rule"] for a in alerts]
        assert all(a["simulated"] is True for a in alerts)
        if kind == "signature":
            deadline = time.time() + 5
            rules = set()
            while "eicar_test_file" not in rules and time.time() < deadline:
                rules = {a["rule"] for a in app.state.ids.all_alerts()}
                time.sleep(0.05)
            assert "eicar_test_file" in rules


def test_pressing_the_button_again_inside_the_cooldown_still_shows_an_alert(app_and_resets):
    app, _ = app_and_resets
    with TestClient(app) as client, client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        for _ in range(2):
            ws.send_text(json.dumps({"action": "simulate_attack", "kind": "portscan"}))
            read_until(ws, "attack_sent")
        time.sleep(0.2)
        scans = [a for a in app.state.ids.all_alerts() if a["rule"] == "port_scan"]
        assert len(scans) == 2 and scans[0]["dst"] != scans[1]["dst"]


def test_refused_in_real_capture_and_for_unknown_kinds(app_and_resets):
    app, _ = app_and_resets
    with TestClient(app) as client, client.websocket_connect("/ws?token=good-token") as ws:
        ws.receive_json()
        ws.send_text(json.dumps({"action": "simulate_attack", "kind": "nuke"}))
        assert "kind must be one of" in read_until(ws, "error")["message"]
        ws.send_text(json.dumps({"action": "set_source", "source": "real"}))
        assert read_until(ws, "source")["mode"] == "real"
        ws.send_text(json.dumps({"action": "simulate_attack", "kind": "portscan"}))
        error = read_until(ws, "error")
        assert "only in simulation mode" in error["message"]
        assert app.state.ids.all_alerts() == []


def test_attack_packets_carry_no_whole_eicar_in_this_file():
    events = Simulator(lambda e: None).attack_events("signature")
    assert len(events) == 2 and all(e.payload for e in events)
    # the fake HTTP answer holds the test file, joined from the hex parts at run time
    assert events[1].payload.endswith(b"H+H*")


def test_attacks_through_the_builder_without_a_server():
    ids = IdsEngine()
    builder = SnapshotBuilder(EndpointRegistry())
    builder.ids = ids
    for event in Simulator(lambda e: None).attack_events("synflood", 3):
        builder.add_packet(event)
    assert [a["rule"] for a in ids.all_alerts()] == ["syn_flood"]
    assert ids.all_alerts()[0]["dst"] == "192.168.1.50"          # round 3 picks the 4th fake device
