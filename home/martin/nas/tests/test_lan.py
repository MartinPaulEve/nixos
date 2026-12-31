"""The real network tools, tried against this machine's own loopback."""

import json
import shutil
import socket
import sys

import pytest
from nasboxes.lan import Lan


def test_a_port_something_listens_on_is_open():
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        assert Lan().tcp_probe("127.0.0.1", listener.getsockname()[1]) == "open"


def test_a_port_nothing_listens_on_is_closed():
    with socket.socket() as placeholder:
        placeholder.bind(("127.0.0.1", 0))
        port = placeholder.getsockname()[1]
    assert Lan().tcp_probe("127.0.0.1", port) == "closed"


def test_a_datagram_arrives_where_it_is_sent():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as receiver:
        receiver.bind(("127.0.0.1", 0))
        receiver.settimeout(5)
        Lan().send(b"hello", "127.0.0.1", receiver.getsockname()[1])
        assert receiver.recv(64) == b"hello"


def test_a_program_is_run_and_its_output_and_status_given_back():
    done = Lan().run([sys.executable, "-c",
                      "import sys; print('out'); print('err', file=sys.stderr); sys.exit(3)"])
    assert (done.returncode, done.stdout, done.stderr) == (3, "out\n", "err\n")


def test_a_program_that_takes_too_long_is_given_up_on():
    done = Lan().run([sys.executable, "-c", "import time; time.sleep(30)"], timeout=0.5)
    assert done.returncode != 0
    assert "took too long" in done.stderr


def test_the_clock_moves_on_while_asleep():
    lan = Lan()
    before = lan.monotonic()
    lan.sleep(0.05)
    assert lan.monotonic() - before >= 0.05


@pytest.mark.skipif(shutil.which("ip") is None, reason="needs iproute2")
def test_this_machines_interfaces_and_neighbours_are_listed():
    lan = Lan()
    interfaces = json.loads(lan.interfaces_json())
    assert any(interface["ifname"] == "lo" for interface in interfaces)
    assert isinstance(json.loads(lan.neighbours_json()), list)


@pytest.mark.skipif(shutil.which("ping") is None, reason="needs ping")
def test_this_machine_answers_its_own_ping():
    assert Lan().ping("127.0.0.1") is True


def test_what_is_mounted_on_this_machine_is_listed():
    mounts = Lan().mounts_text().splitlines()
    assert any(line.split()[1] == "/" for line in mounts)
