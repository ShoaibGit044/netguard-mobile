import time
from capture.proc_net_capture import (ProcNetCapture, hex_to_ipv4, hex_to_ipv6,
                                      parse_proc_net_connections, parse_proc_net_dev)
from capture.scapy_capture import packet_to_event
from capture.simulator import Simulator
from discovery import EndpointRegistry
from snapshot import SnapshotBuilder

DEV = """Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo:  999999    100    0    0    0     0          0         0   999999    100    0    0    0     0       0          0
 wlan0: 1000000   2000    0    0    0     0          0         0   500000   1500    0    0    0     0       0          0
"""
TCP = """  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
   0: 0100007F:1F90 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000        0 1 1 0
   1: 1701A8C0:A2F4 4EB9D95D:01BB 01 00000000:00000000 00:00000000 00000000  1000        0 2 1 0
   2: 1701A8C0:A2F5 4EB9D95D:01BB 06 00000000:00000000 00:00000000 00000000  1000        0 3 1 0
"""


def test_ipv4_hex():
    assert hex_to_ipv4("0100007F") == "127.0.0.1"
    assert hex_to_ipv4("1701A8C0") == "192.168.1.23"


def test_ipv6_hex():
    # ::1 as written in /proc/net/tcp6
    assert hex_to_ipv6("00000000000000000000000001000000") == "::1"


def test_parse_dev_skips_loopback():
    assert parse_proc_net_dev(DEV) == (1000000, 500000)


def test_parse_connections_keeps_only_established():
    conns = parse_proc_net_connections(TCP, "tcp", ipv6=False)
    assert conns == [("192.168.1.23", 0xA2F4, "93.217.185.78", 443)]   # listening and TIME_WAIT skipped


def test_procnet_poll_emits_bytes_and_new_connections(tmp_path, monkeypatch):
    files = {"/proc/net/dev": DEV, "/proc/net/tcp": TCP}
    monkeypatch.setattr("capture.proc_net_capture.read_file", lambda p: files.get(p))
    events, counted = [], []
    cap = ProcNetCapture(events.append, counted.append)
    cap.poll_once()
    assert counted == [] and len(events) == 1                  # first poll: no delta yet, 1 new connection
    assert events[0].proto == "HTTPS" and events[0].dst == "93.217.185.78" and events[0].length == 0
    files["/proc/net/dev"] = DEV.replace("1000000", "1002000").replace(" 500000", " 501000")
    cap.poll_once()
    assert counted == [3000] and len(events) == 1              # +2000 rx +1000 tx; connection not new again


def test_scapy_packet_conversion():
    from scapy.all import DNS, DNSQR, ICMP, IP, TCP as T, UDP, Ether
    e = packet_to_event(Ether(src="aa:aa:aa:aa:aa:01", dst="bb:bb:bb:bb:bb:02") / IP(src="192.168.1.5", dst="8.8.8.8") / UDP(sport=5000, dport=53) / DNS(qd=DNSQR(qname="a.com")))
    assert (e.proto, e.src, e.dst, e.dport) == ("DNS", "192.168.1.5", "8.8.8.8", 53) and e.length > 40
    assert e.src_mac == "aa:aa:aa:aa:aa:01" and e.dst_mac == "bb:bb:bb:bb:bb:02"
    assert packet_to_event(Ether() / IP() / T(dport=443)).proto == "HTTPS"
    assert packet_to_event(Ether() / IP() / ICMP()).proto == "ICMP"
    from scapy.all import ARP
    assert packet_to_event(Ether() / ARP()) is None             # not IP


def test_simulator_gives_gateway_and_all_roles():
    reg = EndpointRegistry()
    b = SnapshotBuilder(reg)
    sim = Simulator(b.add_packet)
    for _ in range(300):
        b.add_packet(sim.make_event())
    from capture.simulator import GATEWAY
    b.add_packet(__import__("models").PacketEvent(ts=time.time(), src=GATEWAY[0], dst="192.168.1.10", proto="UDP",
                                                   length=342, src_mac=GATEWAY[1], dst_mac="ff:ff:ff:ff:ff:ff"))
    s = b.build(1.0, 1.0)
    assert s["gateway"] == "192.168.1.1"
    roles = {e["role"] for e in s["endpoints"]}
    assert {"gateway", "local", "remote"} <= roles or {"local", "remote"} <= roles


def test_simulator_events_have_details_for_the_packet_screen():
    sim = Simulator(lambda e: None)
    for _ in range(50):
        e = sim.make_event()
        assert e.ttl and e.info and e.ip_version == 4 and e.raw_hex
        frame = bytes.fromhex(e.raw_hex)
        assert len(frame) == 96 and frame[12:14] == b"\x08\x00"          # Ethernet type = IPv4
        assert ".".join(str(x) for x in frame[26:30]) == e.src            # IPv4 source in the header
        assert ".".join(str(x) for x in frame[30:34]) == e.dst
