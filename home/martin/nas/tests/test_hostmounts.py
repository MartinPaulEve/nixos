"""Mounting on the host from inside a container: the helper that runs on
the host, and the container's end of its socket.

The helper here is the real one, answering on a socket in a temporary
directory, in front of the made-up machine."""

import io
import json
import socket
import threading

import pytest
from conftest import ADDRESSES, MACS
from nasboxes.devices import Box
from nasboxes.hostmounts import OnHost, serve, user_mountpoints
from nasboxes.nas import Nas

FILMS = "/home/martin/mounts/shares/films"
MUSIC = "/home/martin/mounts/shares/music"
PHOTOS = "/home/martin/mounts/my photos"
# In fstab, but only root may mount it.
VAULT = "/mnt/vault"

FSTAB = f"""\
# /etc/fstab: static file system information.

/dev/disk/by-uuid/0000 / btrfs rw,relatime 0 1
//192.168.7.10/films {FILMS} cifs noauto,user,credentials=/home/martin/mounts/.cred 0 0
//192.168.7.10/music {MUSIC} cifs noauto,users,vers=3.0 0 0
//192.168.7.11/photos /home/martin/mounts/my\\040photos cifs noauto,user 0 0
//192.168.7.12/vault {VAULT} cifs noauto,username=user,vers=3.0 0 0
"""


@pytest.fixture
def host(lan, tmp_path):
    """The made-up machine with the helper listening; gives its socket's path."""
    lan.fstab = {FILMS: "alpha", MUSIC: "alpha", PHOTOS: "beta", VAULT: "gamma"}
    fstab = tmp_path / "fstab"
    fstab.write_text(FSTAB)
    path = tmp_path / "mounts.socket"
    listener = socket.socket(socket.AF_UNIX)
    listener.bind(str(path))
    listener.listen()

    def accept():
        while True:
            try:
                connection, _ = listener.accept()
            except OSError:
                return
            with connection, connection.makefile("r") as reader, connection.makefile("w") as writer:
                serve(reader, writer, lan, fstab)

    threading.Thread(target=accept, daemon=True).start()
    yield path
    listener.close()


@pytest.fixture
def nas(lan, host):
    """What the API has to work with in its container."""
    boxes = [
        Box("alpha", MACS["alpha"], ADDRESSES["alpha"], ("films", "music")),
        Box("beta", MACS["beta"], ADDRESSES["beta"], (PHOTOS,)),
        Box("gamma", MACS["gamma"], ADDRESSES["gamma"], (VAULT,)),
    ]
    return Nas(boxes, OnHost(lan, host), slots={"films": FILMS, "music": MUSIC})


def box(nas, name):
    return next(box for box in nas.boxes if box.name == name)


def ask(lan, tmp_path, request):
    """Hand the helper one request, as text, and give back its answer."""
    fstab = tmp_path / "fstab"
    fstab.write_text(FSTAB)
    writer = io.StringIO()
    serve(io.StringIO(request), writer, lan, fstab)
    return json.loads(writer.getvalue())


# --- which mountpoints the helper will touch -------------------------------


def test_only_fstab_entries_a_user_may_mount_count():
    assert user_mountpoints(FSTAB) == {FILMS, MUSIC, PHOTOS}


def test_an_empty_or_garbled_fstab_has_none():
    assert user_mountpoints("") == set()
    assert user_mountpoints("# nothing\n\nhalf a line\n") == set()


# --- through the socket ----------------------------------------------------


def test_a_share_is_mounted_on_the_host(nas, lan):
    lan.on("alpha")
    outcome = nas.mount(box(nas, "alpha"))
    assert outcome.done == ("films", "music") and outcome.failed == ()
    assert lan.mounted == {FILMS, MUSIC}


def test_a_share_is_unmounted_on_the_host(nas, lan):
    lan.mounted = {FILMS, MUSIC, PHOTOS}
    outcome = nas.unmount(box(nas, "beta"))
    assert outcome.done == (PHOTOS,)
    assert lan.mounted == {FILMS, MUSIC}


