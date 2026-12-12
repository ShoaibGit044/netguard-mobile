"""Switches between real and fake traffic while the server runs (the app's toggle).

Two modes:
  real      packets from the network card (scapy, or /proc/net without root)
  simulate  made-up traffic for tests (simulator.py)

On a switch the old source is stopped, the old numbers are cleared (they belong
to the other mode) and the new source starts. Each source gets callbacks with a
generation number, so a late packet from the stopped source is thrown away and
never mixes with the new data.
"""
import threading
from typing import Callable, Iterable, Optional

MODES = ("real", "simulate")


def mode_of(capture) -> str:
    return "simulate" if getattr(capture, "name", "") == "simulate" else "real"


class SourceSwitcher:
    def __init__(self, builder, factory: Callable, own_ips: Iterable[str] = (),
                 capture=None, mode: Optional[str] = None):
        """factory(mode, on_packet, on_bytes) returns a new, not yet started source,
        or raises RuntimeError when that mode cannot work on this computer.
        Pass capture to use a source that is already wired to the builder (tests)."""
        self.builder = builder
        self.factory = factory
        self.own_ips = list(own_ips)
        self.lock = threading.Lock()
        self.generation = 0
        if capture is None:
            capture = factory(mode or "real", *self._callbacks(0))
        self.capture = capture
        self._apply_own_ips()

    # ---- what the rest of the backend reads ----
    @property
    def name(self) -> str:
        return self.capture.name

    @property
    def mode(self) -> str:
        return mode_of(self.capture)

    @property
    def error(self) -> Optional[str]:
        return getattr(self.capture, "error", None)

    @property
    def iface_label(self) -> Optional[str]:
        return getattr(self.capture, "iface_label", None)

    def state(self) -> dict:
        return {"source": self.name, "mode": self.mode, "capture_error": self.error}

    # ---- start / stop / switch ----
    def start(self) -> None:
        self.capture.start()

    def stop(self) -> None:
        self.capture.stop()

    def switch(self, mode: str) -> bool:
        """Change to 'real' or 'simulate'. Returns False if it was already in that mode.
        Raises ValueError for an unknown mode and RuntimeError when the mode cannot run;
        the old source then keeps running."""
        if mode not in MODES:
            raise ValueError("source must be 'real' or 'simulate'")
        with self.lock:
            if mode == self.mode:
                return False
            new_generation = self.generation + 1
            new_capture = self.factory(mode, *self._callbacks(new_generation))
            old_capture = self.capture
            self.generation = new_generation       # from now on the old source is ignored
            old_capture.stop()
            self.capture = new_capture
            self.builder.clear()
            self._apply_own_ips()
            new_capture.start()
            return True

    def _apply_own_ips(self) -> None:
        # fake traffic invents its own addresses, so "This computer" is only marked for real traffic
        self.builder.registry.reset(self.own_ips if self.mode == "real" else ())

    def _callbacks(self, generation: int):
        def on_packet(event) -> None:
            if generation == self.generation:
                self.builder.add_packet(event)

        def on_bytes(nbytes: int) -> None:
            if generation == self.generation:
                self.builder.add_bytes_only(nbytes)

        return on_packet, on_bytes
