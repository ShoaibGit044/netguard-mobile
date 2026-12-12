"""IDS layer 3: an anomaly score for every interval ("is this traffic unusual for me?").

It first learns what normal traffic looks like on this network (the warm-up: the
first 60 intervals that have traffic), then gives each new interval a score from
0.0 (normal) to 1.0 (very unusual).

Engines (--ids-model auto|pyod|sklearn|zscore; auto = the first one that works):
  pyod      PyOD IForest (needs numba)
  sklearn   scikit-learn IsolationForest(n_estimators=50, contamination=0.05, random_state=42)
  zscore    built-in: robust z-score per feature (median and MAD, Python's statistics module)

How the 0..1 score is made:
  pyod      IForest.predict_proba(x, method="linear"): the raw outlier score is scaled
            between the lowest and highest score seen while learning, then cut to 0..1
  sklearn,  percentile: the share of learning intervals whose raw score is lower than
  zscore    this interval's raw score (1.0 = more unusual than everything seen while learning)
An interval counts as unusual when its score is >= 0.99. Only 3 unusual intervals in a
row raise an alarm, so one odd second does not.

The model is fitted on a worker thread, never on the asyncio event loop. Every
10 minutes it is fitted again on the last 300 normal intervals, so the baseline
follows slow changes. Intervals that were unusual are never used for learning.
"""
import importlib.util
import math
import statistics
import threading
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from typing import Callable, List, Optional

FEATURES = [
    # (key, words for the app, kind) kind: rate = per second, share = 0..1, size = bytes
    ("kbps", "traffic (kbps)", "rate"),
    ("pps", "packets/s", "rate"),
    ("tcp_share", "TCP share", "share"),
    ("udp_share", "UDP share", "share"),
    ("dns_share", "DNS share", "share"),
    ("web_share", "HTTP/HTTPS share", "share"),
    ("icmp_share", "ICMP share", "share"),
    ("endpoints", "active devices per second", "rate"),
    ("links", "connections per second", "rate"),
    ("dst_ports", "different ports per second", "rate"),
    ("avg_size", "average packet size", "size"),
]
MODELS = ("pyod", "sklearn", "zscore")
UNUSUAL = 0.99


def features_from_stats(stats: dict) -> Optional[List[float]]:
    """Turn SnapshotBuilder.last_window_stats into the feature list. None for an empty interval."""
    packets = stats.get("packets", 0)
    if not packets:
        return None
    seconds = max(stats.get("elapsed_sec", 1.0), 0.001)
    proto = stats.get("by_protocol", {})
    share = lambda *names: sum(proto.get(n, 0) for n in names) / packets
    return [
        stats.get("bytes", 0) * 8 / 1000 / seconds,
        packets / seconds,
        share("TCP"), share("UDP"), share("DNS"), share("HTTP", "HTTPS"), share("ICMP"),
        stats.get("endpoints", 0) / seconds,
        stats.get("links", 0) / seconds,
        stats.get("dst_ports", 0) / seconds,
        stats.get("bytes", 0) / packets,
    ]


def _installed(name: str) -> bool:
    try:
        return importlib.util.find_spec(name) is not None
    except (ImportError, ValueError):            # blocked in sys.modules (tests)
        return False


def available_models() -> List[str]:
    """Which engines look installed (checked without importing, because numba is slow to load)."""
    found = []
    if _installed("pyod") and _installed("numba"):
        found.append("pyod")
    if _installed("sklearn"):
        found.append("sklearn")
    found.append("zscore")
    return found


def pick_model(wanted: str = "auto"):
    """Returns (engine, reason a better engine is missing or None)."""
    found = available_models()
    if wanted == "auto":
        missing = [m for m in ("pyod", "sklearn") if m not in found]
        reason = ", ".join(f"{m} not installed" for m in missing) or None
        return found[0], reason
    if wanted not in MODELS:
        raise ValueError(f"--ids-model must be auto, {', '.join(MODELS)}")
    if wanted not in found:
        raise RuntimeError(f"--ids-model {wanted}: {wanted} is not installed "
                           "(pip install -r requirements-ids.txt)")
    return wanted, None


