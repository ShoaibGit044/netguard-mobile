"""IDS layer 1: every header rule fires on a crafted attack and stays quiet on normal traffic."""
from capture.scapy_capture import arp_to_event
from capture.simulator import Simulator
from discovery import EndpointRegistry
from ids.rules_engine import RuleConfig, RulesEngine
from models import ArpEvent, PacketEvent
from snapshot import SnapshotBuilder

T0 = 1_000_000.0
ATTACKER = "192.168.1.66"
LAPTOP = "192.168.1.29"


def tcp(ts, src, dst, dport, flags="S", sport=40000):
    return PacketEvent(ts=ts, src=src, dst=dst, proto="TCP", length=60, sport=sport, dport=dport, flags=flags)


def icmp(ts, src, dst):
    return PacketEvent(ts=ts, src=src, dst=dst, proto="ICMP", length=98)


def rules_of(alerts):
    return [a["rule"] for a in alerts]


def feed(engine, events):
    alerts = []
    for ev in events:
        alerts += engine.observe(ev)
    return alerts


def test_port_scan_fires_once_with_cooldown():
    engine = RulesEngine()
    scan = [tcp(T0 + i * 0.1, ATTACKER, LAPTOP, 1 + i) for i in range(40)]
    alerts = feed(engine, scan)
    assert rules_of(alerts) == ["port_scan"]                    # once, not 21 times
    alert = alerts[0]
    assert alert["severity"] == "high" and alert["layer"] == "rules"
    assert alert["src"] == ATTACKER and alert["dst"] == LAPTOP and alert["dport"] is None
    # still inside the 60 s cooldown: quiet
    assert feed(engine, [tcp(T0 + 30 + i * 0.1, ATTACKER, LAPTOP, 100 + i) for i in range(30)]) == []
    # after the cooldown it may fire again
    again = feed(engine, [tcp(T0 + 70 + i * 0.1, ATTACKER, LAPTOP, 200 + i) for i in range(30)])
    assert rules_of(again) == ["port_scan"]


def test_port_scan_needs_the_ports_inside_the_window():
    engine = RulesEngine()
    slow = [tcp(T0 + i * 1.0, ATTACKER, LAPTOP, 1 + i) for i in range(40)]   # 1 port per second
    assert feed(engine, slow) == []


def test_server_answers_to_many_client_ports_are_not_a_scan():
    engine = RulesEngine()
    answers = [tcp(T0 + i * 0.05, "142.250.1.1", LAPTOP, 50000 + i, flags="SA", sport=443) for i in range(50)]
    answers += [PacketEvent(ts=T0 + i * 0.05, src="8.8.8.8", dst=LAPTOP, proto="DNS", length=90,
                            sport=53, dport=50000 + i) for i in range(50)]
    assert feed(engine, answers) == []


def test_host_sweep_with_syn_and_with_arp():
    engine = RulesEngine()
    sweep = [tcp(T0 + i * 0.2, ATTACKER, f"192.168.1.{100 + i}", 80) for i in range(20)]
    alerts = feed(engine, sweep)
    assert rules_of(alerts) == ["host_sweep"] and alerts[0]["severity"] == "medium"

    engine = RulesEngine()
    arp = [ArpEvent(ts=T0 + i * 0.1, op="request", sender_ip=ATTACKER, sender_mac="66:66:66:66:66:66",
                    target_ip=f"192.168.1.{100 + i}") for i in range(20)]
    alerts = feed(engine, arp)
    assert rules_of(alerts) == ["host_sweep"] and alerts[0]["proto"] == "ARP"


def test_syn_flood_counts_many_sources():
    engine = RulesEngine()
    flood = [tcp(T0 + i * 0.01, f"10.0.{i % 50}.{i % 200 + 1}", LAPTOP, 80, sport=1000 + i)
             for i in range(250)]
    alerts = [a for a in feed(engine, flood) if a["rule"] == "syn_flood"]
    assert len(alerts) == 1
    assert alerts[0]["dst"] == LAPTOP and alerts[0]["severity"] == "high"
    assert "sources" in alerts[0]["description"]


