import json
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).parent))

from fakelan import FakeBox, FakeLan
from nasboxes.auth import Verifier
from nasboxes.client import Api, RemoteNas
from nasboxes.devices import Box
from nasboxes.nas import Nas
from nasboxes.server import create_app
from starlette.testclient import TestClient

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


# Where the commands in the tests think the API is.
API = "http://animal.test/nas"


@pytest.fixture
def lan(tmp_path):
    """Three boxes, all switched off, and the machine on their network:
    the one the API runs on."""
    return FakeLan(
        workdir=tmp_path,
        boxes={name: FakeBox(mac=MACS[name], address=ADDRESSES[name]) for name in MACS})


@pytest.fixture
def here(lan, tmp_path):
    """The machine a command is typed on: somewhere else, with mounts of
    its own, and nothing of the boxes' network within reach."""
    workdir = tmp_path / "here"
    workdir.mkdir()
    return FakeLan(workdir=workdir, boxes=lan.boxes, away=True)


def through(client):
    """A way of sending requests straight into the API, as its proxy hands
    them over: with the /nas taken off the front."""
    def send(method, url, body, timeout):
        assert url.startswith(API), url
        answer = client.request(method, url[len(API):], content=body)
        return answer.status_code, answer.content
    return send


def listed():
    return [Box(name, MACS[name], ADDRESSES[name]) for name in MACS]


@pytest.fixture
def serve(lan, api_keys):
    """Puts the API in front of the made-up network; gives back a way of
    sending it requests.

    Given `refresh_every`, the API is running: it looks at the boxes on its
    own that often. Otherwise nothing happens in it between requests.
    """
    started = []

    def start(boxes=None, slots=None, refresh_every=None):
        nas = Nas(listed() if boxes is None else boxes, lan, slots=slots)
        if refresh_every is None:
            return through(TestClient(
                create_app(nas, Verifier(api_keys.signers)), raise_server_exceptions=False))
        client = TestClient(
            create_app(nas, Verifier(api_keys.signers), refresh_every=refresh_every),
            raise_server_exceptions=False)
        client.__enter__()
        started.append(client)
        return through(client)

    yield start
    for client in started:
        client.__exit__(None, None, None)


@pytest.fixture
def remote(serve, here, api_keys):
    """What a command has to work with: the API, and the machine it is on.

    `slots` is this machine's private mounts file; `its_slots` the one on
    the machine the API runs on. `refresh_every` sets the API running.
    """
    def connect(boxes=None, slots=None, its_slots=None, key=None, refresh_every=None):
        api = Api(API, key or api_keys.known, send=serve(boxes, its_slots, refresh_every))
        return RemoteNas(api, here, slots=slots)
    return connect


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
