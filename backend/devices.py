"""Best-guess device type for the topology map.

Nothing here is certain. A packet header only gives an IP and a MAC address, so the
type is a hint (the app lets the user change it by hand). Rules, strongest first:
  0. an address of the computer running the backend is "This computer"
  1. the gateway is a router
  2. a few well-known public DNS addresses
  3. a MAC address prefix from a virtual machine, a Raspberry Pi or an ESP IoT chip
  4. a "private" (randomised) MAC address: modern phones do this by default
  5. any other local address: unknown device; any public address: internet server
"""
from typing import Optional, Tuple

# exact addresses everyone knows
KNOWN_SERVICES = {
    "8.8.8.8": "Google DNS", "8.8.4.4": "Google DNS",
    "1.1.1.1": "Cloudflare DNS", "1.0.0.1": "Cloudflare DNS",
    "9.9.9.9": "Quad9 DNS", "208.67.222.222": "OpenDNS",
}

# first three bytes of the MAC address -> (device type, label)
MAC_PREFIXES = {
    "00:0c:29": ("virtual", "VMware virtual machine"),
    "00:50:56": ("virtual", "VMware virtual machine"),
    "08:00:27": ("virtual", "VirtualBox virtual machine"),
    "00:15:5d": ("virtual", "Hyper-V virtual machine"),
    "b8:27:eb": ("raspberry-pi", "Raspberry Pi"),
    "dc:a6:32": ("raspberry-pi", "Raspberry Pi"),
    "e4:5f:01": ("raspberry-pi", "Raspberry Pi"),
    "24:0a:c4": ("iot", "ESP32 / ESP8266 board"),
    "30:ae:a4": ("iot", "ESP32 / ESP8266 board"),
    "24:6f:28": ("iot", "ESP32 / ESP8266 board"),
    "a4:cf:12": ("iot", "ESP32 / ESP8266 board"),
}

DEVICE_TYPES = ["router", "phone", "computer", "tv", "printer", "iot",
                "virtual", "raspberry-pi", "dns", "server", "device"]


def is_private_mac(mac: str) -> bool:
    """True if the 'locally administered' bit is set (randomised / private address)."""
    try:
        return bool(int(mac.split(":")[0], 16) & 0x02)
    except (ValueError, IndexError):
        return False


def guess_device(ip: str, role: str, mac: Optional[str], is_self: bool = False) -> Tuple[str, str]:
    """Return (device_type, label). The label may be empty."""
    if is_self:
        return "computer", "This computer (runs NetGuard)"
    if role == "gateway":
        return "router", "Router / gateway"
    if ip in KNOWN_SERVICES:
        return "dns", KNOWN_SERVICES[ip]
    if role == "remote":
        return "server", ""
    if mac:
        prefix = mac.lower()[:8]
        if prefix in MAC_PREFIXES:
            return MAC_PREFIXES[prefix]
        if is_private_mac(mac):
            return "phone", "Phone or tablet (private MAC address)"
    return "device", ""
