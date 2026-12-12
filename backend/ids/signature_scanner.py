"""IDS layer 2: look for known attack text in packet payloads (signatures).

Engines, the first one that can be imported wins:
  yara-x       pip install yara-x        (fast, has a Python 3.14 wheel)
  yara         pip install yara-python   (the classic YARA; on Termux: pkg install yara)
  built-in     Python's re module        (always there)

The built-in rules live in rules/default_signatures.json. With a YARA engine they
are turned into YARA rules; without one they are run with `re`, so the same rules
work everywhere. Extra .yar / .yara files in --rules-dir are loaded only with a
YARA engine. A broken rule file is reported in /health and skipped.

Limits, so a busy network cannot freeze the backend:
  * the capture thread only puts the packet in a small queue (never waits);
    when the queue is full the packet is dropped and counted
  * at most `max_per_sec` payloads are scanned per second, the rest is counted
  * one scan has a time limit (see scan()); slow scans are counted
  * one worker thread does all the scanning

An alert names the rule, never the matched bytes (the Basic Auth rule would
otherwise show the password). Only cleartext traffic can be read: HTTPS is
encrypted, so it is covered by layers 1 and 3 instead.
"""
import json
import os
import queue
import re
import threading
import time
from typing import Callable, Dict, List, Optional

BACKEND_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_RULES_DIR = os.path.join(BACKEND_DIR, "rules")
DEFAULT_SIGNATURES = os.path.join(DEFAULT_RULES_DIR, "default_signatures.json")
SEVERITIES = ("info", "low", "medium", "high")
YARA_TIMEOUT_SEC = 1        # the smallest time limit both YARA engines accept


def load_default_signatures(path: str = DEFAULT_SIGNATURES) -> List[dict]:
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)["signatures"]


def pick_engine(wanted: str = "auto"):
    """Returns (engine name, module or None, reason why a better engine is missing)."""
    reasons = []
    if wanted in ("auto", "yara-x"):
        try:
            import yara_x
            return "yara-x", yara_x, None
        except Exception:
            reasons.append("yara-x not installed")
    if wanted in ("auto", "yara"):
        try:
            import yara
            return "yara", yara, None
        except Exception:
            reasons.append("yara-python not installed")
    return "builtin", None, ", ".join(reasons) or None


def _yara_text(text: str) -> str:
    return text.replace("\\", "\\\\").replace('"', '\\"')


def signatures_to_yara(signatures: List[dict]) -> str:
    """Write the JSON signatures as YARA rules (used when a YARA engine is installed)."""
    rules = []
    for sig in signatures:
        strings = []
        for i, pattern in enumerate(sig["patterns"]):
            if "regex" in pattern:
                regex = pattern["regex"].replace("/", "\\/")
                strings.append(f"    $r{i} = /{regex}/ nocase")
            else:
                data = "".join(pattern["hex_parts"])
                spaced = " ".join(data[j:j + 2] for j in range(0, len(data), 2))
                strings.append(f"    $h{i} = {{ {spaced} }}")
        tags = " ".join(sig.get("tags", []))
        rules.append(
            f"rule {sig['name']}{' : ' + tags if tags else ''} {{\n"
            f"  meta:\n    severity = \"{sig['severity']}\"\n"
            f"    description = \"{_yara_text(sig['description'])}\"\n"
            f"  strings:\n" + "\n".join(strings) + "\n  condition:\n    any of them\n}\n")
    return "\n".join(rules)


class BuiltinRules:
    """The JSON signatures run with Python's re module."""

    def __init__(self, signatures: List[dict]):
        self.rules = []
        for sig in signatures:
            regexes, needles = [], []
            for pattern in sig["patterns"]:
                if "regex" in pattern:
                    regexes.append(re.compile(pattern["regex"].encode(), re.IGNORECASE))
                else:
                    needles.append(bytes.fromhex("".join(pattern["hex_parts"])))
            self.rules.append((sig, regexes, needles))

    def scan(self, payload: bytes, deadline: float) -> (List[dict], bool):
        """Returns (matches, timed_out). Stops between rules once the deadline is passed."""
        found = []
        for sig, regexes, needles in self.rules:
            if time.perf_counter() > deadline:
                return found, True
            if any(n in payload for n in needles) or any(r.search(payload) for r in regexes):
                found.append({"rule": sig["name"], "severity": sig["severity"],
                              "description": sig["description"], "tags": list(sig.get("tags", []))})
        return found, False


