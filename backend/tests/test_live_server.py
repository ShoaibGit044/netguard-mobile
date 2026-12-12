"""Starts the real server (uvicorn) as a separate process and talks to it over a real socket."""
import asyncio, json, os, subprocess, sys, time
import pytest
import websockets
import urllib.request

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT = 8793


@pytest.fixture(scope="module")
def server():
    proc = subprocess.Popen([sys.executable, os.path.join(HERE, "main.py"), "--source", "simulate",
                             "--auth", "none", "--port", str(PORT)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for _ in range(50):
        try:
            urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=0.5); break
        except Exception:
            time.sleep(0.2)
    yield proc
    proc.terminate(); proc.wait(timeout=5)


def test_real_websocket_stream_and_interval(server):
    async def run():
        async with websockets.connect(f"ws://127.0.0.1:{PORT}/ws?token=x") as ws:
            hello = json.loads(await ws.recv())
            assert hello["type"] == "hello"
            snaps = []
            while len(snaps) < 3:
                m = json.loads(await asyncio.wait_for(ws.recv(), 4))
                if m["type"] == "snapshot": snaps.append(m)
            gaps = [snaps[i + 1]["timestamp"] - snaps[i]["timestamp"] for i in range(2)]
            assert all(0.7 < g < 1.5 for g in gaps), gaps          # about 1 s apart
            assert snaps[-1]["total_kbps"] > 0 and snaps[-1]["endpoints"]
            await ws.send(json.dumps({"action": "set_interval", "interval_sec": 0.5}))
            fast = []
            while len(fast) < 3:
                m = json.loads(await asyncio.wait_for(ws.recv(), 4))
                if m["type"] == "snapshot" and m["interval_sec"] == 0.5: fast.append(m)
            gaps = [fast[i + 1]["timestamp"] - fast[i]["timestamp"] for i in range(2)]
            assert all(0.3 < g < 0.8 for g in gaps), gaps          # now about 0.5 s apart
            # IDS: the hello names the engines, every snapshot has an ids object, get_alerts answers
            assert set(hello["ids_capabilities"]) >= {"enabled", "rules", "signature", "anomaly"}
            ids = fast[-1]["ids"]
            assert ids["enabled"] is True and ids["status"] in ("warming_up", "active")
            assert ids["warmup_target"] == 60 and isinstance(ids["new_alerts"], list)
            assert all(p["alert_ids"] == [] or p["alert_ids"] for p in fast[-1]["packets"])
            await ws.send(json.dumps({"action": "get_alerts"}))
            while True:
                m = json.loads(await asyncio.wait_for(ws.recv(), 4))
                if m["type"] == "alerts":
                    break
            assert isinstance(m["alerts"], list)
    asyncio.run(run())


def test_startup_error_is_readable_not_a_traceback():
    out = subprocess.run([sys.executable, os.path.join(HERE, "main.py"), "--source", "simulate",
                          "--auth", "google-auth"], capture_output=True, text=True, timeout=20)
    assert out.returncode == 1 and "ERROR:" in out.stdout and "Traceback" not in out.stderr
