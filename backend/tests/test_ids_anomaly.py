"""IDS layer 3: warm-up, 0..1 score, alarm after 3 unusual intervals, reset, relearn, fallbacks."""
import random
import sys
import time

import pytest

from discovery import EndpointRegistry
from ids.anomaly import AnomalyDetector, available_models, features_from_stats, pick_model
from models import PacketEvent
from snapshot import SnapshotBuilder

ENGINES = available_models()          # always has "zscore"; "pyod" / "sklearn" when installed


def normal_stats(rng, seconds=1.0):
    packets = int(rng.gauss(60, 6) * seconds)
    https, dns = int(packets * rng.uniform(0.55, 0.65)), int(packets * rng.uniform(0.1, 0.15))
    return {"elapsed_sec": seconds, "packets": packets, "bytes": packets * int(rng.gauss(700, 50)),
            "by_protocol": {"HTTPS": https, "DNS": dns, "TCP": packets - https - dns},
            "endpoints": int(rng.gauss(8, 1) * seconds), "links": int(rng.gauss(10, 1) * seconds),
            "dst_ports": int(rng.gauss(12, 2) * seconds)}


def flood_stats(seconds=1.0):
    packets = int(3000 * seconds)
    return {"elapsed_sec": seconds, "packets": packets, "bytes": packets * 98,
            "by_protocol": {"ICMP": packets - 20, "HTTPS": 20},
            "endpoints": int(3 * seconds), "links": int(3 * seconds), "dst_ports": int(2 * seconds)}


def learned(engine, rng, warmup=60, **kwargs):
    alarms = []
    det = AnomalyDetector(model=engine, warmup=warmup, on_alarm=alarms.append, **kwargs)
    for i in range(warmup):
        det.update(normal_stats(rng), ts=1000 + i)
    det.wait_for_fit()
    return det, alarms


def test_features_do_not_depend_on_the_interval_length():
    rng = random.Random(1)
    one = features_from_stats({**normal_stats(rng), "packets": 60, "bytes": 42000})
    two = features_from_stats({"elapsed_sec": 2.0, "packets": 120, "bytes": 84000,
                               "by_protocol": {}, "endpoints": 0, "links": 0, "dst_ports": 0})
    assert one[1] == two[1] == 60 and one[0] == two[0] and one[-1] == two[-1] == 700
    assert features_from_stats({"elapsed_sec": 1.0, "packets": 0}) is None


@pytest.mark.parametrize("engine", ENGINES)
def test_warm_up_progress_then_active(engine):
    rng = random.Random(2)
    det = AnomalyDetector(model=engine, warmup=60)
    state = det.update(normal_stats(rng), ts=1)
    assert (state["status"], state["warmup_progress"], state["warmup_target"]) == ("warming_up", 1, 60)
    det.update({"elapsed_sec": 1, "packets": 0}, ts=2)              # empty interval: not counted
    assert det.state()["warmup_progress"] == 1
    for i in range(59):
        state = det.update(normal_stats(rng), ts=3 + i)
    assert state["warmup_progress"] == 60
    det.wait_for_fit()
    assert det.state()["status"] == "active" and det.state()["model"] == engine


@pytest.mark.parametrize("engine", ENGINES)
def test_normal_traffic_scores_low_and_a_flood_alarms_after_three_intervals(engine):
    rng = random.Random(3)
    det, alarms = learned(engine, rng)
    scores = [det.update(normal_stats(rng), ts=2000 + i)["anomaly_score"] for i in range(40)]
    assert all(0.0 <= s <= 1.0 for s in scores)
    assert sum(s >= 0.99 for s in scores) <= 4 and alarms == []      # quiet on normal traffic

    first = det.update(flood_stats(), ts=3000)
    second = det.update(flood_stats(), ts=3001)
    assert first["anomaly_score"] >= 0.99 and not first["is_anomaly"] and not second["is_anomaly"]
    assert alarms == []                                              # two bad intervals are not enough
    third = det.update(flood_stats(), ts=3002)
    assert third["is_anomaly"] and len(alarms) == 1
    alert = alarms[0]
    assert alert["layer"] == "anomaly" and alert["severity"] == "medium"
    assert third["top_reason"] and ("packets/s" in third["top_reason"] or "ICMP" in third["top_reason"])
    det.update(flood_stats(), ts=3003)
    assert len(alarms) == 1                                          # one alert per unusual period
    assert det.update(normal_stats(rng), ts=3004)["is_anomaly"] is False


