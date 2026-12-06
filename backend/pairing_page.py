"""The page the laptop shows at /pair: a QR code the phone scans (setup 2)."""
import html

PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>NetGuard pairing</title>
<style>
 body{{margin:0;font-family:system-ui,Segoe UI,Roboto,sans-serif;background:#0e1621;color:#e6edf3;
      display:flex;min-height:100vh;align-items:center;justify-content:center;padding:16px}}
 .card{{background:#16202d;border-radius:16px;padding:28px;max-width:420px;text-align:center}}
 h1{{font-size:20px;margin:0 0 4px}} p{{color:#9fb0c3;font-size:14px;line-height:1.5}}
 .qr{{background:#fff;border-radius:12px;padding:12px;display:inline-block;margin:12px 0}}
 code{{background:#0e1621;padding:2px 6px;border-radius:6px;color:#4fc3f7}}
 .warn{{color:#ffb74d}}
</style></head><body><div class="card">
<h1>Pair NetGuard with this computer</h1>
<p>In the app: <b>Setup &rarr; Laptop over Wi-Fi &rarr; Scan QR</b>.</p>
<div class="qr">{qr}</div>
<p>Sensor <b>{name}</b><br>Address <code>{address}</code></p>
{extra}
<p>The phone must be on the same Wi-Fi (or on this computer's hotspot), and the firewall must allow TCP port {port}.</p>
</div></body></html>"""


def render(qr_svg: str, name: str, hosts, port: int, local_only: bool) -> str:
    address = f"{hosts[0]}:{port}" if hosts else f"?:{port}"
    extra = ""
    if len(hosts) > 1:
        extra += "<p>Other addresses: " + ", ".join(f"<code>{html.escape(h)}:{port}</code>" for h in hosts[1:]) + "</p>"
    if local_only:
        extra += ('<p class="warn">This backend was started for this device only (--host 127.0.0.1), '
                  'so a phone cannot connect. Start it with --host 0.0.0.0 for setup 2.</p>')
    if not hosts:
        extra += '<p class="warn">No Wi-Fi or LAN address found. Connect this computer to a network.</p>'
    return PAGE.format(qr=qr_svg, name=html.escape(name), address=html.escape(address),
                       extra=extra, port=port)
