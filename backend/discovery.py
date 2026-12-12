"""Passive endpoint discovery: learn who is on the network from packet headers only.

No ping sweep. Every packet tells us two IP addresses; we remember them, count
their traffic, and decide whether each one is the gateway, a local device or a
remote server.
"""
import ipaddress
import threading
import time
from collections import Counter
from dataclasses import dataclass
from typing import Dict, Iterable, Optional

from devices import guess_device
from models import PacketEvent


def parse_ip(text: str):
    try:
        return ipaddress.ip_address(text)
    except ValueError:
        return None


def is_trackable(ip_text: str) -> bool:
    """False for broadcast, multicast, unspecified and loopback addresses."""
    ip = parse_ip(ip_text)
    if ip is None:
        return False
    if ip.is_multicast or ip.is_unspecified or ip.is_loopback:
        return False
    if ip_text == "255.255.255.255" or ip_text.endswith(".255"):
        return False
    return True


def is_local_ip(ip_text: str) -> bool:
    ip = parse_ip(ip_text)
    return bool(ip) and (ip.is_private or ip.is_link_local)


@dataclass
class Endpoint:
    ip: str
    total_bytes: int = 0
    total_packets: int = 0
    total_bytes_in: int = 0       # received by this endpoint (it was the destination)
    total_bytes_out: int = 0      # sent by this endpoint (it was the source)
    total_packets_in: int = 0
    total_packets_out: int = 0
    first_seen: float = 0.0
    last_seen: float = 0.0


class EndpointRegistry:
    """Remembers every endpoint seen, with running totals."""

    def __init__(self, max_endpoints: int = 500, own_ips: Iterable[str] = ()):
        self.max_endpoints = max_endpoints
        self.own_ips = set(own_ips)               # addresses of the computer running the backend
        self.endpoints: Dict[str, Endpoint] = {}
        self.gateway_votes: Counter = Counter()   # MAC that receives packets for remote IPs
        self.mac_to_ip: Dict[str, str] = {}       # MAC -> private IP seen sending from it
        self.ip_to_mac: Dict[str, str] = {}       # private IP -> its MAC (device type guess)
        self.lock = threading.Lock()

    def observe(self, ev: PacketEvent) -> None:
        with self.lock:
            now = ev.ts or time.time()
            for ip, sending in ((ev.src, True), (ev.dst, False)):
                if not is_trackable(ip):
                    continue
                endpoint = self.endpoints.get(ip)
                if endpoint is None:
                    endpoint = Endpoint(ip=ip, first_seen=now)
                    self.endpoints[ip] = endpoint
                endpoint.total_bytes += ev.length
                endpoint.total_packets += 1
                if sending:
                    endpoint.total_bytes_out += ev.length
                    endpoint.total_packets_out += 1
                else:
                    endpoint.total_bytes_in += ev.length
                    endpoint.total_packets_in += 1
                endpoint.last_seen = now
            if ev.src_mac and is_local_ip(ev.src) and is_trackable(ev.src):
                self.mac_to_ip[ev.src_mac] = ev.src
                self.ip_to_mac[ev.src] = ev.src_mac
            # A local device sending to a remote IP hands the packet to the gateway.
            if ev.dst_mac and is_local_ip(ev.src) and not is_local_ip(ev.dst) and is_trackable(ev.dst):
                self.gateway_votes[ev.dst_mac] += 1
            if len(self.endpoints) > self.max_endpoints:
                self._evict()

    def reset(self, own_ips: Iterable[str] = ()) -> None:
        """Forget everything (used when switching between real and fake traffic)."""
        with self.lock:
            self.endpoints.clear()
            self.gateway_votes.clear()
            self.mac_to_ip.clear()
            self.ip_to_mac.clear()
            self.own_ips = set(own_ips)

    def _evict(self) -> None:
        oldest = min(self.endpoints.values(), key=lambda e: e.last_seen)
        del self.endpoints[oldest.ip]

    def gateway_ip(self) -> Optional[str]:
        """Best guess for the router's IP, or None if not enough traffic yet."""
        with self.lock:
            if self.gateway_votes:
                mac = self.gateway_votes.most_common(1)[0][0]
                ip = self.mac_to_ip.get(mac)
                if ip:
                    return ip
            # Fallback without MAC information: a private address ending in .1 or .254
            local = [e for e in self.endpoints.values() if is_local_ip(e.ip)]
            for endpoint in sorted(local, key=lambda e: -e.total_bytes):
                if endpoint.ip.endswith(".1") or endpoint.ip.endswith(".254"):
                    return endpoint.ip
            return None

    def role_of(self, ip: str, gateway: Optional[str]) -> str:
        if gateway is not None and ip == gateway:
            return "gateway"
        return "local" if is_local_ip(ip) else "remote"

    def get(self, ip: str) -> Optional[Endpoint]:
        with self.lock:
            return self.endpoints.get(ip)

    def device_info(self, ip: str, role: str) -> dict:
        """MAC address and a best-guess device type for the topology map."""
        with self.lock:
            mac = self.ip_to_mac.get(ip)
        device_type, label = guess_device(ip, role, mac, is_self=ip in self.own_ips)
        return {"mac": mac, "device_type": device_type, "name": label}
