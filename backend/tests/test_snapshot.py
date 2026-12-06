import time
from discovery import EndpointRegistry
from models import PacketEvent
from snapshot import SnapshotBuilder
from protocols import classify


def ev(src, dst, proto="TCP", length=100, **kw):
    return PacketEvent(ts=time.time(), src=src, dst=dst, proto=proto, length=length, **kw)


def test_classify_rules():
    assert classify("tcp", 51000, 443) == "HTTPS"
    assert classify("udp", 51000, 443) == "HTTPS"
    assert classify("udp", 51000, 53) == "DNS"
    assert classify("tcp", 51000, 80) == "HTTP"
    assert classify("tcp", 51000, 22) == "TCP"
    assert classify("udp", 51000, 5000) == "UDP"
    assert classify("icmp", None, None) == "ICMP"
    assert classify("gre", None, None) == "OTHER"


def test_snapshot_numbers():
    b = SnapshotBuilder(EndpointRegistry())
    b.add_packet(ev("192.168.1.5", "8.8.8.8", "DNS", 100))
    b.add_packet(ev("192.168.1.5", "1.1.1.1", "HTTPS", 900))
    b.add_packet(ev("1.1.1.1", "192.168.1.5", "HTTPS", 1000))
    s = b.build(elapsed_sec=2.0, interval_sec=2.0)
    assert s["type"] == "snapshot" and s["version"] == 1
    assert s["packets_per_sec"] == 1.5                    # 3 packets / 2 s
    assert s["total_kbps"] == 8.0                         # 2000 bytes * 8 / 1000 / 2
    assert s["by_protocol"]["HTTPS"] == {"packets": 2, "bytes": 1900}
    assert s["by_protocol"]["DNS"]["packets"] == 1
    assert "TCP" not in s["by_protocol"]                  # empty protocols are left out
    top = s["endpoints"][0]
    assert top["ip"] == "192.168.1.5" and top["bytes"] == 2000 and top["role"] == "local"
    assert {e["ip"]: e["role"] for e in s["endpoints"]}["1.1.1.1"] == "remote"
    assert len(s["packets"]) == 3 and s["packets"][0]["src"] == "192.168.1.5"
    assert {"src": "192.168.1.5", "dst": "1.1.1.1", "bytes": 900} in s["links"]


def test_window_resets_but_totals_grow():
    reg = EndpointRegistry()
    b = SnapshotBuilder(reg)
    b.add_packet(ev("192.168.1.5", "8.8.8.8", length=500))
    first = b.build(1.0, 1.0)
    second = b.build(1.0, 1.0)
    assert first["total_kbps"] > 0
    assert second["total_kbps"] == 0 and second["packets"] == [] and second["endpoints"] == []
    b.add_packet(ev("192.168.1.5", "8.8.8.8", length=500))
    third = b.build(1.0, 1.0)
    e = [x for x in third["endpoints"] if x["ip"] == "192.168.1.5"][0]
    assert e["bytes"] == 500 and e["total_bytes"] == 1000     # window vs running total


def test_bytes_only_counts_for_throughput():
    b = SnapshotBuilder(EndpointRegistry())
    b.add_bytes_only(12500)
    s = b.build(1.0, 1.0)
    assert s["total_kbps"] == 100.0 and s["packets_per_sec"] == 0


def test_recent_packets_are_capped():
    b = SnapshotBuilder(EndpointRegistry(), max_packets=5)
    for i in range(20):
        b.add_packet(ev("192.168.1.5", "8.8.8.8", length=i))
    s = b.build(1.0, 1.0)
    assert len(s["packets"]) == 5 and s["packets"][-1]["length"] == 19


def test_broadcast_and_multicast_not_endpoints():
    b = SnapshotBuilder(EndpointRegistry())
    b.add_packet(ev("192.168.1.5", "255.255.255.255"))
    b.add_packet(ev("192.168.1.5", "224.0.0.251"))
    s = b.build(1.0, 1.0)
    assert [e["ip"] for e in s["endpoints"]] == ["192.168.1.5"]
    assert s["packets_per_sec"] == 2.0                    # still counted as traffic


def test_in_out_totals_per_endpoint():
    b = SnapshotBuilder(EndpointRegistry())
    b.add_packet(ev("192.168.1.5", "1.1.1.1", "HTTPS", 300))     # 192.168.1.5 sends 300
    b.add_packet(ev("1.1.1.1", "192.168.1.5", "HTTPS", 900))     # 192.168.1.5 receives 900
    b.add_packet(ev("1.1.1.1", "192.168.1.5", "HTTPS", 100))
    s = b.build(1.0, 1.0)
    e = {x["ip"]: x for x in s["endpoints"]}["192.168.1.5"]
    assert (e["bytes_out"], e["bytes_in"], e["packets_out"], e["packets_in"]) == (300, 1000, 1, 2)
    assert e["bytes"] == e["bytes_in"] + e["bytes_out"] == 1300
    assert (e["total_bytes_out"], e["total_bytes_in"], e["total_packets_in"]) == (300, 1000, 2)
    assert e["device_type"] == "device" and e["mac"] is None
    assert {x["ip"]: x for x in s["endpoints"]}["1.1.1.1"]["device_type"] == "dns"