class Baseline:
    """Median and MAD of each feature: used by the z-score engine and for top_reason."""

    def __init__(self, rows: List[List[float]]):
        columns = list(zip(*rows))
        self.median = [statistics.median(c) for c in columns]
        self.mad = []
        for col, med in zip(columns, self.median):
            mad = statistics.median([abs(x - med) for x in col]) * 1.4826
            self.mad.append(max(mad, abs(med) * 0.05, 1e-3))     # never divide by zero

    def z(self, row: List[float]) -> List[float]:
        return [abs(x - m) / s for x, m, s in zip(row, self.median, self.mad)]

    def reason(self, row: List[float]) -> str:
        """The feature furthest from normal, in words: "packets/s 8x normal"."""
        zs = self.z(row)
        i = max(range(len(zs)), key=lambda k: zs[k])
        key, label, kind = FEATURES[i]
        value, normal = row[i], self.median[i]
        if kind == "share":
            return f"{label} {value * 100:.0f}% (normal {normal * 100:.0f}%)"
        if normal > 0:
            ratio = value / normal
            text = f"{ratio:.0f}x" if ratio >= 10 else f"{ratio:.1f}x"
            return f"{label} {text} normal"
        return f"{label} {value:.0f} (normal 0)"


class FittedModel:
    """One trained engine. score(row) returns a number from 0.0 to 1.0."""

    def __init__(self, engine: str, rows: List[List[float]]):
        self.engine = engine
        self.baseline = Baseline(rows)
        if engine == "pyod":
            import numpy as np
            from pyod.models.iforest import IForest
            self.model = IForest(n_estimators=50, contamination=0.05, random_state=42)
            self.model.fit(np.array(rows))
        elif engine == "sklearn":
            import numpy as np
            from sklearn.ensemble import IsolationForest
            self.model = IsolationForest(n_estimators=50, contamination=0.05, random_state=42)
            self.model.fit(np.array(rows))
            self.training = sorted(self._raw(r) for r in rows)
        else:
            self.training = sorted(self._raw(r) for r in rows)

    def _raw(self, row: List[float]) -> float:
        """Higher = more unusual."""
        if self.engine == "sklearn":
            import numpy as np
            return float(-self.model.score_samples(np.array([row]))[0])
        return max(self.baseline.z(row))

    def score(self, row: List[float]) -> float:
        if self.engine == "pyod":
            import numpy as np
            value = float(self.model.predict_proba(np.array([row]), method="linear")[0][1])
        else:
            raw = self._raw(row)
            below = sum(1 for t in self.training if t < raw)
            value = below / len(self.training)
            if raw > self.training[-1]:
                value = 1.0                                     # beyond everything seen while learning
        if math.isnan(value):
            return 0.0
        return round(min(1.0, max(0.0, value)), 3)