def test_what_is_mounted_on_the_host_is_seen(nas, lan):
    lan.mounted = {MUSIC, PHOTOS}
    assert [share.mounted for share in nas.shares(box(nas, "alpha"))] == [False, True]
    assert [share.mounted for share in nas.shares(box(nas, "beta"))] == [True]


def test_why_a_mount_failed_comes_back(nas, lan):
    lan.on("alpha")
    lan.refuses = {FILMS: "mount error(13): Permission denied"}
    outcome = nas.mount(box(nas, "alpha"))
    assert outcome.done == ("music",)
    assert outcome.failed == (("films", "mount error(13): Permission denied"),)


def test_a_mountpoint_only_root_may_mount_is_refused(nas, lan):
    lan.on("gamma")
    outcome = nas.mount(box(nas, "gamma"))
    assert outcome.done == ()
    assert "may not" in outcome.failed[0][1]
    assert lan.mounted == set()


def test_a_mountpoint_only_root_may_mount_is_not_unmounted_either(lan, host):
    lan.mounted = {VAULT}
    done = OnHost(lan, host).run(["umount", VAULT])
    assert done.returncode != 0
    assert lan.mounted == {VAULT}


def test_the_rest_of_what_is_mounted_on_the_host_is_not_given_out(lan, host):
    lan.mounted = {FILMS, VAULT}
    text = OnHost(lan, host).mounts_text()
    assert FILMS in text
    assert VAULT not in text and "nvme" not in text and "other" not in text


def test_with_no_helper_a_mount_fails_and_says_so(lan, tmp_path):
    lan.on("alpha")
    done = OnHost(lan, tmp_path / "nothing-here.socket").run(["mount", FILMS])
    assert done.returncode != 0
    assert "helper" in done.stderr
    assert lan.mounted == set()


def test_with_no_helper_what_is_mounted_cannot_be_told(lan, tmp_path):
    with pytest.raises(OSError, match="helper"):
        OnHost(lan, tmp_path / "nothing-here.socket").mounts_text()


def test_everything_but_mounting_is_done_in_the_container_itself(lan, host):
    lan.on("alpha")
    inside = OnHost(lan, host)
    assert inside.ping(ADDRESSES["alpha"]) is True
    assert inside.tcp_probe(ADDRESSES["alpha"], 22) == "open"
    assert inside.interfaces_json() == lan.interfaces_json()


# --- what the helper makes of a request ------------------------------------


@pytest.mark.parametrize("request_text", [
    "", "\n", "not json\n", "[]\n", '"mount"\n',
    '{"do": "format", "path": "/"}\n',
    '{"do": "mount"}\n',
    '{"do": "mount", "path": 7}\n',
    '{"path": "/home/martin/mounts/shares/films"}\n',
])
def test_a_request_that_makes_no_sense_is_answered_and_does_nothing(lan, tmp_path, request_text):
    lan.on("alpha")
    lan.fstab = {FILMS: "alpha"}
    answer = ask(lan, tmp_path, request_text)
    assert answer.get("returncode", 1) != 0
    assert lan.mounted == set()


@pytest.mark.parametrize("path", [
    "-a", "--all", "/", VAULT, "shares/films", FILMS + "/../films", FILMS + " -o suid",
])
def test_nothing_but_a_users_own_mountpoint_is_passed_to_mount(lan, tmp_path, path):
    lan.on("alpha", "gamma")
    lan.fstab = {FILMS: "alpha", VAULT: "gamma"}
    answer = ask(lan, tmp_path, json.dumps({"do": "mount", "path": path}) + "\n")
    assert answer["returncode"] != 0
    assert "may not" in answer["stderr"]
    assert lan.mounted == set()


def test_a_request_is_one_line_and_what_follows_is_ignored(lan, tmp_path):
    lan.on("alpha")
    lan.fstab = {FILMS: "alpha", MUSIC: "alpha"}
    request = "".join(json.dumps({"do": "mount", "path": path}) + "\n" for path in (FILMS, MUSIC))
    assert ask(lan, tmp_path, request)["returncode"] == 0
    assert lan.mounted == {FILMS}
