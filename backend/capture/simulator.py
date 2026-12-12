"""Fake traffic for testing the app without capturing anything (--source simulate)."""
import random
import socket
import struct
import threading
import time
from typing import Callable, Optional

from models import ArpEvent, PacketEvent
from protocols import classify, describe

GATEWAY = ("192.168.1.1", "aa:aa:aa:aa:aa:01")
DEVICES = [("192.168.1.10", "bb:bb:bb:bb:bb:10"), ("192.168.1.23", "bb:bb:bb:bb:bb:23"),
           ("192.168.1.37", "bb:bb:bb:bb:bb:37"), ("192.168.1.50", "bb:bb:bb:bb:bb:50")]
SERVERS = ["142.250.185.78", "151.101.1.69", "104.16.132.229", "31.13.65.36", "8.8.8.8"]
# (transport, destination port, weight)
ATTACK_KINDS = ("portscan", "synflood", "signature", "arpspoof")
ATTACKER = ("192.168.1.66", "66:66:66:66:66:66")   # a made-up device on the fake network
TRAFFIC_MIX = [("tcp", 443, 40), ("udp", 443, 10), ("udp", 53, 15), ("tcp", 80, 8),
               ("tcp", 22, 3), ("icmp", None, 4), ("udp", 5000, 6), ("tcp", 8000, 4)]


def fake_frame(src_mac, dst_mac, src, dst, transport, sport, dport, ttl, flags, length) -> bytes:
    """Builds believable Ethernet + IPv4 + TCP/UDP/ICMP header bytes for the hex view."""
    mac = lambda text: bytes(int(part, 16) for part in text.split(":"))
    ethernet = mac(dst_mac) + mac(src_mac) + b"\x08\x00"
    number = {"tcp": 6, "udp": 17, "icmp": 1}.get(transport, 0)
    ip_header = struct.pack("!BBHHHBBH4s4s", 0x45, 0, max(20, length - 14), random.randint(0, 65535),
                            0x4000, ttl, number, 0, socket.inet_aton(src), socket.inet_aton(dst))
    if transport == "tcp":
        bits = {"F": 1, "S": 2, "R": 4, "P": 8, "A": 16, "U": 32}
        flag_byte = sum(bits[c] for c in (flags or "") if c in bits)
        body = struct.pack("!HHIIBBHHH", sport or 0, dport or 0, random.getrandbits(32),
                           random.getrandbits(32), 0x50, flag_byte, 65535, 0, 0)
    elif transport == "udp":
        body = struct.pack("!HHHH", sport or 0, dport or 0, max(8, length - 34), 0)
    else:
        body = struct.pack("!BBHHH", 8, 0, 0, 1, random.randint(1, 9))
    payload = bytes(random.getrandbits(8) for _ in range(60))
    return (ethernet + ip_header + body + payload)[:96]


