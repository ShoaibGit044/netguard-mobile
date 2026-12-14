"""Finds this computer's own network addresses, for the pairing QR code.

The phone needs the laptop's Wi-Fi IPv4 address (setup 2). Instead of asking the
user to run ipconfig, the backend works it out and puts it in a QR code.
"""
import ipaddress
import socket
from typing import List, Optional
from urllib.parse import quote, urlencode

# Network cards that only exist inside this computer (virtual machines, WSL, Docker).
# A phone can never reach their addresses, e.g. VirtualBox's 192.168.56.1.
# Not "virtual" on its own: Windows' hotspot runs on the "Wi-Fi Direct Virtual Adapter".
VIRTUAL_CARD_WORDS = ("virtualbox", "vmware", "host-only", "hyper-v", "vethernet", "wsl", "docker")

PAIRING_SCHEME = "netguard://pair"
PAIRING_VERSION = 1


def _usable(ip: str) -> bool:
    """A private IPv4 address another device on the network could reach."""
    try:
        address = ipaddress.IPv4Address(ip)
    except ValueError:
        return False
    return address.is_private and not address.is_loopback and not address.is_link_local


def primary_ipv4() -> Optional[str]:
    """The address of the network card that leads to the internet (the default route).

    Connecting a UDP socket sends no packet; it only asks the system which card
    it would use.
    """
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect(("8.8.8.8", 80))
        ip = sock.getsockname()[0]
        return ip if _usable(ip) else None
    except OSError:
        return None
    finally:
        sock.close()


def virtual_card_ips(table=None) -> set:
    """Addresses of the virtual machine cards (see VIRTUAL_CARD_WORDS)."""
    rows = interface_table() if table is None else table
    found = set()
    for row in rows:
        text = f"{row.get('name', '')} {row.get('description', '')}".lower()
        if row.get("ip") and any(word in text for word in VIRTUAL_CARD_WORDS):
            found.add(row["ip"])
    return found


def lan_ipv4_addresses(virtual=None) -> List[str]:
    """Every IPv4 address of this computer that a phone could reach, the default-route
    one first. Virtual machine cards are left out (the default-route card never is)."""
    found: List[str] = []
    first = primary_ipv4()
    if first:
        found.append(first)
    skip = virtual_card_ips() if virtual is None else virtual
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if _usable(ip) and ip not in found and ip not in skip:
                found.append(ip)
    except OSError:
        pass
    return found


def prefix_length(ip: str, routes=None) -> int:
    """The subnet size of one of this computer's addresses, e.g. 16 for 255.255.0.0.

    Read from scapy's copy of the routing table: the route that leads straight to the
    address's own network (no gateway). Falls back to 24, the most common home size.
    """
    if routes is None:
        try:
            from scapy.all import conf  # noqa: WPS433 (slow to load, only needed here)
            routes = conf.route.routes
        except Exception:
            routes = []
    target = int(ipaddress.IPv4Address(ip))
    best = None
    for net, mask, gateway, _iface, address, _metric in routes:
        if address != ip or gateway not in ("0.0.0.0", "") or mask in (0, 0xFFFFFFFF):
            continue
        if target & mask != net & mask:
            continue
        bits = bin(mask).count("1")
        if bits < 32 and (best is None or bits > best):   # the most specific real network
            best = bits
    return best if best is not None else 24


def lan_networks(hosts: List[str], routes=None) -> List[dict]:
    """[{"ip": "10.120.11.90", "prefix": 16}, ...] for the backend's Firebase record,
    so the app can see whether it is on the same network before it tries the address."""
    return [{"ip": ip, "prefix": prefix_length(ip, routes)} for ip in hosts]


def own_ip_addresses() -> List[str]:
    """Every IP address (IPv4 and IPv6) of this computer, so the topology map can
    mark the computer that runs the backend as "This computer"."""
    found: List[str] = list(lan_ipv4_addresses())
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None):
            ip = str(info[4][0]).split("%")[0]
            if ip not in found and not ipaddress.ip_address(ip).is_loopback:
                found.append(ip)
    except OSError:
        pass
    return found


def device_name() -> str:
    return socket.gethostname() or "NetGuard sensor"


def pairing_payload(hosts: List[str], port: int, name: str) -> str:
    """The text inside the QR code, for example
    netguard://pair?v=1&h=192.168.0.104&p=8765&n=LAPTOP&alt=192.168.137.1
    The app tries h first, then each alt address."""
    if not hosts:
        raise ValueError("no address to pair with")
    query = {"v": PAIRING_VERSION, "h": hosts[0], "p": port, "n": name}
    if len(hosts) > 1:
        query["alt"] = ",".join(hosts[1:])
    return PAIRING_SCHEME + "?" + urlencode(query, quote_via=quote)


def interface_table() -> List[dict]:
    """Network cards scapy can capture on (for --list-ifaces). Empty if scapy is missing."""
    try:
        from scapy.all import conf  # noqa: WPS433 (imported late: scapy is slow to load)
    except Exception:
        return []
    rows = []
    for iface in conf.ifaces.values():
        rows.append({
            "name": str(getattr(iface, "name", "")),
            "description": str(getattr(iface, "description", "")),
            "ip": str(getattr(iface, "ip", "") or ""),
            "default": iface == conf.iface,
        })
    return rows
