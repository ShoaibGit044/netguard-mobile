"""Sends one snapshot per interval to every connected app, and handles set_interval."""
import asyncio
import json
import time
from typing import Callable, Optional, Set

from capture_filter import CaptureFilter
from config import MAX_INTERVAL_SEC, MIN_INTERVAL_SEC, PROTOCOL_VERSION
from snapshot import SnapshotBuilder


class StreamHub:
    def __init__(self, builder: SnapshotBuilder, source_name: Callable[[], str],
                 interval_sec: float = 1.0, switcher=None, ids=None, presence=None):
        self.builder = builder
        self.ids = ids                             # IdsEngine (ids/__init__.py), or None in old tests
        self.presence = presence                   # Presence (presence.py): Local network / Tunnel switches
        self.source_name = source_name
        self.switcher = switcher                   # None: the source cannot be switched
        self.clients: Set = set()
        self.interval_sec = self.check_interval(interval_sec)
        self._changed = asyncio.Event()
        self._task: Optional[asyncio.Task] = None
        self._attack_round = 0

    @staticmethod
    def check_interval(value) -> float:
        try:
            seconds = float(value)
        except (TypeError, ValueError):
            raise ValueError("interval_sec must be a number")
        if not (MIN_INTERVAL_SEC <= seconds <= MAX_INTERVAL_SEC):
            raise ValueError(f"interval_sec must be between {MIN_INTERVAL_SEC} and {MAX_INTERVAL_SEC}")
        return seconds

    def hello(self) -> dict:
        return {"type": "hello", "version": PROTOCOL_VERSION, "source": self.source_name(),
                "can_switch_source": self.switcher is not None,
                "interval_sec": self.interval_sec, "capture": self.builder.state(),
                **self.ids_capabilities(), **self.access_part()}

    def access_part(self) -> dict:
        return {"access": self.presence.state()} if self.presence is not None else {}

    async def set_access(self, message: dict) -> None:
        """The app's Local network / Tunnel switches. Every app hears the result through
        access_changed (the presence calls it after each change)."""
        if self.presence is None:
            raise ValueError("this backend has no access switches")
        for key, setter in (("local", self.presence.set_local), ("tunnel", self.presence.set_tunnel)):
            if key in message:
                if not isinstance(message[key], bool):
                    raise ValueError(f"{key} must be true or false")
                await asyncio.to_thread(setter, message[key])   # starting cloudflared / Firebase writes block

    async def access_changed(self, state: dict) -> None:
        await self.broadcast({"type": "access", **state})
        if not state.get("local_enabled"):
            from presence import is_loopback
            for websocket in list(self.clients):  # local network off: drop the apps that use it
                client = getattr(websocket, "client", None)
                if client is not None and not is_loopback(client.host):
                    self.clients.discard(websocket)
                    try:
                        await websocket.close(code=1008)
                    except Exception:
                        pass

    def ids_capabilities(self) -> dict:
        return {"ids_capabilities": self.ids.capabilities()} if self.ids is not None else {}

    def reset_ids_baseline(self) -> None:
        if self.ids is not None:
            self.ids.reset_baseline()

    def source_state(self, error: Optional[str] = None) -> dict:
        state = self.switcher.state() if self.switcher else {"source": self.source_name()}
        return {"type": "source", **state, "error": error, **self.ids_capabilities()}

    async def set_source(self, websocket, mode) -> None:
        """Switch between real and fake traffic (the app's toggle)."""
        if self.switcher is None:
            raise ValueError("this backend cannot switch its source")
        try:
            # starting scapy opens the network card, so keep it off the event loop
            changed = await asyncio.to_thread(self.switcher.switch, mode)
        except RuntimeError as error:              # e.g. no Npcap / no admin rights for real capture
            await websocket.send_json(self.source_state(error=str(error)))
            return
        if changed and self.ids is not None:
            self.ids.source_changed()              # new traffic: learn "normal" again
        await self.broadcast(self.source_state())  # every connected app shows the new mode

    async def simulate_attack(self, websocket, kind) -> None:
        """Send fake attack packets through the normal pipeline (IDS demo). Fake traffic only."""
        from capture.simulator import ATTACK_KINDS, Simulator
        if self.switcher is None or self.switcher.mode != "simulate":
            raise ValueError("simulate_attack works only in simulation mode (fake traffic)")
        if kind not in ATTACK_KINDS:
            raise ValueError(f"kind must be one of: {', '.join(ATTACK_KINDS)}")
        if not self.builder.enabled:
            raise ValueError("capture is off: switch it on first")
        events = Simulator(lambda ev: None).attack_events(kind, self._attack_round)
        self._attack_round += 1

        def feed():
            for event in events:
                self.builder.add_packet(event)       # same path as captured packets: the IDS sees them
        await asyncio.to_thread(feed)
        await websocket.send_json({"type": "attack_sent", "kind": kind, "packets": len(events),
                                   "simulated": True})

    async def set_interval(self, value) -> None:
        seconds = self.check_interval(value)
        if seconds != self.interval_sec:
            self.reset_ids_baseline()              # the app sends its interval on every connect: only a change counts
        self.interval_sec = seconds
        self._changed.set()                        # wake the timer so the change applies now
        await self.broadcast({"type": "interval", "interval_sec": self.interval_sec})

    async def set_capture(self, enabled) -> None:
        if not isinstance(enabled, bool):
            raise ValueError("enabled must be true or false")
        if enabled != self.builder.enabled:
            self.reset_ids_baseline()
        self.builder.set_enabled(enabled)
        await self.broadcast(self.capture_state())

    async def set_filter(self, message: dict) -> None:
        new_filter = CaptureFilter.from_message(message)
        if new_filter.to_dict() != self.builder.capture_filter.to_dict():
            self.reset_ids_baseline()              # other traffic is counted now
        self.builder.set_filter(new_filter)
        await self.broadcast(self.capture_state())

    def capture_state(self) -> dict:
        return {"type": "capture_state", **self.builder.state()}

    async def handle_message(self, websocket, text: str) -> None:
        """Handle one message sent by the app."""
        try:
            message = json.loads(text)
            action = message.get("action")
            if action == "set_interval":
                await self.set_interval(message.get("interval_sec"))
            elif action == "set_capture":
                await self.set_capture(message.get("enabled"))
            elif action == "set_filter":
                await self.set_filter(message)
            elif action == "set_source":
                await self.set_source(websocket, message.get("source"))
            elif action == "clear_filter":
                await self.set_filter({})
            elif action == "reset_ids_baseline":
                if self.ids is None:
                    raise ValueError("this backend has no IDS")
                self.reset_ids_baseline()
                await self.broadcast({"type": "ids_baseline_reset"})
            elif action == "get_alerts":
                alerts = self.ids.all_alerts() if self.ids is not None else []
                await websocket.send_json({"type": "alerts", "alerts": alerts})
            elif action == "simulate_attack":
                await self.simulate_attack(websocket, message.get("kind"))
            elif action == "set_access":
                await self.set_access(message)
            elif action == "get_access":
                if self.presence is None:
                    raise ValueError("this backend has no access switches")
                await websocket.send_json({"type": "access", **self.presence.state()})
            elif action == "ping":
                await websocket.send_json({"type": "pong"})
            else:
                await websocket.send_json({"type": "error", "message": f"unknown action: {action}"})
        except ValueError as error:                # also covers bad JSON
            await websocket.send_json({"type": "error", "message": str(error)})
        except AttributeError:
            await websocket.send_json({"type": "error", "message": "message must be a JSON object"})

    async def broadcast(self, message: dict) -> None:
        async def send(websocket):
            try:
                await asyncio.wait_for(websocket.send_json(message), timeout=2.0)
                return None
            except Exception:
                return websocket                    # dead or too slow
        if not self.clients:
            return
        results = await asyncio.gather(*[send(ws) for ws in list(self.clients)])
        for dead in results:
            if dead is not None:
                self.clients.discard(dead)

    async def run(self) -> None:
        window_start = time.monotonic()
        while True:
            remaining = self.interval_sec - (time.monotonic() - window_start)
            try:
                await asyncio.wait_for(self._changed.wait(), timeout=max(0.0, remaining))
                self._changed.clear()              # interval changed: recompute the wait
                continue
            except asyncio.TimeoutError:
                pass
            now = time.monotonic()
            snapshot = self.builder.build(now - window_start, self.interval_sec)
            window_start = now
            if self.ids is not None:
                # the anomaly score takes a few ms with PyOD / sklearn: keep it off the event loop
                snapshot["ids"] = await asyncio.to_thread(
                    self.ids.interval, dict(self.builder.last_window_stats), snapshot["timestamp"])
            await self.broadcast(snapshot)

    def start(self) -> None:
        self._task = asyncio.create_task(self.run())

    async def stop(self) -> None:
        if self._task:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
