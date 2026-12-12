"""IDS layer 1: simple rules on packet headers (no extra library needed).

It only reads IP addresses, ports, TCP flags and ARP fields, never the payload,
so it works on HTTPS traffic too. Every detector counts events in a sliding time
window. When a count passes its threshold, one alert is made, and the same rule
stays quiet for that source for `cooldown_sec` (one alert, not one per packet).

Detectors (thresholds are in RuleConfig, all hand-picked):
  port scan     one source sends to many different ports of one host
  host sweep    one source contacts many different local hosts
  SYN flood     many TCP SYN (without ACK) to one destination
  ICMP flood    many ICMP packets from one source
  ARP spoofing  an IP address suddenly answers with another MAC address
  new device    a local IPv4 address sends for the first time (after the first minute)

Times come from the packets themselves (event.ts), so the tests can make up a timeline.
"""
import threading
from collections import Counter, OrderedDict, deque
from dataclasses import dataclass
from typing import Callable, Dict, Hashable, List, Optional, Tuple

from discovery import is_local_ip, is_trackable
from models import ArpEvent, PacketEvent


@dataclass
class RuleConfig:
    portscan_ports: int = 20          # different destination ports on one host ...
    portscan_window: float = 10.0     # ... within this many seconds
    sweep_hosts: int = 15             # different local hosts contacted by one source ...
    sweep_window: float = 10.0
    syn_count: int = 200              # TCP SYN without ACK to one destination ...
    syn_window: float = 5.0
    icmp_count: int = 100             # ICMP packets from one source ...
    icmp_window: float = 5.0
    cooldown_sec: float = 60.0        # one alert per rule and source in this time
    forget_after_sec: float = 120.0   # sources quiet this long are forgotten (bounded memory)
    new_device_grace_sec: float = 60.0   # no "new device" alerts in the first minute
    arp_memory_sec: float = 600.0     # how long an IP -> MAC pair from ARP is remembered
    max_tracked: int = 2000           # hard cap per table, the oldest entry goes first


class CountWindow:
    """How many events happened in the last `window` seconds."""

    def __init__(self, window: float):
        self.window = window
        self.times: deque = deque()
        self.last_seen = 0.0

    def add(self, ts: float) -> int:
        self.times.append(ts)
        self.last_seen = ts
        self._drop_old(ts)
        return len(self.times)

    def _drop_old(self, now: float) -> None:
        while self.times and self.times[0] < now - self.window:
            self.times.popleft()


class DistinctWindow:
    """How many DIFFERENT values were seen in the last `window` seconds."""

    def __init__(self, window: float):
        self.window = window
        self.items: deque = deque()       # (ts, value)
        self.counts: Counter = Counter()
        self.last_seen = 0.0

    def add(self, ts: float, value: Hashable) -> int:
        self.items.append((ts, value))
        self.counts[value] += 1
        self.last_seen = ts
        while self.items and self.items[0][0] < ts - self.window:
            _, old = self.items.popleft()
            self.counts[old] -= 1
            if self.counts[old] <= 0:
                del self.counts[old]
        return len(self.counts)


def is_syn_only(flags: Optional[str]) -> bool:
    """A connection attempt: SYN set, ACK not set ("S", not "SA")."""
    return bool(flags) and "S" in flags and "A" not in flags


