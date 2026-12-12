"""Packet capture with scapy (PC, or a rooted phone running Termux).

Needs administrator / root. On Windows, install Npcap first.
"""
import threading
import time
from typing import Callable, Optional

from models import ArpEvent, PacketEvent
from protocols import classify, describe

MAX_PAYLOAD = 4096      # bytes kept for the IDS signature scanner


def packet_to_event(pkt) -> Optional[PacketEvent]:
    """Convert a scapy packet into a PacketEvent. Returns None for non-IP packets."""
    from scapy.layers.inet import ICMP, IP, TCP, UDP
    from scapy.layers.inet6 import IPv6
    from scapy.layers.l2 import Ether

    if pkt.haslayer(IP):
        ip = pkt[IP]
    elif pkt.haslayer(IPv6):
        ip = pkt[IPv6]
    else:
        return None

    sport = dport = None
    flags = None
    payload = None
    seq = ack = window = None
    if pkt.haslayer(TCP):
        tcp = pkt[TCP]
        transport, sport, dport = "tcp", tcp.sport, tcp.dport
        flags, seq, ack, window = str(tcp.flags), int(tcp.seq), int(tcp.ack), int(tcp.window)
        payload = _payload_of(tcp)
    elif pkt.haslayer(UDP):
        transport, sport, dport = "udp", pkt[UDP].sport, pkt[UDP].dport
        payload = _payload_of(pkt[UDP])
    elif pkt.haslayer(ICMP):
        transport = "icmp"
    else:
        transport = "other"

    src_mac = dst_mac = None
    if pkt.haslayer(Ether):
        src_mac, dst_mac = pkt[Ether].src, pkt[Ether].dst

    version = 4 if pkt.haslayer(IP) else 6
    ttl = getattr(ip, "ttl", None) if version == 4 else getattr(ip, "hlim", None)
    length = len(pkt)
    return PacketEvent(
        ts=float(getattr(pkt, "time", None) or time.time()),
        src=str(ip.src), dst=str(ip.dst),
        proto=classify(transport, sport, dport),
        length=length, sport=sport, dport=dport,
        src_mac=src_mac, dst_mac=dst_mac,
        ttl=int(ttl) if ttl is not None else None, flags=flags,
        info=describe(transport, sport, dport, flags, length),
        ip_version=version, seq=seq, ack=ack, window=window,
        raw_hex=bytes(pkt)[:96].hex(),
        payload=payload,
    )


def _payload_of(layer) -> Optional[bytes]:
    """The application data after a TCP or UDP header, without Ethernet padding."""
    from scapy.packet import Padding
    data = layer.payload
    if isinstance(data, Padding):
        return None
    raw = bytes(data)
    pad = data.getlayer(Padding)
    if pad is not None:
        raw = raw[: len(raw) - len(bytes(pad))]
    return raw[:MAX_PAYLOAD] or None


def arp_to_event(pkt) -> Optional[ArpEvent]:
    """Convert an ARP packet into an ArpEvent (only the IDS uses it). None for anything else."""
    from scapy.layers.l2 import ARP
    if not pkt.haslayer(ARP):
        return None
    arp = pkt[ARP]
    return ArpEvent(ts=float(getattr(pkt, "time", None) or time.time()),
                    op="reply" if int(arp.op) == 2 else "request",
                    sender_ip=str(arp.psrc), sender_mac=str(arp.hwsrc).lower(),
                    target_ip=str(arp.pdst))


def can_sniff() -> bool:
    """True if this process is allowed to capture packets."""
    try:
        from scapy.all import conf
        sock = conf.L2listen()
        sock.close()
        return True
    except Exception:
        return False


class ScapyCapture:
    def __init__(self, on_event: Callable[[PacketEvent], None], iface: Optional[str] = None):
        self.on_event = on_event
        self.iface = iface
        self.thread: Optional[threading.Thread] = None
        self.stop_flag = threading.Event()
        self.error: Optional[str] = None
        self.name = "scapy"

    @property
    def iface_label(self) -> str:
        """The network card being captured, for the start-up message."""
        if self.iface:
            return str(self.iface)
        try:
            from scapy.all import conf
            card = conf.iface
            return f"{getattr(card, 'description', '') or card} ({getattr(card, 'ip', '') or 'no IPv4'})"
        except Exception:
            return "default"

    def _handle(self, pkt) -> None:
        event = packet_to_event(pkt) or arp_to_event(pkt)   # ARP goes to the IDS only
        if event is not None:
            self.on_event(event)

    def _run(self) -> None:
        from scapy.all import sniff
        try:
            sniff(iface=self.iface, prn=self._handle, store=False,
                  stop_filter=lambda _p: self.stop_flag.is_set())
        except PermissionError:
            self.error = ("Packet capture needs administrator/root. Use sudo (Linux/Termux), "
                          "an Administrator terminal with Npcap (Windows), or --source procnet.")
        except Exception as error:   # keep the server alive if capture fails
            self.error = f"capture stopped: {error}"

    def start(self) -> None:
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def stop(self) -> None:
        self.stop_flag.set()
