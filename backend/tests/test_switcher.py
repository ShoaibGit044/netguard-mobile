"""The real/fake traffic toggle: capture/switcher.py."""
import time

import pytest

from capture.switcher import SourceSwitcher
from discovery import EndpointRegistry
from models import PacketEvent
from snapshot import SnapshotBuilder


class FakeSource:
    def __init__(self, name, on_packet, on_bytes):
        self.name, self.on_packet, self.on_bytes = name, on_packet, on_bytes
        self.running, self.error = False, None

    def start(self):
        self.running = True

    def stop(self):
        self.running = False


def packet(src="192.168.1.29", dst="8.8.8.8"):
    return PacketEvent(ts=time.time(), src=src, dst=dst, proto="TCP", length=100,
                       src_mac="5a:11:22:33:44:55", dst_mac="aa:01")


def make():
    made = []

    def factory(mode, on_packet, on_bytes):
        source = FakeSource("scapy" if mode == "real" else "simulate", on_packet, on_bytes)
        made.append(source)
        return source

    builder = SnapshotBuilder(EndpointRegistry())
    switcher = SourceSwitcher(builder, factory, own_ips=["192.168.1.29"], mode="real")
    return switcher, builder, made


def test_switch_real_to_fake_and_back():
    switcher, builder, made = make()
    switcher.start()
    assert switcher.mode == "real" and made[0].running
    assert switcher.switch("simulate") is True
    assert switcher.mode == "simulate" and switcher.name == "simulate"
    assert not made[0].running and made[1].running          # old stopped, new started
    assert switcher.switch("simulate") is False              # already there: nothing happens
    assert switcher.switch("real") is True and switcher.name == "scapy"


def test_switch_clears_old_numbers_and_ignores_late_packets():
    switcher, builder, made = make()
    switcher.start()
    made[0].on_packet(packet())
    assert builder.total_packets == 1
    switcher.switch("simulate")
    assert builder.total_packets == 0                        # old numbers were real traffic
    assert builder.registry.get("192.168.1.29") is None
    made[0].on_packet(packet())                              # a late packet from the stopped source
    made[0].on_bytes(500)
    assert builder.total_packets == 0 and builder.extra_bytes == 0
    made[1].on_packet(packet("10.0.0.5", "1.1.1.1"))         # the new source counts
    assert builder.total_packets == 1


def test_this_computer_is_marked_only_for_real_traffic():
    switcher, builder, made = make()
    assert builder.registry.own_ips == {"192.168.1.29"}
    switcher.switch("simulate")
    assert builder.registry.own_ips == set()
    switcher.switch("real")
    assert builder.registry.own_ips == {"192.168.1.29"}


def test_failed_switch_keeps_the_old_source():
    builder = SnapshotBuilder(EndpointRegistry())
    calls = []

    def factory(mode, on_packet, on_bytes):
        calls.append(mode)
        if mode == "real":
            raise RuntimeError("no capture rights")
        return FakeSource("simulate", on_packet, on_bytes)

    switcher = SourceSwitcher(builder, factory, mode="simulate")
    switcher.start()
    old = switcher.capture
    with pytest.raises(RuntimeError):
        switcher.switch("real")
    assert switcher.capture is old and old.running and switcher.mode == "simulate"
    old.on_packet(packet())                                  # the old source still counts
    assert builder.total_packets == 1


def test_unknown_mode_is_refused():
    switcher, _, _ = make()
    with pytest.raises(ValueError):
        switcher.switch("wireshark")
