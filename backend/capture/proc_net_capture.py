"""Non-root fallback: read the kernel's tables in /proc/net (Linux and Android).

It cannot see packets, so the result is coarser than scapy:
  * total throughput comes from the byte counters in /proc/net/dev
  * endpoints come from the connection tables (tcp, tcp6, udp, udp6)
  * each NEW connection becomes one event with length 0 (bytes per endpoint unknown)
Newer Android versions may block these files for normal apps.
"""
import socket
import struct
import threading
import time
from typing import Callable, Dict, List, Optional, Set, Tuple

from models import PacketEvent
from protocols import classify

TCP_ESTABLISHED = "01"


def parse_proc_net_dev(text: str) -> Tuple[int, int]:
    """Return (rx_bytes, tx_bytes) summed over all interfaces except loopback."""
    rx_total = tx_total = 0
    for line in text.splitlines()[2:]:
        if ":" not in line:
            continue
        name, data = line.split(":", 1)
        if name.strip() == "lo":
            continue
        fields = data.split()
        if len(fields) >= 9:
            rx_total += int(fields[0])
            tx_total += int(fields[8])
    return rx_total, tx_total


def hex_to_ipv4(hex_text: str) -> str:
    return socket.inet_ntoa(struct.pack("<I", int(hex_text, 16)))


def hex_to_ipv6(hex_text: str) -> str:
    raw = bytes.fromhex(hex_text)
    words = struct.unpack("<4I", raw)               # four 32-bit little-endian words
    return socket.inet_ntop(socket.AF_INET6, struct.pack(">4I", *words))


def parse_proc_net_connections(text: str, transport: str, ipv6: bool) -> List[Tuple[str, int, str, int]]:
    """Return (local_ip, local_port, remote_ip, remote_port) for live connections."""
    to_ip = hex_to_ipv6 if ipv6 else hex_to_ipv4
    result = []
    for line in text.splitlines()[1:]:
        fields = line.split()
        if len(fields) < 4:
            continue
        local_ip_hex, local_port_hex = fields[1].split(":")
        remote_ip_hex, remote_port_hex = fields[2].split(":")
        state = fields[3]
        remote_ip = to_ip(remote_ip_hex)
        if int(remote_port_hex, 16) == 0 or set(remote_ip) <= {"0", ".", ":"}:
            continue                                  # listening or unconnected socket
        if transport == "tcp" and state != TCP_ESTABLISHED:
            continue
        result.append((to_ip(local_ip_hex), int(local_port_hex, 16), remote_ip, int(remote_port_hex, 16)))
    return result


def read_file(path: str) -> Optional[str]:
    try:
        with open(path) as handle:
            return handle.read()
    except OSError:
        return None


def can_read_proc_net() -> bool:
    return read_file("/proc/net/dev") is not None


class ProcNetCapture:
    def __init__(self, on_event: Callable[[PacketEvent], None],
                 on_bytes: Callable[[int], None], poll_sec: float = 0.5):
        self.on_event = on_event
        self.on_bytes = on_bytes
        self.poll_sec = poll_sec
        self.stop_flag = threading.Event()
        self.thread: Optional[threading.Thread] = None
        self.error: Optional[str] = None
        self.name = "procnet"
        self.seen: Set[Tuple[str, int, str, int, str]] = set()
        self.last_total: Optional[int] = None

    def poll_once(self) -> None:
        dev = read_file("/proc/net/dev")
        if dev is None:
            self.error = "cannot read /proc/net/dev (blocked on this device)"
            return
        rx, tx = parse_proc_net_dev(dev)
        total = rx + tx
        if self.last_total is not None and total >= self.last_total:
            self.on_bytes(total - self.last_total)
        self.last_total = total

        current: Set[Tuple[str, int, str, int, str]] = set()
        tables = [("/proc/net/tcp", "tcp", False), ("/proc/net/tcp6", "tcp", True),
                  ("/proc/net/udp", "udp", False), ("/proc/net/udp6", "udp", True)]
        for path, transport, ipv6 in tables:
            text = read_file(path)
            if text is None:
                continue
            for local_ip, local_port, remote_ip, remote_port in parse_proc_net_connections(text, transport, ipv6):
                key = (local_ip, local_port, remote_ip, remote_port, transport)
                current.add(key)
                if key not in self.seen:
                    self.on_event(PacketEvent(
                        ts=time.time(), src=local_ip, dst=remote_ip,
                        proto=classify(transport, local_port, remote_port),
                        length=0, sport=local_port, dport=remote_port))
        self.seen = current

    def _run(self) -> None:
        while not self.stop_flag.is_set():
            try:
                self.poll_once()
            except Exception as error:
                self.error = f"procnet error: {error}"
            self.stop_flag.wait(self.poll_sec)

    def start(self) -> None:
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def stop(self) -> None:
        self.stop_flag.set()