class Simulator:
    def __init__(self, on_event: Callable[[PacketEvent], None], packets_per_sec: int = 60):
        self.on_event = on_event
        self.packets_per_sec = packets_per_sec
        self.stop_flag = threading.Event()
        self.thread: Optional[threading.Thread] = None
        self.error: Optional[str] = None
        self.name = "simulate"
        self.random = random.Random()

    def make_event(self) -> PacketEvent:
        transport, port, _ = self.random.choices(
            TRAFFIC_MIX, weights=[m[2] for m in TRAFFIC_MIX])[0]
        device_ip, device_mac = self.random.choice(DEVICES)
        server = self.random.choice(SERVERS) if port != 53 else "192.168.1.1"
        sport = self.random.randint(30000, 60000)
        length = self.random.choice([66, 74, 120, 590, 1200, 1500])
        outgoing = self.random.random() < 0.45
        if server.startswith("192.168."):      # local DNS to the router
            src, dst, src_mac, dst_mac = device_ip, server, device_mac, GATEWAY[1]
        elif outgoing:
            src, dst, src_mac, dst_mac = device_ip, server, device_mac, GATEWAY[1]
        else:
            src, dst, src_mac, dst_mac = server, device_ip, GATEWAY[1], device_mac
        a_port, b_port = (sport, port) if outgoing else (port, sport)   # source port, destination port
        flags = self.random.choice(["A", "PA", "PA", "S", "SA", "FA"]) if transport == "tcp" else None
        ttl = self.random.choice([64, 64, 128, 55, 117])
        return PacketEvent(
            ts=time.time(), src=src, dst=dst,
            proto=classify(transport, a_port, b_port), length=length,
            sport=a_port, dport=b_port, src_mac=src_mac, dst_mac=dst_mac,
            ttl=ttl, flags=flags, info=describe(transport, a_port, b_port, flags, length),
            ip_version=4, seq=self.random.getrandbits(32) if transport == "tcp" else None,
            ack=self.random.getrandbits(32) if transport == "tcp" else None,
            window=65535 if transport == "tcp" else None,
            raw_hex=fake_frame(src_mac, dst_mac, src, dst, transport, a_port, b_port, ttl, flags, length).hex(),
        )

    # ---- fake attacks for the IDS demo (simulate_attack, only in simulation mode) ----
    def attack_events(self, kind: str, round_no: int = 0) -> list:
        """Packets that look like one attack on the fake network.

        round_no picks another victim each time, so pressing the button again
        inside the IDS cooldown (60 s) still shows a new alert."""
        if kind not in ATTACK_KINDS:
            raise ValueError(f"kind must be one of: {', '.join(ATTACK_KINDS)}")
        now = time.time()
        victim_ip, victim_mac = DEVICES[round_no % len(DEVICES)]
        attacker_ip = f"192.168.1.{66 + round_no % 100}"
        attacker_mac = ATTACKER[1]

        def tcp(i, src, dst, sport, dport, flags, payload=None, length=60):
            return PacketEvent(ts=now + i * 0.002, src=src, dst=dst, proto=classify("tcp", sport, dport),
                               length=length + len(payload or b""), sport=sport, dport=dport,
                               src_mac=attacker_mac, dst_mac=victim_mac, ttl=64, flags=flags,
                               info=describe("tcp", sport, dport, flags, length), ip_version=4,
                               payload=payload)

        if kind == "portscan":                       # like "nmap <ip>": SYN to 30 different ports
            return [tcp(i, attacker_ip, victim_ip, 50000, port, "S")
                    for i, port in enumerate([21, 22, 23, 25, 53, 80, 110, 135, 139, 143, 443, 445, 993,
                                              995, 1433, 1723, 3306, 3389, 5432, 5900, 6379, 8000,
                                              8080, 8443, 9000, 9200, 11211, 27017, 5000, 7000])]
        if kind == "synflood":                       # 250 SYN from made-up addresses in half a second
            return [tcp(i, f"10.{i % 7}.{i % 13}.{i % 250 + 1}", victim_ip, 1024 + i, 80, "S")
                    for i in range(250)]
        if kind == "signature":                      # an SQL injection and the EICAR test file over HTTP
            from ids.signature_scanner import load_default_signatures
            eicar = next(s for s in load_default_signatures() if s["name"] == "eicar_test_file")
            test_file = bytes.fromhex("".join(eicar["patterns"][0]["hex_parts"]))   # joined only here
            return [
                tcp(0, attacker_ip, victim_ip, 51000, 8000, "PA",
                    b"GET /?id=1%27%20OR%201=1-- HTTP/1.1\r\nHost: " + victim_ip.encode() + b"\r\n\r\n"),
                tcp(1, victim_ip, attacker_ip, 8000, 51000, "PA",
                    b"HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n\r\n" + test_file),
            ]
        # arpspoof: the real owner of an address answers ARP, then the attacker claims the same address
        spoofed_ip, real_mac = ([GATEWAY] + DEVICES)[round_no % (len(DEVICES) + 1)]
        return [
            ArpEvent(ts=now, op="reply", sender_ip=spoofed_ip, sender_mac=real_mac, target_ip=victim_ip),
            ArpEvent(ts=now + 0.5, op="reply", sender_ip=spoofed_ip, sender_mac=attacker_mac,
                     target_ip=victim_ip),
        ]

    def _run(self) -> None:
        # the router announces itself now and then (like DHCP / DNS replies)
        while not self.stop_flag.is_set():
            rate = max(1, int(self.packets_per_sec * self.random.uniform(0.5, 1.5)))
            for _ in range(rate // 10 or 1):
                self.on_event(self.make_event())
            if self.random.random() < 0.3:
                self.on_event(PacketEvent(ts=time.time(), src=GATEWAY[0], dst=self.random.choice(DEVICES)[0],
                                          proto="UDP", length=342, sport=67, dport=68,
                                          src_mac=GATEWAY[1], dst_mac="ff:ff:ff:ff:ff:ff"))
            self.stop_flag.wait(0.1)

    def start(self) -> None:
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def stop(self) -> None:
        self.stop_flag.set()
