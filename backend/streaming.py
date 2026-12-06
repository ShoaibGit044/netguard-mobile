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
                 interval_sec: float = 1.0):
        self.builder = builder
        self.source_name = source_name
        self.clients: Set = set()
        self.interval_sec = self.check_interval(interval_sec)
        self._changed = asyncio.Event()
        self._task: Optional[asyncio.Task] = None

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
                "interval_sec": self.interval_sec, "capture": self.builder.state()}

    async def set_interval(self, value) -> None:
        self.interval_sec = self.check_interval(value)
        self._changed.set()                        # wake the timer so the change applies now
        await self.broadcast({"type": "interval", "interval_sec": self.interval_sec})

    async def set_capture(self, enabled) -> None:
        if not isinstance(enabled, bool):
            raise ValueError("enabled must be true or false")
        self.builder.set_enabled(enabled)
        await self.broadcast(self.capture_state())

    async def set_filter(self, message: dict) -> None:
        self.builder.set_filter(CaptureFilter.from_message(message))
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
            elif action == "clear_filter":
                await self.set_filter({})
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
