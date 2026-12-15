"""Pairing QR (setup 2), address detection and the web app hosting (setup 3)."""
from urllib.parse import parse_qs, urlparse

import pytest
from fastapi.testclient import TestClient

import netinfo
from config import Config
from main import create_app, parse_args
from tests.test_api import FakeVerifier


def test_pairing_payload_has_version_host_port_name_and_alternatives():
    text = netinfo.pairing_payload(["192.168.0.104", "192.168.137.1"], 8765, "SHOAIB PC")
    url = urlparse(text)
    q = parse_qs(url.query)
    assert url.scheme == "netguard" and url.netloc == "pair"
    assert q["v"] == ["1"] and q["h"] == ["192.168.0.104"] and q["p"] == ["8765"]
    assert q["n"] == ["SHOAIB PC"] and q["alt"] == ["192.168.137.1"]
    assert "alt" not in netinfo.pairing_payload(["10.0.0.5"], 9000, "x")


def test_pairing_payload_needs_an_address():
    with pytest.raises(ValueError):
        netinfo.pairing_payload([], 8765, "x")


@pytest.mark.parametrize("ip,ok", [
    ("192.168.0.104", True), ("10.1.2.3", True), ("172.20.0.9", True),
    ("127.0.0.1", False), ("169.254.3.4", False), ("8.8.8.8", False), ("not-an-ip", False),
])
def test_only_private_lan_addresses_are_offered(ip, ok):
    assert netinfo._usable(ip) is ok


def test_lan_addresses_put_the_default_route_first(monkeypatch):
    monkeypatch.setattr(netinfo, "primary_ipv4", lambda: "192.168.0.104")
    monkeypatch.setattr(netinfo.socket, "getaddrinfo",
                        lambda *a: [(0, 0, 0, "", ("192.168.137.1", 0)), (0, 0, 0, "", ("192.168.0.104", 0)),
                                    (0, 0, 0, "", ("127.0.0.1", 0))])
    assert netinfo.lan_ipv4_addresses(virtual=set()) == ["192.168.0.104", "192.168.137.1"]


def test_virtual_machine_cards_are_left_out(monkeypatch):
    # found on a real laptop: VirtualBox's 192.168.56.1 was offered to the phone, which can
    # never reach it. The hotspot card (Wi-Fi Direct *Virtual* Adapter) must stay.
    table = [
        {"name": "Wi-Fi", "description": "Intel(R) Wi-Fi 6 AX200 160MHz", "ip": "192.168.1.6"},
        {"name": "Ethernet 3", "description": "VirtualBox Host-Only Ethernet Adapter", "ip": "192.168.56.1"},
        {"name": "vEthernet (WSL)", "description": "Hyper-V Virtual Ethernet Adapter", "ip": "172.25.80.1"},
        {"name": "Local Area Connection* 2", "description": "Microsoft Wi-Fi Direct Virtual Adapter #2",
         "ip": "192.168.137.1"},
    ]
    assert netinfo.virtual_card_ips(table) == {"192.168.56.1", "172.25.80.1"}
    monkeypatch.setattr(netinfo, "primary_ipv4", lambda: "192.168.1.6")
    monkeypatch.setattr(netinfo, "interface_table", lambda: table)
    monkeypatch.setattr(netinfo.socket, "getaddrinfo",
                        lambda *a: [(0, 0, 0, "", (row["ip"], 0)) for row in table])
    assert netinfo.lan_ipv4_addresses() == ["192.168.1.6", "192.168.137.1"]


def _client(**config):
    app = create_app(Config(source="simulate", interval_sec=0.5, **config), FakeVerifier())
    return TestClient(app)


def test_pair_json_lists_lan_addresses_without_a_token(monkeypatch):
    monkeypatch.setattr(netinfo, "lan_ipv4_addresses", lambda: ["192.168.0.104"])
    with _client(host="0.0.0.0") as client:
        data = client.get("/pair.json").json()
    assert data["hosts"] == ["192.168.0.104"] and data["port"] == 8765
    assert data["payload"].startswith("netguard://pair?v=1&h=192.168.0.104&p=8765")


def test_pair_page_shows_a_qr_code(monkeypatch):
    monkeypatch.setattr(netinfo, "lan_ipv4_addresses", lambda: ["192.168.0.104"])
    with _client(host="0.0.0.0") as client:
        page = client.get("/pair")
    assert page.status_code == 200 and "<svg" in page.text and "192.168.0.104:8765" in page.text


def test_local_only_backend_pairs_with_this_device_and_warns():
    with _client(host="127.0.0.1") as client:
        assert client.get("/pair.json").json()["hosts"] == ["127.0.0.1"]
        assert "this device only" in client.get("/pair").text


def test_web_dir_serves_the_app_but_keeps_the_api(tmp_path):
    (tmp_path / "index.html").write_text("<html>NetGuard web</html>")
    with _client(host="127.0.0.1", web_dir=str(tmp_path)) as client:
        assert "NetGuard web" in client.get("/").text
        assert client.get("/health?token=good-token").json()["status"] == "ok"
        assert client.get("/pair.json").status_code == 200


def test_web_dir_without_a_build_is_a_clear_error(tmp_path):
    with pytest.raises(RuntimeError, match="flutter build web"):
        create_app(Config(source="simulate", web_dir=str(tmp_path)), FakeVerifier())


def test_new_command_line_flags():
    cfg = parse_args(["--web-dir", "web", "--no-qr", "--list-ifaces", "--project-id", "p1"])
    assert cfg.web_dir == "web" and cfg.show_qr is False and cfg.list_ifaces is True and cfg.project_id == "p1"
    assert parse_args([]).show_qr is True


def test_project_id_can_come_from_the_environment(monkeypatch):
    monkeypatch.setenv("NETGUARD_PROJECT_ID", "netguard-a991d")
    assert parse_args([]).project_id == "netguard-a991d"


def test_a_second_backend_on_the_same_port_is_refused(capsys):
    # found on the laptop: the browser backend started on 127.0.0.1:8765 while the Wi-Fi
    # backend already listened on 0.0.0.0:8765 (Windows allows that)
    import socket
    import main as main_module
    with socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.listen()
        port = server.getsockname()[1]
        assert main_module.port_in_use(port)
        with pytest.raises(SystemExit):
            main_module.main(["--port", str(port), "--source", "simulate", "--auth", "none"])
    assert "already in use" in capsys.readouterr().out
    assert not main_module.port_in_use(port)
