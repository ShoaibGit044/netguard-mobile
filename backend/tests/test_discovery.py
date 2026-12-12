import time
from discovery import EndpointRegistry, is_local_ip, is_trackable
from models import PacketEvent


def ev(src, dst, src_mac=None, dst_mac=None, length=100):
    return PacketEvent(ts=time.time(), src=src, dst=dst, proto="TCP", length=length,
                       src_mac=src_mac, dst_mac=dst_mac)


def test_address_helpers():
    assert is_local_ip("192.168.1.9") and is_local_ip("10.0.0.4") and is_local_ip("172.16.5.5")
    assert not is_local_ip("8.8.8.8")
    assert not is_trackable("255.255.255.255") and not is_trackable("224.0.0.1")
    assert not is_trackable("127.0.0.1") and not is_trackable("not-an-ip")


def test_gateway_found_from_mac_votes():
    r = EndpointRegistry()
    # router (MAC ..01) announces itself from 192.168.1.254 (not the usual .1 address)
    r.observe(ev("192.168.1.254", "192.168.1.9", src_mac="aa:01", dst_mac="bb:09"))
    # a device sends to the internet: the Ethernet destination is the router
    for _ in range(3):
        r.observe(ev("192.168.1.9", "93.184.216.34", src_mac="bb:09", dst_mac="aa:01"))
    assert r.gateway_ip() == "192.168.1.254"


def test_gateway_fallback_without_macs():
    r = EndpointRegistry()
    r.observe(ev("192.168.1.9", "192.168.1.1", length=900))
    r.observe(ev("192.168.1.9", "192.168.1.50", length=100))
    assert r.gateway_ip() == "192.168.1.1"


def test_no_gateway_when_nothing_known():
    r = EndpointRegistry()
    r.observe(ev("192.168.1.9", "192.168.1.50"))
    assert r.gateway_ip() is None


def test_roles_and_totals():
    r = EndpointRegistry()
    r.observe(ev("192.168.1.9", "93.184.216.34", length=300))
    r.observe(ev("93.184.216.34", "192.168.1.9", length=700))
    assert r.get("93.184.216.34").total_bytes == 1000 and r.get("192.168.1.9").total_packets == 2
    assert r.role_of("93.184.216.34", None) == "remote"
    assert r.role_of("192.168.1.9", None) == "local"
    assert r.role_of("192.168.1.1", "192.168.1.1") == "gateway"


def test_registry_size_is_capped():
    r = EndpointRegistry(max_endpoints=10)
    for i in range(50):
        r.observe(ev("192.168.1.9", f"8.8.{i}.1"))
    assert len(r.endpoints) <= 10


def test_own_computer_is_labelled_this_computer():
    # 192.168.1.29 is the laptop running the backend; its Wi-Fi MAC is randomised
    r = EndpointRegistry(own_ips=["192.168.1.29"])
    r.observe(ev("192.168.1.29", "142.250.82.220", src_mac="5a:11:22:33:44:55", dst_mac="aa:01"))
    r.observe(ev("192.168.1.40", "142.250.82.220", src_mac="5a:66:77:88:99:00", dst_mac="aa:01"))
    me = r.device_info("192.168.1.29", "local")
    assert me["device_type"] == "computer" and me["name"].startswith("This computer")
    # another device with a private MAC is still guessed as a phone
    assert r.device_info("192.168.1.40", "local")["device_type"] == "phone"


def test_netinfo_lists_own_addresses():
    import netinfo
    own = netinfo.own_ip_addresses()
    assert isinstance(own, list)
    assert all(ip not in ("127.0.0.1", "::1") for ip in own)
