import pytest
from conftest import MACS
from fakelan import (
    DOWN_BRIDGE,
    LOOPBACK,
    POINT_TO_POINT,
    SECOND_ETHERNET,
    STATIC_ETHERNET,
    TAILSCALE,
    FakeBox,
)
from nasboxes.devices import Box
from nasboxes.nas import Nas, WakeError, magic_packet


def boxes():
    return [Box(name, mac) for name, mac in MACS.items()]


def test_a_magic_packet_is_six_ff_bytes_and_the_mac_sixteen_times():
    packet = magic_packet("02:00:00:00:00:0a")
    assert packet == bytes([0xFF] * 6) + bytes([0x02, 0, 0, 0, 0, 0x0A]) * 16
    assert len(packet) == 102


def test_waking_a_box_turns_it_on(lan):
    beta = boxes()[1]
    Nas(boxes(), lan).wake(beta)
    assert [lan.box(name).on for name in ("alpha", "beta", "gamma")] == [False, True, False]


def test_a_box_on_a_second_network_is_woken_too(lan):
    lan.interfaces.append(SECOND_ETHERNET)
    lan.boxes["far"] = FakeBox(mac="02:00:00:00:00:0f", address="10.20.30.40")
    far = Box("far", "02:00:00:00:00:0f")
    Nas([far], lan).wake(far)
    assert lan.box("far").on


def test_a_box_on_a_network_whose_address_was_given_by_hand_is_woken_too(lan):
    # Such an interface has no broadcast address written against it, and
    # broadcasts all the same.
    lan.interfaces.append(STATIC_ETHERNET)
    lan.boxes["shed"] = FakeBox(mac="02:00:00:00:00:1f", address="192.168.9.40")
    shed = Box("shed", "02:00:00:00:00:1f")
    Nas([shed], lan).wake(shed)
    assert lan.box("shed").on


def test_nothing_is_sent_down_a_link_to_a_single_machine(lan):
    lan.interfaces.append(POINT_TO_POINT)
    Nas(boxes(), lan).wake(boxes()[0])
    assert {address for address, _, _ in lan.wire} == {"192.168.7.255"}


def test_nothing_is_sent_towards_a_network_that_is_down_or_over_tailscale(lan):
    alpha = boxes()[0]
    Nas(boxes(), lan).wake(alpha)
    destinations = {address for address, _, _ in lan.wire}
    assert destinations == {"192.168.7.255"}


def test_with_no_local_network_to_send_on_waking_fails(lan):
    lan.interfaces = [LOOPBACK, TAILSCALE, DOWN_BRIDGE]
    with pytest.raises(WakeError):
        Nas(boxes(), lan).wake(boxes()[0])
    assert lan.wire == []


def test_a_packet_the_kernel_will_not_send_is_a_failure_that_says_why(lan):
    lan.unreachable = "Network is unreachable"
    with pytest.raises(WakeError, match="Network is unreachable"):
        Nas(boxes(), lan).wake(boxes()[0])
