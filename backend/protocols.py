"""Turns (transport protocol, ports) into the labels the app shows."""
from typing import Optional

PROTOCOLS = ["TCP", "UDP", "DNS", "HTTP", "HTTPS", "ICMP", "OTHER"]


def classify(transport: str, sport: Optional[int], dport: Optional[int]) -> str:
    """transport is 'tcp', 'udp', 'icmp' or anything else."""
    if transport == "icmp":
        return "ICMP"
    if transport not in ("tcp", "udp"):
        return "OTHER"
    ports = {sport, dport}
    if 53 in ports:
        return "DNS"
    if 443 in ports:
        return "HTTPS"          # also catches QUIC (UDP 443)
    if 80 in ports or 8080 in ports:
        return "HTTP"
    return "TCP" if transport == "tcp" else "UDP"


def describe(transport: str, sport: Optional[int], dport: Optional[int],
             flags: Optional[str] = None, length: int = 0) -> str:
    """A short one-line summary of a packet, like Wireshark's Info column."""
    if transport == "tcp":
        return f"{sport} \u2192 {dport} [{flags or '-'}] Len={length}"
    if transport == "udp":
        return f"{sport} \u2192 {dport} Len={length}"
    if transport == "icmp":
        return "ICMP message"
    return "Other IP protocol"
