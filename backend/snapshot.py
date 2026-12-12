"""Builds one JSON snapshot per interval from the packets seen in that interval."""
import threading
import time
from collections import deque
from typing import Dict, List, Tuple

from capture_filter import CaptureFilter
from discovery import EndpointRegistry, is_trackable
from models import ArpEvent, PacketEvent
from protocols import PROTOCOLS

SNAPSHOT_VERSION = 1


class SnapshotBuilder:
    def __init__(self, registry: EndpointRegistry, max_packets: int = 50,
                 top_endpoints: int = 20, top_links: int = 30):
        self.registry = registry
        self.max_packets = max_packets
        self.top_endpoints = top_endpoints
        self.top_links = top_links
        self.lock = threading.Lock()
        self.enabled = True                      # capture on / off (set by the app)
        self.capture_filter = CaptureFilter()    # only matching packets are counted
        self.packet_number = 0                   # running packet number, never reset
        self.ids = None                          # the IDS engine, when it is on (ids/__init__.py)
        self.last_window_stats: dict = {}        # full counts of the last interval (IDS anomaly layer)
        self._reset()

    # ---- capture control (called from the event loop) ----
    def set_enabled(self, enabled: bool) -> None:
        self.enabled = bool(enabled)

    def set_filter(self, capture_filter: CaptureFilter) -> None:
        self.capture_filter = capture_filter

    def clear(self) -> None:
        """Drop the counts of the current interval (the source was switched)."""
        with self.lock:
            self._reset()

    def state(self) -> dict:
        return {"enabled": self.enabled, "filter": self.capture_filter.to_dict()}

    def _reset(self) -> None:
        self.by_proto: Dict[str, List[int]] = {p: [0, 0] for p in PROTOCOLS}   # [packets, bytes]
        self.total_packets = 0
        self.total_bytes = 0
        self.extra_bytes = 0            # bytes known only as a total (no packet detail)
        self.recent: deque = deque(maxlen=self.max_packets)
        self.window_endpoints: Dict[str, Dict[str, int]] = {}                   # ip -> counters
        self.window_links: Dict[Tuple[str, str], int] = {}
        self.window_dst_ports: set = set()      # different destination ports this interval

    # ---- called from the capture thread ----
    def add_packet(self, ev: PacketEvent) -> None:
        if isinstance(ev, ArpEvent):                 # ARP has no IP traffic to count: IDS only
            if self.enabled and self.ids is not None:
                self.ids.observe(ev)
            return
        if not self.enabled:
            return                                   # capture is off: the IDS is paused too
        ids = self.ids
        # The IDS sees every packet, also those the filter hides: a filter must not hide an attack.
        alert_ids = ids.observe(ev) if ids is not None else []
        if not self.capture_filter.matches(ev):
            if ids is not None:
                ids.scan_later(ev)
            return                                   # the filter rejects it
        self.registry.observe(ev)
        with self.lock:
            counts = self.by_proto.setdefault(ev.proto, [0, 0])
            counts[0] += 1
            counts[1] += ev.length
            self.total_packets += 1
            self.total_bytes += ev.length
            self.packet_number += 1
            ev.packet_no = self.packet_number
            if ev.dport is not None and len(self.window_dst_ports) < 70000:
                self.window_dst_ports.add(ev.dport)
            self.recent.append({
                "no": self.packet_number,
                "ts": round(ev.ts, 3),
                "time": time.strftime("%H:%M:%S", time.localtime(ev.ts)) + ".%03d" % int((ev.ts % 1) * 1000),
                "src": ev.src, "dst": ev.dst, "proto": ev.proto, "length": ev.length,
                "sport": ev.sport, "dport": ev.dport, "ttl": ev.ttl, "flags": ev.flags,
                "info": ev.info, "version": ev.ip_version, "seq": ev.seq, "ack": ev.ack,
                "window": ev.window, "src_mac": ev.src_mac, "dst_mac": ev.dst_mac,
                "hex": ev.raw_hex,
                "alert_ids": alert_ids,          # IDS alerts this packet caused (empty when clean)
            })
            for ip, sending in ((ev.src, True), (ev.dst, False)):
                if is_trackable(ip):
                    entry = self.window_endpoints.setdefault(ip, {
                        "bytes": 0, "packets": 0, "bytes_in": 0, "bytes_out": 0,
                        "packets_in": 0, "packets_out": 0})
                    entry["bytes"] += ev.length
                    entry["packets"] += 1
                    entry["bytes_out" if sending else "bytes_in"] += ev.length
                    entry["packets_out" if sending else "packets_in"] += 1
            if is_trackable(ev.src) and is_trackable(ev.dst):
                key = (ev.src, ev.dst)
                self.window_links[key] = self.window_links.get(key, 0) + ev.length
        if ids is not None:
            ids.scan_later(ev)                       # payload signatures, on the IDS worker thread

    def tag_packet(self, number: int, alert_id: int) -> None:
        """A signature alert came in after the packet was listed: add its id to that packet."""
        with self.lock:
            for row in self.recent:
                if row["no"] == number:
                    row["alert_ids"] = row["alert_ids"] + [alert_id]
                    return

    def add_bytes_only(self, nbytes: int) -> None:
        """Used by the /proc/net fallback, which sees byte totals but no packets."""
        if not self.enabled or self.capture_filter.active:
            return                                   # byte totals cannot be filtered
        with self.lock:
            self.extra_bytes += max(0, nbytes)

    # ---- called once per interval from the event loop ----
    def build(self, elapsed_sec: float, interval_sec: float) -> dict:
        elapsed = max(elapsed_sec, 0.001)
        gateway = self.registry.gateway_ip()
        with self.lock:
            window_bytes = self.total_bytes + self.extra_bytes
            endpoints = []
            ranked = sorted(self.window_endpoints.items(), key=lambda kv: -kv[1]["bytes"])
            for ip, c in ranked[: self.top_endpoints]:
                known = self.registry.get(ip)
                role = self.registry.role_of(ip, gateway)
                item = {
                    "ip": ip,
                    "role": role,
                    "bytes": c["bytes"],
                    "packets": c["packets"],
                    "bytes_in": c["bytes_in"],
                    "bytes_out": c["bytes_out"],
                    "packets_in": c["packets_in"],
                    "packets_out": c["packets_out"],
                    "total_bytes": known.total_bytes if known else c["bytes"],
                    "total_packets": known.total_packets if known else c["packets"],
                    "total_bytes_in": known.total_bytes_in if known else c["bytes_in"],
                    "total_bytes_out": known.total_bytes_out if known else c["bytes_out"],
                    "total_packets_in": known.total_packets_in if known else c["packets_in"],
                    "total_packets_out": known.total_packets_out if known else c["packets_out"],
                }
                item.update(self.registry.device_info(ip, role))   # mac, device_type, name
                endpoints.append(item)
            links = [{"src": s, "dst": d, "bytes": b} for (s, d), b in
                     sorted(self.window_links.items(), key=lambda kv: -kv[1])[: self.top_links]]
            snapshot = {
                "type": "snapshot",
                "version": SNAPSHOT_VERSION,
                "timestamp": round(time.time(), 3),
                "interval_sec": interval_sec,
                "total_kbps": round(window_bytes * 8 / 1000 / elapsed, 2),
                "packets_per_sec": round(self.total_packets / elapsed, 2),
                "by_protocol": {p: {"packets": c[0], "bytes": c[1]}
                                for p, c in self.by_proto.items() if c[0] or c[1]},
                "gateway": gateway,
                "endpoints": endpoints,
                "links": links,
                "packets": list(self.recent),
                "capture": self.state(),
            }
            # not sent to the app: the anomaly layer needs the counts before the top-20 / top-30 cut
            self.last_window_stats = {
                "elapsed_sec": elapsed, "bytes": window_bytes, "packets": self.total_packets,
                "by_protocol": {p: c[0] for p, c in self.by_proto.items()},
                "endpoints": len(self.window_endpoints), "links": len(self.window_links),
                "dst_ports": len(self.window_dst_ports),
            }
            self._reset()
        return snapshot