def test_packet_rows_carry_details_and_running_numbers():
    b = SnapshotBuilder(EndpointRegistry())
    b.add_packet(ev("192.168.1.5", "1.1.1.1", "HTTPS", 120, sport=50000, dport=443, ttl=64,
                    flags="PA", info="x", raw_hex="aabb"))
    b.add_packet(ev("1.1.1.1", "192.168.1.5"))
    first = b.build(1.0, 1.0)["packets"]
    second_batch = b.build(1.0, 1.0)
    assert [p["no"] for p in first] == [1, 2]
    p = first[0]
    assert (p["sport"], p["dport"], p["ttl"], p["flags"], p["hex"]) == (50000, 443, 64, "PA", "aabb")
    assert p["ts"] > 0 and second_batch["packets"] == []
    b.add_packet(ev("1.1.1.1", "192.168.1.5"))
    assert b.build(1.0, 1.0)["packets"][0]["no"] == 3             # numbering continues


def test_filter_keeps_only_matching_traffic_in_every_number():
    from capture_filter import CaptureFilter
    b = SnapshotBuilder(EndpointRegistry())
    b.set_filter(CaptureFilter.from_message({"src": "192.168.1.5", "proto": "https"}))
    b.add_packet(ev("192.168.1.5", "1.1.1.1", "HTTPS", 500))
    b.add_packet(ev("192.168.1.5", "8.8.8.8", "DNS", 100))        # wrong protocol
    b.add_packet(ev("192.168.1.9", "1.1.1.1", "HTTPS", 700))      # wrong source
    s = b.build(1.0, 1.0)
    assert s["packets_per_sec"] == 1 and s["by_protocol"] == {"HTTPS": {"packets": 1, "bytes": 500}}
    assert [e["ip"] for e in s["endpoints"]] == ["192.168.1.5", "1.1.1.1"] and len(s["packets"]) == 1
    assert s["capture"]["filter"]["src"] == "192.168.1.5"


def test_filter_forms_prefix_cidr_and_destination():
    from capture_filter import CaptureFilter
    f = lambda **kw: CaptureFilter.from_message(kw)
    e = ev("192.168.1.5", "8.8.8.8", "DNS")
    assert f(src="192.168.1.").matches(e) and f(src="192.168.*").matches(e)
    assert f(src="192.168.1.0/24").matches(e) and not f(src="10.0.0.0/8").matches(e)
    assert f(dst="8.8.8.8", proto="dns").matches(e) and not f(dst="8.8.4.4").matches(e)
    assert not f().active and f(proto="TCP").active


def test_capture_off_counts_nothing_but_snapshots_keep_coming():
    b = SnapshotBuilder(EndpointRegistry())
    b.set_enabled(False)
    b.add_packet(ev("192.168.1.5", "1.1.1.1", "HTTPS", 500))
    b.add_bytes_only(9999)
    s = b.build(1.0, 1.0)
    assert s["total_kbps"] == 0 and s["packets"] == [] and s["capture"]["enabled"] is False
    b.set_enabled(True)
    b.add_packet(ev("192.168.1.5", "1.1.1.1", "HTTPS", 500))
    assert b.build(1.0, 1.0)["packets_per_sec"] == 1


def test_bytes_only_total_is_ignored_while_a_filter_is_active():
    from capture_filter import CaptureFilter
    b = SnapshotBuilder(EndpointRegistry())
    b.set_filter(CaptureFilter.from_message({"proto": "TCP"}))
    b.add_bytes_only(5000)                                        # cannot be filtered, so it is dropped
    assert b.build(1.0, 1.0)["total_kbps"] == 0


def test_device_type_guesses():
    from devices import guess_device, is_private_mac
    assert guess_device("192.168.1.1", "gateway", None)[0] == "router"
    assert guess_device("8.8.8.8", "remote", None) == ("dns", "Google DNS")
    assert guess_device("93.184.216.34", "remote", None)[0] == "server"
    assert guess_device("192.168.1.9", "local", "b8:27:eb:01:02:03")[0] == "raspberry-pi"
    assert guess_device("192.168.1.9", "local", "de:ad:be:ef:00:01")[0] == "phone"   # private MAC
    assert guess_device("192.168.1.9", "local", "00:11:22:33:44:55")[0] == "device"
    assert is_private_mac("da:a1:19:00:00:00") and not is_private_mac("00:11:22:33:44:55")
