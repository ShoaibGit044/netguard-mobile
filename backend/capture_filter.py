"""A small capture filter: only packets that match are counted and shown.

Fields (all optional, empty means "any"):
    src    source IP        exact "192.168.0.104", prefix "192.168.0." or "192.168.0.*", or CIDR "192.168.0.0/24"
    dst    destination IP   same forms as src
    proto  TCP, UDP, DNS, HTTP, HTTPS, ICMP or OTHER

This runs in Python before the statistics are made, so a filtered capture only
contains the matching traffic. It is not a kernel (BPF) filter: the packets are
still read from the network card, they are just thrown away straight afterwards.
"""
import ipaddress
import re
from dataclasses import dataclass
from typing import Optional

from models import PacketEvent
from protocols import PROTOCOLS

_ALLOWED = re.compile(r"^[0-9a-fA-F:.*/]{1,64}$")


def _clean_ip(value) -> str:
    text = ("" if value is None else str(value)).strip()
    if text == "":
        return ""
    if not _ALLOWED.match(text):
        raise ValueError(f"not a valid IP address or prefix: {text[:40]}")
    if "/" in text:
        try:
            ipaddress.ip_network(text, strict=False)
        except ValueError:
            raise ValueError(f"not a valid network: {text}")
    return text


def _ip_matches(rule: str, ip: str) -> bool:
    if rule == "":
        return True
    if "/" in rule:
        try:
            return ipaddress.ip_address(ip) in ipaddress.ip_network(rule, strict=False)
        except ValueError:
            return False
    if rule.endswith("*"):
        return ip.startswith(rule[:-1])
    if rule.endswith("."):
        return ip.startswith(rule)
    return ip == rule


@dataclass
class CaptureFilter:
    src: str = ""
    dst: str = ""
    proto: str = ""

    @classmethod
    def from_message(cls, message: dict) -> "CaptureFilter":
        proto = ("" if message.get("proto") is None else str(message.get("proto"))).strip().upper()
        if proto and proto not in PROTOCOLS:
            raise ValueError("proto must be one of: " + ", ".join(PROTOCOLS))
        return cls(src=_clean_ip(message.get("src")), dst=_clean_ip(message.get("dst")), proto=proto)

    @property
    def active(self) -> bool:
        return bool(self.src or self.dst or self.proto)

    def matches(self, ev: PacketEvent) -> bool:
        if self.proto and ev.proto != self.proto:
            return False
        return _ip_matches(self.src, ev.src) and _ip_matches(self.dst, ev.dst)

    def to_dict(self) -> dict:
        return {"src": self.src, "dst": self.dst, "proto": self.proto}