class AnomalyDetector:
    def __init__(self, model: str = "auto", warmup: int = 60, alarm_after: int = 3,
                 relearn_sec: float = 600, history: int = 300,
                 on_alarm: Optional[Callable[[dict], None]] = None):
        self.engine, self.reason = pick_model(model)
        self.warmup = max(5, int(warmup))
        self.alarm_after = alarm_after
        self.relearn_sec = relearn_sec
        self.on_alarm = on_alarm or (lambda alert: None)
        self.normal_rows: deque = deque(maxlen=history)
        self.executor = ThreadPoolExecutor(max_workers=1, thread_name_prefix="ids-anomaly")
        self.lock = threading.Lock()
        self.generation = 0
        self.pending = None
        self.reset()

    def reset(self) -> None:
        """Forget the baseline and learn again (source, filter, interval or capture changed)."""
        with self.lock:
            self.generation += 1                 # a fit that is still running is thrown away
            self.model: Optional[FittedModel] = None
            self.normal_rows.clear()
            self.streak = 0
            self.alarmed = False
            self.last_fit_ts: Optional[float] = None
            self.fitting = False
            self.last = {"anomaly_score": None, "is_anomaly": False, "top_reason": None}

    # ---- called once per interval (from the event loop: must be quick) ----
    def update(self, stats: dict, ts: float) -> dict:
        row = features_from_stats(stats)
        with self.lock:
            model = self.model
            if row is None:                      # no traffic: nothing to learn or score
                self.streak = 0
                self.alarmed = False
                self.last = {"anomaly_score": 0.0 if model else None, "is_anomaly": False,
                             "top_reason": None}
                return self.state()
            if model is None:
                if len(self.normal_rows) < self.warmup:
                    self.normal_rows.append(row)
                if len(self.normal_rows) >= self.warmup and not self.fitting:
                    self._fit_later(ts)
                return self.state()
        score = model.score(row)                 # quick: one row
        with self.lock:
            if model is not self.model:
                return self.state()              # reset while scoring
            unusual = score >= UNUSUAL
            self.streak = self.streak + 1 if unusual else 0
            if not unusual:
                self.normal_rows.append(row)     # only normal intervals are used to relearn
                self.alarmed = False
            is_anomaly = self.streak >= self.alarm_after
            reason = model.baseline.reason(row) if unusual else None
            self.last = {"anomaly_score": score, "is_anomaly": is_anomaly, "top_reason": reason}
            fire = is_anomaly and not self.alarmed
            if fire:
                self.alarmed = True              # one alert per unusual period
            if (not self.fitting and self.last_fit_ts is not None
                    and ts - self.last_fit_ts >= self.relearn_sec and len(self.normal_rows) >= self.warmup):
                self._fit_later(ts)
            state = self.state()
        if fire:
            self.on_alarm({
                "ts": ts, "layer": "anomaly", "severity": "medium", "rule": "traffic_anomaly",
                "description": f"Unusual traffic for {self.alarm_after} intervals in a row: {reason} "
                               f"(score {score:.2f})",
                "src": None, "dst": None, "sport": None, "dport": None, "proto": None})
        return state

    def _fit_later(self, ts: float) -> None:
        """Train on a worker thread. Caller holds the lock."""
        self.fitting = True
        rows = list(self.normal_rows)
        generation = self.generation
        self.pending = self.executor.submit(self._fit, rows, generation, ts)

    def _fit(self, rows, generation, ts) -> None:
        chain = list(MODELS[MODELS.index(self.engine):])   # e.g. numba broken: try the next engine
        model = None
        for engine in chain:
            try:
                model = FittedModel(engine, rows)
                break
            except Exception as error:
                with self.lock:
                    self.reason = f"{engine} failed: {str(error)[:120]}"
        if model is None:                        # cannot happen: zscore needs nothing
            with self.lock:
                self.fitting = False
            return
        with self.lock:
            self.engine = model.engine
        with self.lock:
            self.fitting = False
            if generation == self.generation:
                self.model = model
                self.last_fit_ts = ts

    def wait_for_fit(self, timeout: float = 60) -> None:
        """For tests: wait until a running fit has finished."""
        if self.pending is not None:
            self.pending.result(timeout=timeout)

    def state(self) -> dict:
        learned = self.model is not None
        return {
            "status": "active" if learned else "warming_up",
            "warmup_progress": self.warmup if learned else min(len(self.normal_rows), self.warmup),
            "warmup_target": self.warmup,
            "model": self.engine,
            **self.last,
        }

    def capability(self) -> dict:
        return {"engine": self.engine, "status": "active", "reason": self.reason}

    def close(self) -> None:
        self.executor.shutdown(wait=False, cancel_futures=True)
