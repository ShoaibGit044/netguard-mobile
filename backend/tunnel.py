"""Starts and stops a Cloudflare quick tunnel for this backend.

    cloudflared tunnel --url http://127.0.0.1:8765 --no-autoupdate

cloudflared prints an address like https://random-words.trycloudflare.com after a few
seconds, but the name only exists in DNS once it also prints "Registered tunnel connection"
(about 15 s later, measured on 2026-12-14). The address is passed on only then: a phone
that asks DNS too early gets "no such name" and keeps that answer cached for minutes. A quick tunnel needs no Cloudflare account, and its address changes every time
it starts, which is why the backend saves the current address in Firebase for the app.

The tunnel reaches the backend through 127.0.0.1, so it keeps working when the local
network switch is off.
"""
import os
import re
import shutil
import subprocess
import threading
from typing import Callable, Optional

URL_PATTERN = re.compile(r"https://[a-z0-9-]+\.trycloudflare\.com")
READY_TEXT = "Registered tunnel connection"


def find_cloudflared() -> Optional[str]:
    found = shutil.which("cloudflared")
    if found:
        return found
    for path in (r"C:\Program Files (x86)\cloudflared\cloudflared.exe",
                 r"C:\Program Files\cloudflared\cloudflared.exe"):
        if os.path.isfile(path):
            return path
    return None


INFO_LINE = re.compile(r"(?:^|\s)INF\s")    # cloudflared's plain information lines


def short_reason(line: str, limit: int = 160) -> str:
    """cloudflared's log line without the time and level in front, e.g.
    '2026-12-14T10:46:02Z ERR Error unmarshaling QuickTunnel response: ...' ->
    'Error unmarshaling QuickTunnel response: ...'."""
    parts = line.split(" ", 2)
    if len(parts) == 3 and parts[1] in ("ERR", "INF", "WRN", "DBG"):
        line = parts[2]
    return line[:limit]


class Tunnel:
    """One cloudflared process. on_change(url_or_None, error_or_None) is called from a
    background thread when the address is known, or when the tunnel stops or fails."""

    def __init__(self, port: int, on_change: Callable[[Optional[str], Optional[str]], None],
                 binary: Optional[str] = None, popen=subprocess.Popen, url_timeout: float = 45.0):
        self.port = port
        self.on_change = on_change
        self.binary = binary
        self.popen = popen
        self.url_timeout = url_timeout
        self.url: Optional[str] = None
        self.error: Optional[str] = None
        self._process = None
        self._lock = threading.Lock()

    @property
    def running(self) -> bool:
        return self._process is not None

    def start(self) -> None:
        with self._lock:
            if self._process is not None:
                return
            binary = self.binary or find_cloudflared()
            if not binary:
                self.error = ("cloudflared is not installed "
                              "(winget install --id Cloudflare.cloudflared)")
                self.on_change(None, self.error)
                return
            self.url = self.error = None
            # It shares the backend's terminal on purpose: closing that window or pressing
            # Ctrl+C stops cloudflared too, so no tunnel is left open by mistake.
            try:
                process = self.popen([binary, "tunnel", "--url", f"http://127.0.0.1:{self.port}",
                                      "--no-autoupdate"],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                                     stdin=subprocess.DEVNULL, text=True)
            except OSError as error:
                self.error = f"cloudflared could not start: {error}"
                self.on_change(None, self.error)
                return
            self._process = process
        threading.Thread(target=self._read_output, args=(process,), daemon=True).start()
        threading.Timer(self.url_timeout, self._check_url, args=(process,)).start()

    def _read_output(self, process) -> None:
        """cloudflared writes its log, with the address, to stderr."""
        found = None
        last_error = None
        for line in process.stderr:
            # every line that is not plain information, e.g. "ERR ..." or
            # "failed to request quick Tunnel: ... context deadline exceeded"
            if line.strip() and not INFO_LINE.search(line):
                last_error = line.strip()           # shown if cloudflared stops
            match = URL_PATTERN.search(line)
            if match and found is None:
                found = match.group(0)
            if found and READY_TEXT in line and self.url is None and self._process is process:
                self.url = found                     # now the name resolves
                self.on_change(self.url, None)
        process.wait()
        with self._lock:
            still_ours = self._process is process
            if still_ours:                          # it ended by itself, not by stop()
                self._process = None
        if still_ours:
            self.url = None
            self.error = f"cloudflared stopped (exit code {process.returncode})"
            if last_error:
                self.error += ": " + short_reason(last_error)
            self.on_change(None, self.error)

    def _check_url(self, process) -> None:
        if self._process is process and self.url is None:
            self.stop()
            self.error = "cloudflared gave no address in time (is the internet reachable?)"
            self.on_change(None, self.error)

    def stop(self) -> None:
        with self._lock:
            process, self._process = self._process, None
        had_url = self.url is not None
        self.url = None
        if process is None:
            return
        process.terminate()
        try:
            process.wait(timeout=5)
        except Exception:
            process.kill()
        if had_url:
            self.on_change(None, None)
