import json
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).parent))

from fakelan import FakeBox, FakeLan

# Made-up boxes on the made-up network (192.168.7.0/24, see fakelan.py).
MACS = {
    "alpha": "02:00:00:00:00:0a",
    "beta": "02:00:00:00:00:0b",
    "gamma": "02:00:00:00:00:0c",
}
ADDRESSES = {
    "alpha": "192.168.7.10",
    "beta": "192.168.7.11",
    "gamma": "192.168.7.12",
}


@pytest.fixture
def lan(tmp_path):
    """Three boxes, all switched off."""
    return FakeLan(
        workdir=tmp_path,
        boxes={name: FakeBox(mac=MACS[name], address=ADDRESSES[name]) for name in MACS})


@pytest.fixture
def devices_file(tmp_path):
    """Writes a devices file and gives its path.

    With no arguments it lists the three boxes with their addresses;
    addresses=False leaves the addresses out, as the file may.
    """
    def write(addresses=True, **extra):
        content = {"mac_addresses": dict(MACS)}
        if addresses:
            content["ip_addresses"] = dict(ADDRESSES)
        content.update(extra)
        path = tmp_path / "nas_devices.json"
        path.write_text(json.dumps(content))
        return path
    return write


@pytest.fixture(scope="session")
def api_keys(tmp_path_factory):
    """SSH keys made for the tests: two the API knows, and a stranger's.

    With them, the API's file of allowed signers.
    """
    directory = tmp_path_factory.mktemp("api-keys")
    keys = {}
    for name in ("known", "other", "stranger"):
        keys[name] = directory / name
        subprocess.run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", name, "-f", str(keys[name])],
            check=True)
    signers = directory / "allowed_signers"
    signers.write_text("".join(
        f"martin {keys[name].with_suffix('.pub').read_text()}" for name in ("known", "other")))
    return SimpleNamespace(signers=signers, **keys)