class SignatureScanner:
    def __init__(self, rules_dir: Optional[str] = None, engine: str = "auto",
                 on_alert: Optional[Callable[[dict, object], None]] = None,
                 max_per_sec: int = 200, queue_size: int = 200, timeout_ms: float = 50,
                 cooldown_sec: float = 60, clock: Callable[[], float] = time.monotonic):
        self.rules_dir = rules_dir or DEFAULT_RULES_DIR
        self.on_alert = on_alert or (lambda alert, event: None)
        self.max_per_sec = max_per_sec
        self.timeout_ms = timeout_ms
        self.cooldown_sec = cooldown_sec
        self.clock = clock
        self.queue: "queue.Queue" = queue.Queue(maxsize=queue_size)
        self.stop_flag = threading.Event()
        self.thread: Optional[threading.Thread] = None
        self.lock = threading.Lock()
        self.rule_errors: List[dict] = []         # broken user rule files, shown in /health
        self.user_rule_files = 0
        self.engine, self.module, self.reason = pick_engine(engine)
        self.signatures = load_default_signatures()
        self._build_rules()
        self.reset_counters()

    # ---- rules ----
    def _user_rule_files(self) -> List[str]:
        if not os.path.isdir(self.rules_dir):
            return []
        return sorted(os.path.join(self.rules_dir, name) for name in os.listdir(self.rules_dir)
                      if name.lower().endswith((".yar", ".yara")))

    def _build_rules(self) -> None:
        files = self._user_rule_files()
        if self.engine == "builtin":
            self.builtin = BuiltinRules(self.signatures)
            if files:
                self.rule_errors.append({"file": "", "error": f"{len(files)} .yar file(s) ignored: "
                                         "user rules need yara-x or yara-python"})
            return
        default_source = signatures_to_yara(self.signatures)
        good: Dict[str, str] = {}
        for path in files:
            try:
                with open(path, encoding="utf-8", errors="replace") as handle:
                    source = handle.read()
                self._compile({"default": default_source, "user": source})   # check alone first
                good[os.path.basename(path)] = source
            except Exception as error:
                self.rule_errors.append({"file": os.path.basename(path), "error": str(error)[:300]})
        self.user_rule_files = len(good)
        sources = {"default": default_source}
        sources.update({f"user_{i}": src for i, src in enumerate(good.values())})
        self.compiled = self._compile(sources)
        self._local = threading.local()     # a yara-x Scanner may only be used by the thread that made it

    def _yara_x_scanner(self):
        scanner = getattr(self._local, "scanner", None)
        if scanner is None:
            scanner = self._local.scanner = self.module.Scanner(self.compiled)
            scanner.set_timeout(YARA_TIMEOUT_SEC)
        return scanner

    def _compile(self, sources: Dict[str, str]):
        """One namespace per file, so two files may use the same rule name."""
        if self.engine == "yara-x":
            compiler = self.module.Compiler()
            for namespace, source in sources.items():
                compiler.new_namespace(namespace)
                compiler.add_source(source)
            return compiler.build()
        return self.module.compile(sources=sources)

    # ---- scanning ----
    def scan(self, payload: bytes) -> List[dict]:
        """Scan one payload now (the worker thread calls this). Returns the matching rules."""
        if not payload:
            return []
        start = time.perf_counter()
        timed_out = False
        if self.engine == "builtin":
            found, timed_out = self.builtin.scan(payload, start + self.timeout_ms / 1000)
        else:
            try:
                found = self._scan_yara(payload)
            except Exception:                       # a YARA time-out or scan error
                found, timed_out = [], True
        elapsed_ms = (time.perf_counter() - start) * 1000
        with self.lock:
            self.scanned += 1
            if timed_out or elapsed_ms > self.timeout_ms:
                self.slow_scans += 1
        return found

    def _scan_yara(self, payload: bytes) -> List[dict]:
        found = []
        if self.engine == "yara-x":
            for match in self._yara_x_scanner().scan(payload).matching_rules:
                found.append(self._from_yara(match.identifier, dict(match.metadata), list(match.tags)))
        else:
            for match in self.compiled.match(data=payload, timeout=YARA_TIMEOUT_SEC):
                found.append(self._from_yara(match.rule, dict(match.meta), list(match.tags)))
        return found

    @staticmethod
    def _from_yara(name: str, meta: dict, tags: List[str]) -> dict:
        severity = str(meta.get("severity", "medium")).lower()
        return {"rule": name, "severity": severity if severity in SEVERITIES else "medium",
                "description": str(meta.get("description") or f"YARA rule {name} matched"),
                "tags": tags}

    # ---- called from the capture thread: must never wait ----
    def submit(self, event) -> bool:
        payload = getattr(event, "payload", None)
        if not payload:
            return False                            # nothing to read (most packets, and all HTTPS headers)
        with self.lock:
            second = int(self.clock())
            if second != self._second:
                self._second, self._this_second = second, 0
            if self._this_second >= self.max_per_sec:
                self.skipped_rate += 1
                return False
            self._this_second += 1
        try:
            self.queue.put_nowait(event)
            return True
        except queue.Full:
            with self.lock:
                self.dropped_queue += 1
            return False

    def _run(self) -> None:
        while not self.stop_flag.is_set():
            try:
                event = self.queue.get(timeout=0.5)
            except queue.Empty:
                continue
            self.process(event)

    def process(self, event) -> List[dict]:
        """Scan one queued packet and report each new alert (also used by the tests)."""
        alerts = []
        for match in self.scan(event.payload):
            key = (match["rule"], event.src, event.dst)
            with self.lock:
                last = self._cooldown.get(key)
                if last is not None and event.ts - last < self.cooldown_sec:
                    continue                        # the same attack again: one alert is enough
                self._cooldown[key] = event.ts
                if len(self._cooldown) > 2000:
                    self._cooldown.pop(next(iter(self._cooldown)))
            alert = {"ts": event.ts, "layer": "signature", "severity": match["severity"],
                     "rule": match["rule"], "description": match["description"],
                     "src": event.src, "dst": event.dst, "sport": event.sport,
                     "dport": event.dport, "proto": event.proto}
            alerts.append(alert)
            self.on_alert(alert, event)
        return alerts

    # ---- life cycle and numbers for /health ----
    def start(self) -> None:
        if self.thread is None:
            self.stop_flag.clear()
            self.thread = threading.Thread(target=self._run, daemon=True, name="ids-signatures")
            self.thread.start()

    def stop(self) -> None:
        self.stop_flag.set()
        self.thread = None

    def reset_counters(self) -> None:
        with self.lock:
            self.scanned = self.skipped_rate = self.dropped_queue = self.slow_scans = 0
            self._second, self._this_second = None, 0
            self._cooldown: Dict[tuple, float] = {}

    def stats(self) -> dict:
        with self.lock:
            return {"scanned": self.scanned, "skipped_rate_limit": self.skipped_rate,
                    "dropped_queue_full": self.dropped_queue, "slow_scans": self.slow_scans,
                    "queued": self.queue.qsize()}

    def capability(self) -> dict:
        return {"engine": self.engine, "status": "active", "reason": self.reason,
                "default_rules": len(self.signatures), "user_rule_files": self.user_rule_files,
                "rule_errors": list(self.rule_errors),
                "note": "only cleartext traffic (HTTP, DNS, FTP, Telnet) can be read, not HTTPS"}