def test_top_reason_in_words():
    rng = random.Random(4)
    det, _ = learned("zscore", rng)
    stats = normal_stats(rng)
    stats["packets"] *= 8
    stats["bytes"] *= 8
    stats["by_protocol"] = {k: v * 8 for k, v in stats["by_protocol"].items()}
    reason = det.update(stats, ts=5000)["top_reason"]
    assert reason is not None and "normal" in reason and "x" in reason


def test_reset_goes_back_to_warming_up_and_drops_a_running_fit():
    rng = random.Random(5)
    det, _ = learned("zscore", rng, warmup=20)
    assert det.state()["status"] == "active"
    det.reset()
    state = det.state()
    assert (state["status"], state["warmup_progress"], state["anomaly_score"]) == ("warming_up", 0, None)
    # a fit that finishes after a reset is thrown away
    for i in range(20):
        det.update(normal_stats(rng), ts=i)
    det.reset()
    det.wait_for_fit()
    assert det.state()["status"] == "warming_up"


def test_the_event_loop_never_waits_for_the_fit():
    rng = random.Random(6)
    det = AnomalyDetector(model=ENGINES[0], warmup=60)
    for i in range(59):
        det.update(normal_stats(rng), ts=i)
    start = time.perf_counter()
    state = det.update(normal_stats(rng), ts=60)                    # this one starts the fit
    assert time.perf_counter() - start < 0.5
    assert state["status"] == "warming_up"
    det.wait_for_fit()


def test_relearn_every_ten_minutes_without_unusual_intervals():
    rng = random.Random(7)
    det, _ = learned("zscore", rng, warmup=20, relearn_sec=600)
    first_model = det.model
    for i in range(5):
        det.update(flood_stats(), ts=1100 + i)                      # unusual: not kept for learning
    assert len(det.normal_rows) == 20
    det.update(normal_stats(rng), ts=1100 + 600 + 20)               # 10 minutes after the first fit
    det.wait_for_fit()
    assert det.model is not first_model and len(det.normal_rows) == 21


def test_zscore_works_alone(monkeypatch):
    for name in ("pyod", "numba", "sklearn"):
        monkeypatch.setitem(sys.modules, name, None)
    assert available_models() == ["zscore"]
    engine, reason = pick_model("auto")
    assert engine == "zscore" and reason == "pyod not installed, sklearn not installed"
    with pytest.raises(RuntimeError):
        pick_model("sklearn")
    rng = random.Random(8)
    det, alarms = learned("auto", rng)
    for i in range(3):
        det.update(flood_stats(), ts=4000 + i)
    assert det.state()["model"] == "zscore" and len(alarms) == 1


def test_builder_counts_every_endpoint_and_port_for_the_features():
    builder = SnapshotBuilder(EndpointRegistry(), max_packets=5)
    for i in range(40):
        builder.add_packet(PacketEvent(ts=1.0, src="192.168.1.29", dst=f"10.0.0.{i}", proto="TCP",
                                       length=100, sport=40000, dport=1000 + i, flags="S"))
    snapshot = builder.build(2.0, 2.0)
    stats = builder.last_window_stats
    assert len(snapshot["endpoints"]) == 20                         # the app still gets the top 20
    assert (stats["endpoints"], stats["links"], stats["dst_ports"], stats["packets"]) == (41, 40, 40, 40)
    assert "last_window_stats" not in snapshot and "dst_ports" not in snapshot
