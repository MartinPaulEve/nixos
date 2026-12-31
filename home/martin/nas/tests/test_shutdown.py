import pytest
from conftest import ADDRESSES, MACS
from nasboxes.devices import Box
from nasboxes.nas import Nas


def listed(addresses=True):
    return [Box(name, MACS[name], ADDRESSES[name] if addresses else None) for name in MACS]


def shut_down(lan, name, addresses=True):
    nas = Nas(listed(addresses), lan)
    return nas.shut_down(next(box for box in nas.boxes if box.name == name))


@pytest.mark.parametrize("login", ["sudo", "root"])
def test_a_box_that_lets_the_login_power_it_off_goes_off(lan, login):
    lan.on("alpha").box("alpha").login = login
    outcome = shut_down(lan, "alpha")
    assert outcome.result == "shutting-down"
    assert not lan.box("alpha").on


def test_a_login_that_may_only_run_shutdown_through_sudo_is_enough(lan):
    # As on the real boxes: sudo lets the login run shutdown without a
    # password, and nothing else.
    lan.on("alpha").box("alpha").sudo_allows = ("shutdown",)
    assert shut_down(lan, "alpha").result == "shutting-down"
    assert not lan.box("alpha").on


def test_only_the_box_named_goes_off(lan):
    lan.on("alpha", "beta", "gamma")
    shut_down(lan, "beta")
    assert [lan.box(name).on for name in ("alpha", "beta", "gamma")] == [True, False, True]


def test_a_connection_cut_by_the_box_powering_off_is_still_a_shutdown(lan):
    lan.on("alpha").box("alpha").drops_connection = True
    assert shut_down(lan, "alpha").result == "shutting-down"
    assert not lan.box("alpha").on


def test_a_box_that_is_off_already_is_left_alone(lan):
    assert shut_down(lan, "alpha").result == "already-off"


def test_a_refused_login_is_a_failure_that_says_why(lan):
    lan.on("alpha").box("alpha").login = "denied"
    outcome = shut_down(lan, "alpha")
    assert outcome.result == "failed"
    assert "Permission denied" in outcome.detail
    assert lan.box("alpha").on


def test_sudo_wanting_a_password_is_a_failure_that_says_so(lan):
    lan.on("alpha").box("alpha").login = "sudo-password"
    outcome = shut_down(lan, "alpha")
    assert outcome.result == "failed"
    assert "password" in outcome.detail
    assert lan.box("alpha").on


def test_a_box_that_is_on_but_refuses_ssh_is_a_failure(lan):
    lan.on("alpha").box("alpha").ssh = "closed"
    outcome = shut_down(lan, "alpha")
    assert outcome.result == "failed"
    assert outcome.detail
    assert lan.box("alpha").on


def test_the_ssh_agent_is_not_handed_to_the_box(lan):
    # ~/.ssh/config forwards the agent to some of the boxes' names, for
    # logging in by hand. A shutdown has no use for it, and goes to
    # whatever answers at an address on the local network.
    lan.config_forwards_agent = {"alpha"}
    lan.on("alpha")
    assert shut_down(lan, "alpha").result == "shutting-down"
    assert not lan.box("alpha").handed_agent


def test_a_box_with_no_address_in_the_file_is_reached_by_its_mac(lan):
    lan.on("gamma")
    assert shut_down(lan, "gamma", addresses=False).result == "shutting-down"
    assert not lan.box("gamma").on