class RulesEngine:
    def __init__(self, config: Optional[RuleConfig] = None,
                 on_alert: Optional[Callable[[dict], None]] = None):
        self.config = config or RuleConfig()
        self.on_alert = on_alert or (lambda alert: None)
        self.lock = threading.Lock()
        self.reset()

    def reset(self, start_ts: Optional[float] = None) -> None:
        """Forget everything (new source, new filter, or a test)."""
        with self.lock:
            self.start_ts = start_ts            # set by the first event when None
            self.portscan: Dict[Tuple[str, str], DistinctWindow] = {}
            self.sweep: Dict[str, DistinctWindow] = {}
            self.syn: Dict[str, CountWindow] = {}
            self.syn_sources: Dict[str, Counter] = {}
            self.icmp: Dict[str, CountWindow] = {}
            self.arp_table: "OrderedDict[str, Tuple[str, float]]" = OrderedDict()   # ip -> (mac, ts)
            self.known_local: "OrderedDict[str, float]" = OrderedDict()             # ip -> last seen
            self.cooldown: Dict[Tuple[str, str], float] = {}
            self.last_cleanup = 0.0

    # ---- input from the capture thread ----
    def observe(self, event) -> List[dict]:
        """Feed one PacketEvent or ArpEvent. Returns the alerts it caused (usually none)."""
        alerts: List[dict] = []
        with self.lock:
            ts = event.ts
            if self.start_ts is None:
                self.start_ts = ts
            if isinstance(event, ArpEvent):
                self._check_arp(event, alerts)
            elif isinstance(event, PacketEvent):
                self._check_packet(event, alerts)
            if ts - self.last_cleanup > 10:
                self._cleanup(ts)
        for alert in alerts:
            self.on_alert(alert)
        return alerts

    def _check_packet(self, ev: PacketEvent, alerts: List[dict]) -> None:
        c = self.config
        ts = ev.ts
        syn = ev.proto != "UDP" and is_syn_only(ev.flags)
        # Port scan: connection attempts (TCP SYN, or UDP to a well-known port) to many ports.
        # Answers from servers are not counted: their destination port is the client's random port.
        probe = syn or (ev.flags is None and ev.dport is not None and ev.dport < 1024
                        and (ev.sport or 0) >= 1024 and ev.proto in ("UDP", "DNS"))
        if probe and ev.dport is not None and is_trackable(ev.dst):
            window = self._get(self.portscan, (ev.src, ev.dst), lambda: DistinctWindow(c.portscan_window))
            ports = window.add(ts, ev.dport)
            if ports >= c.portscan_ports:
                self._fire(alerts, "port_scan", ev.src, ts, "high",
                           f"{ev.src} tried {ports} different ports on {ev.dst} within "
                           f"{c.portscan_window:g} s", ev, sport=None, dport=None)

        # Host sweep: attempts to reach many different local hosts (ARP requests count too).
        if (syn or ev.proto == "ICMP") and is_local_ip(ev.dst) and is_trackable(ev.dst) and ev.dst != ev.src:
            self._sweep(ev.src, ev.dst, ts, alerts, ev)

        # SYN flood: many connection attempts to one destination, from any number of sources.
        if syn:
            window = self._get(self.syn, ev.dst, lambda: CountWindow(c.syn_window))
            count = window.add(ts)
            sources = self.syn_sources.setdefault(ev.dst, Counter())
            sources[ev.src] += 1
            if count >= c.syn_count:
                top_source = sources.most_common(1)[0][0] if sources else ev.src
                many = len(sources) > 1
                self._fire(alerts, "syn_flood", ev.dst, ts, "high",
                           f"{count} TCP connection attempts (SYN) to {ev.dst} within "
                           f"{c.syn_window:g} s" + (f", from {len(sources)} sources" if many else ""),
                           ev, src=top_source, sport=None)
                sources.clear()

        # ICMP flood: one source sending many ICMP packets.
        if ev.proto == "ICMP":
            window = self._get(self.icmp, ev.src, lambda: CountWindow(c.icmp_window))
            count = window.add(ts)
            if count >= c.icmp_count:
                self._fire(alerts, "icmp_flood", ev.src, ts, "medium",
                           f"{ev.src} sent {count} ICMP packets within {c.icmp_window:g} s",
                           ev, sport=None, dport=None)

        self._new_device(ev.src, ts, alerts, ev)

    def _sweep(self, src: str, dst: str, ts: float, alerts: List[dict], ev=None) -> None:
        c = self.config
        window = self._get(self.sweep, src, lambda: DistinctWindow(c.sweep_window))
        hosts = window.add(ts, dst)
        if hosts >= c.sweep_hosts:
            self._fire(alerts, "host_sweep", src, ts, "medium",
                       f"{src} contacted {hosts} different local hosts within {c.sweep_window:g} s",
                       ev, src=src, dst=None, sport=None, dport=None,
                       proto=ev.proto if ev is not None else "ARP")

    def _check_arp(self, ev: ArpEvent, alerts: List[dict]) -> None:
        c = self.config
        ip, mac, ts = ev.sender_ip, (ev.sender_mac or "").lower(), ev.ts
        if ev.op == "request" and ev.target_ip and ev.target_ip != ip and is_local_ip(ev.target_ip):
            self._sweep(ip, ev.target_ip, ts, alerts)
        if not ip or ip == "0.0.0.0" or not mac:
            return                                   # ARP probe without a sender address
        known = self.arp_table.get(ip)
        if known is not None and known[0] != mac and ts - known[1] <= c.arp_memory_sec:
            self._fire(alerts, "arp_spoof", ip, ts, "high",
                       f"{ip} was at {known[0]} and is now announced at {mac} "
                       "(another device may be pretending to be it)",
                       None, src=ip, dst=ev.target_ip or None, sport=None, dport=None, proto="ARP")
        self.arp_table[ip] = (mac, ts)
        self.arp_table.move_to_end(ip)
        while len(self.arp_table) > c.max_tracked:
            self.arp_table.popitem(last=False)
        self._new_device(ip, ts, alerts, None, proto="ARP")

    def _new_device(self, ip: str, ts: float, alerts: List[dict], ev, proto: Optional[str] = None) -> None:
        """A local IPv4 address that has never sent anything before (IPv6 addresses change too often)."""
        if not ip or ":" in ip or not is_local_ip(ip) or not is_trackable(ip):
            return
        seen = ip in self.known_local
        self.known_local[ip] = ts
        self.known_local.move_to_end(ip)
        while len(self.known_local) > self.config.max_tracked:
            self.known_local.popitem(last=False)
        if not seen and ts - self.start_ts >= self.config.new_device_grace_sec:
            self._fire(alerts, "new_device", ip, ts, "info",
                       f"New device on the network: {ip}", ev, src=ip, dst=None,
                       sport=None, dport=None, proto=proto or (ev.proto if ev else None))

    # ---- helpers ----
    def _get(self, table: dict, key, make):
        window = table.get(key)
        if window is None:
            if len(table) >= self.config.max_tracked:
                oldest = min(table, key=lambda k: table[k].last_seen)
                del table[oldest]
            window = table[key] = make()
        return window

    def _fire(self, alerts: List[dict], rule: str, key: str, ts: float, severity: str,
              description: str, ev, **fields) -> None:
        last = self.cooldown.get((rule, key))
        if last is not None and ts - last < self.config.cooldown_sec:
            return
        self.cooldown[(rule, key)] = ts
        alert = {
            "ts": ts, "layer": "rules", "severity": severity, "rule": rule,
            "description": description,
            "src": ev.src if ev is not None else None, "dst": ev.dst if ev is not None else None,
            "sport": ev.sport if ev is not None else None, "dport": ev.dport if ev is not None else None,
            "proto": ev.proto if ev is not None else None,
        }
        alert.update(fields)
        alerts.append(alert)

    def _cleanup(self, now: float) -> None:
        """Forget sources that were quiet for forget_after_sec, so memory stays small."""
        self.last_cleanup = now
        limit = now - self.config.forget_after_sec
        for table in (self.portscan, self.sweep, self.syn, self.icmp):
            for key in [k for k, w in table.items() if w.last_seen < limit]:
                del table[key]
        for dst in [d for d in self.syn_sources if d not in self.syn]:
            del self.syn_sources[dst]
        for key in [k for k, t in self.cooldown.items() if t < now - self.config.cooldown_sec]:
            del self.cooldown[key]
        arp_limit = now - self.config.arp_memory_sec
        while self.arp_table and next(iter(self.arp_table.values()))[1] < arp_limit:
            self.arp_table.popitem(last=False)

    def tracked_count(self) -> int:
        """How many sources are remembered right now (used by the memory test)."""
        with self.lock:
            return len(self.portscan) + len(self.sweep) + len(self.syn) + len(self.icmp)