def test_icmp_flood():
    engine = RulesEngine()
    alerts = feed(engine, [icmp(T0 + i * 0.02, ATTACKER, LAPTOP) for i in range(150)])
    assert rules_of(alerts) == ["icmp_flood"] and alerts[0]["src"] == ATTACKER
    # a normal ping (1 per second) is fine
    engine = RulesEngine()
    assert feed(engine, [icmp(T0 + i, LAPTOP, "8.8.8.8") for i in range(100)]) == []


def test_arp_spoofing():
    engine = RulesEngine()
    honest = ArpEvent(ts=T0, op="reply", sender_ip="192.168.1.1", sender_mac="aa:aa:aa:aa:aa:01",
                      target_ip=LAPTOP)
    assert feed(engine, [honest, honest]) == []
    fake = ArpEvent(ts=T0 + 5, op="reply", sender_ip="192.168.1.1", sender_mac="66:66:66:66:66:66",
                    target_ip=LAPTOP)
    alerts = feed(engine, [fake])
    assert rules_of(alerts) == ["arp_spoof"] and alerts[0]["severity"] == "high"
    assert alerts[0]["src"] == "192.168.1.1" and "66:66:66:66:66:66" in alerts[0]["description"]
    # the real router answering again does not cause a second alert inside the cooldown
    assert feed(engine, [ArpEvent(ts=T0 + 6, op="reply", sender_ip="192.168.1.1",
                                  sender_mac="aa:aa:aa:aa:aa:01", target_ip=LAPTOP)]) == []


def test_new_device_only_after_the_first_minute():
    engine = RulesEngine()
    early = [tcp(T0 + i, f"192.168.1.{10 + i}", "8.8.8.8", 443, flags="PA") for i in range(5)]
    assert feed(engine, early) == []                            # learning who is already there
    alerts = feed(engine, [tcp(T0 + 61, "192.168.1.77", "8.8.8.8", 443, flags="PA")])
    assert rules_of(alerts) == ["new_device"] and alerts[0]["severity"] == "info"
    assert feed(engine, [tcp(T0 + 62, "192.168.1.77", "8.8.8.8", 443, flags="PA")]) == []
    # remote addresses and IPv6 addresses never count as new devices
    assert feed(engine, [tcp(T0 + 63, "151.101.1.69", LAPTOP, 5000, flags="PA"),
                         tcp(T0 + 64, "fe80::1234", "fe80::1", 443, flags="PA")]) == []


def test_normal_simulated_traffic_is_quiet():
    engine = RulesEngine()
    sim = Simulator(lambda e: None)
    sim.random.seed(7)
    alerts = []
    for i in range(3000):                                      # ~50 s of fake traffic at 60 packets/s
        ev = sim.make_event()
        ev.ts = T0 + i / 60
        alerts += engine.observe(ev)
    assert alerts == []


def test_memory_is_bounded():
    engine = RulesEngine(RuleConfig(max_tracked=100))
    for i in range(1000):
        engine.observe(tcp(T0 + i * 0.001, f"10.1.{i // 250}.{i % 250}", LAPTOP, 443))
    assert engine.tracked_count() <= 300                       # three small tables, each capped
    # sources quiet for 2 minutes are forgotten
    engine.observe(tcp(T0 + 500, ATTACKER, LAPTOP, 443))
    assert engine.tracked_count() <= 3


def test_scapy_arp_conversion():
    from scapy.all import ARP, Ether
    ev = arp_to_event(Ether() / ARP(op=2, psrc="192.168.1.1", hwsrc="AA:AA:AA:AA:AA:01", pdst=LAPTOP))
    assert (ev.op, ev.sender_ip, ev.sender_mac, ev.target_ip) == ("reply", "192.168.1.1",
                                                                   "aa:aa:aa:aa:aa:01", LAPTOP)
    from scapy.all import IP, TCP
    assert arp_to_event(Ether() / IP() / TCP()) is None


def test_arp_events_never_reach_the_snapshot():
    builder = SnapshotBuilder(EndpointRegistry())
    seen = []

    class Ids:
        def observe(self, ev):
            seen.append(ev)

    builder.ids = Ids()
    builder.add_packet(ArpEvent(ts=T0, op="request", sender_ip=LAPTOP, sender_mac="aa:bb:cc:dd:ee:ff",
                                target_ip="192.168.1.1"))
    snap = builder.build(1.0, 1.0)
    assert len(seen) == 1 and snap["packets"] == [] and snap["endpoints"] == []
