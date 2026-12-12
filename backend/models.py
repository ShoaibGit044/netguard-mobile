"""Small data classes shared by the whole backend."""
from dataclasses import dataclass
from typing import Optional


@dataclass
class PacketEvent:
    """One observed packet (or one observed connection in the /proc/net fallback)."""
    ts: float                      # time.time() when seen
    src: str                       # source IP
    dst: str                       # destination IP
    proto: str                     # TCP, UDP, DNS, HTTP, HTTPS, ICMP or OTHER
    length: int                    # bytes on the wire (0 if unknown)
    sport: Optional[int] = None
    dport: Optional[int] = None
    src_mac: Optional[str] = None  # used to guess the gateway and the device type
    dst_mac: Optional[str] = None
    # extra detail for the packet-details screen (all optional)
    ttl: Optional[int] = None
    flags: Optional[str] = None    # TCP flags such as "PA" (PSH + ACK)
    info: Optional[str] = None     # one-line summary like Wireshark's Info column
    ip_version: Optional[int] = None
    seq: Optional[int] = None
    ack: Optional[int] = None
    window: Optional[int] = None
    raw_hex: Optional[str] = None  # first bytes of the frame as hex (for the hex view)
    # bytes after the TCP/UDP header (max 4096). Only the IDS signature scanner reads it:
    # it is never put in a snapshot, the packet list or Firestore.
    payload: Optional[bytes] = None
    packet_no: Optional[int] = None  # the "no" it got in the packet list (set by SnapshotBuilder)


@dataclass
class ArpEvent:
    """One ARP packet ("who has 192.168.1.5?" or "192.168.1.5 is at aa:bb:..").

    Only the intrusion detection uses it (ARP spoofing and host sweeps). It is not
    counted in the snapshot, because ARP has no IP addresses of its own.
    """
    ts: float
    op: str                        # "request" or "reply"
    sender_ip: str
    sender_mac: str
    target_ip: str
