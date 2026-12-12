"""NetGuard intrusion detection (IDS): three small layers and one list of alerts.

  layer 1  rules_engine.py       header rules (port scan, floods, ARP spoofing ...), always on
  layer 2  signature_scanner.py  known attack text in cleartext payloads (yara-x / yara / re)
  layer 3  anomaly.py            0..1 "unusual traffic" score per interval (PyOD / sklearn / z-score)

Who calls what:
  capture thread  -> observe(event) via SnapshotBuilder.add_packet (rules now, payload into a queue)
  worker thread   -> signature scans, then _add() for each match
  event loop      -> interval(stats) once per snapshot (the anomaly score runs on a worker thread)

Every alert says if it is `simulated` (made while the fake traffic source runs), so
the app can never mix up a real alert with a test one. Alerts never carry payload bytes.
"""
import itertools
import threading
from collections import deque
from typing import Callable, List, Optional

from models import ArpEvent, PacketEvent

from .anomaly import AnomalyDetector
from .rules_engine import RuleConfig, RulesEngine
from .signature_scanner import SignatureScanner

MAX_ALERTS = 100
ALERT_FIELDS = ("id", "ts", "layer", "severity", "rule", "description",
                "src", "dst", "sport", "dport", "proto", "simulated")
LIMITED_SOURCES = {
    # source name -> why layers 1 and 2 cannot see everything
    "procnet": ("procnet sees new connections, not packets: no TCP flags, ICMP or ARP",
                "procnet has no packet payloads"),
}


class IdsEngine:
    def __init__(self, enabled: bool = True, model: str = "auto", rules_dir: Optional[str] = None,
                 warmup: int = 60, signature_engine: str = "auto",
                 rule_config: Optional[RuleConfig] = None):
        self.enabled = enabled
        self.lock = threading.Lock()
        self.alerts: deque = deque(maxlen=MAX_ALERTS)
        self.new_alerts: List[dict] = []
        self.alert_count = 0
        self.high_alert_count = 0
        self._ids = itertools.count(1)
        self.source_name: Callable[[], str] = lambda: "simulate"   # set by main.create_app
        self.tag_packet: Callable[[int, int], None] = lambda no, alert_id: None
        self.rules = self.signatures = self.anomaly = None
        if enabled:
            self.rules = RulesEngine(rule_config)
            self.signatures = SignatureScanner(rules_dir, engine=signature_engine,
                                               on_alert=self._signature_alert)
            self.anomaly = AnomalyDetector(model=model, warmup=warmup, on_alarm=self._add)

    # ---- alerts ----
    @property
    def simulated(self) -> bool:
        return self.source_name() == "simulate"

    def _add(self, alert: dict, simulated: Optional[bool] = None) -> dict:
        with self.lock:
            full = {key: alert.get(key) for key in ALERT_FIELDS}
            full["id"] = next(self._ids)
            full["ts"] = round(float(alert.get("ts") or 0), 3)
            full["simulated"] = self.simulated if simulated is None else bool(simulated)
            self.alerts.append(full)
            self.new_alerts.append(full)
            del self.new_alerts[:-MAX_ALERTS]                     # an app that was away gets get_alerts
            self.alert_count += 1
            if full["severity"] == "high":
                self.high_alert_count += 1
        return full

    def _signature_alert(self, alert: dict, event) -> None:
        full = self._add(alert)
        number = getattr(event, "packet_no", None)
        if number is not None:
            self.tag_packet(number, full["id"])                  # mark the packet in the list, if still there

    def add_external(self, alert: dict, simulated: bool) -> dict:
        """For simulate_attack: an alert made outside the three layers."""
        return self._add(alert, simulated=simulated)

    def all_alerts(self) -> List[dict]:
        with self.lock:
            return list(self.alerts)

    # ---- called from the capture thread ----
    def observe(self, event) -> List[int]:
        """Layer 1 now. Returns the ids of the alerts this packet caused."""
        if not self.enabled:
            return []
        return [self._add(alert)["id"] for alert in self.rules.observe(event)]

    def scan_later(self, event) -> None:
        """Layer 2: queue the payload for the signature worker (never waits)."""
        if self.enabled and isinstance(event, PacketEvent):
            self.signatures.submit(event)

    # ---- called once per interval ----
    def interval(self, stats: dict, ts: float) -> dict:
        """Layer 3 plus the alerts since the last snapshot: the snapshot's `ids` object.
        Run it on a worker thread (the PyOD / sklearn score takes a few ms)."""
        if not self.enabled:
            return {"enabled": False, "layers": self.layer_status(), "status": "off",
                    "warmup_progress": 0, "warmup_target": 0, "anomaly_score": None,
                    "is_anomaly": False, "top_reason": None, "new_alerts": [],
                    "alert_count": 0, "high_alert_count": 0}
        state = self.anomaly.update(stats, ts)
        with self.lock:
            new, self.new_alerts = self.new_alerts, []
            count, high = self.alert_count, self.high_alert_count
        return {
            "enabled": True,
            "layers": self.layer_status(),
            "status": state["status"],
            "warmup_progress": state["warmup_progress"],
            "warmup_target": state["warmup_target"],
            "anomaly_score": state["anomaly_score"],
            "is_anomaly": state["is_anomaly"],
            "top_reason": state["top_reason"],
            "new_alerts": new,
            "alert_count": count,
            "high_alert_count": high,
        }

    # ---- resets ----
    def reset_baseline(self) -> None:
        """Learn normal traffic again (filter, interval, capture or source changed, or the app asked)."""
        if self.enabled:
            self.anomaly.reset()

    def source_changed(self) -> None:
        """New traffic source: forget what layer 1 learned and learn normal traffic again."""
        if self.enabled:
            self.rules.reset()
            self.signatures.reset_counters()
            self.anomaly.reset()

    # ---- what the app and /health are told ----
    def layer_status(self) -> dict:
        caps = self.capabilities()
        return {layer: caps[layer]["status"] for layer in ("rules", "signature", "anomaly")}

    def capabilities(self, with_stats: bool = False) -> dict:
        if not self.enabled:
            off = {"engine": None, "status": "off", "reason": "started with --ids off"}
            return {"enabled": False, "rules": dict(off), "signature": dict(off), "anomaly": dict(off)}
        limited = LIMITED_SOURCES.get(self.source_name())
        rules = {"engine": "builtin", "status": "limited" if limited else "active",
                 "reason": limited[0] if limited else None}
        signature = self.signatures.capability()
        if limited:
            signature = {**signature, "status": "limited", "reason": limited[1]}
        anomaly = self.anomaly.capability()
        caps = {"enabled": True, "rules": rules, "signature": signature, "anomaly": anomaly}
        if with_stats:
            caps["signature_stats"] = self.signatures.stats()
            caps["alert_count"] = self.alert_count
        return caps

    def summary(self) -> str:
        """One line for the start-up message."""
        if not self.enabled:
            return "IDS: off (--ids off)"
        caps = self.capabilities()
        return (f"IDS: rules=builtin  signatures={caps['signature']['engine']}  "
                f"anomaly={caps['anomaly']['engine']} (learns from the first "
                f"{self.anomaly.warmup} intervals with traffic)")

    # ---- life cycle ----
    def start(self) -> None:
        if self.enabled:
            self.signatures.start()

    def stop(self) -> None:
        if self.enabled:
            self.signatures.stop()
            self.anomaly.close()
