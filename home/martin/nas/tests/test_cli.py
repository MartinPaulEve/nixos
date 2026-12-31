import io
import shutil

import pytest
from conftest import API
from nasboxes.cli import main, open_nas
from nasboxes.client import ApiError
from nasboxes.devices import load

pytestmark = pytest.mark.skipif(shutil.which("ssh-keygen") is None, reason="needs ssh-keygen")

EVERY = ("alpha", "beta", "gamma")


@pytest.fixture
def nas(here, serve, api_keys, devices_file, tmp_path):
    """Runs the command line on a machine somewhere else, with the API in
    front of the made-up network.

    Gives back the exit status and what was printed, normally and as errors.
    `file` is the devices file on the machine the API runs on.
    """
    def run(*argv, file=None, key=None, send=None, mounts_env=None):
        out, err = io.StringIO(), io.StringIO()
        environ = {"HOME": str(tmp_path), "NAS_API": API,
                   "NAS_API_KEY": str(key or api_keys.known)}
        if mounts_env is not None:
            (tmp_path / "mounts.env").write_text(mounts_env)
            environ["NAS_MOUNTS_FILE"] = str(tmp_path / "mounts.env")
        send = send or serve(load(file or devices_file()))
        status = main(list(argv), lan=here, out=out, err=err, environ=environ, send=send)
        return status, out.getvalue(), err.getvalue()
    return run


def on(lan):
    return [name for name in EVERY if lan.box(name).on]


# --- wake ---------------------------------------------------------------


def test_wake_with_a_name_wakes_that_box(nas, lan):
    status, out, _ = nas("wake", "beta")
    assert status == 0
    assert on(lan) == ["beta"]
    assert "beta" in out


def test_wake_with_several_names_wakes_each(nas, lan):
    status, _, _ = nas("wake", "gamma", "alpha")
    assert status == 0
    assert on(lan) == ["alpha", "gamma"]


def test_wake_with_no_name_wakes_every_box(nas, lan):
    status, out, _ = nas("wake")
    assert status == 0
    assert on(lan) == list(EVERY)
    assert all(name in out for name in EVERY)


def test_wake_with_an_unknown_name_wakes_nothing_and_lists_the_names(nas, lan):
    status, _, err = nas("wake", "alpha", "nope")
    assert status == 2
    assert on(lan) == []
    assert "nope" in err
    assert all(name in err for name in EVERY)


def test_wake_that_cannot_be_sent_is_an_error(nas, lan):
    lan.interfaces = []
    status, _, err = nas("wake", "alpha")
    assert status == 1
    assert "alpha" in err


# --- off ----------------------------------------------------------------


def test_off_with_a_name_shuts_that_box_down(nas, lan):
    lan.on(*EVERY)
    status, out, _ = nas("off", "beta")
    assert status == 0
    assert on(lan) == ["alpha", "gamma"]
    assert "beta" in out


def test_off_with_no_name_shuts_every_box_down(nas, lan):
    lan.on(*EVERY)
    status, out, _ = nas("off")
    assert status == 0
    assert on(lan) == []
    assert all(name in out for name in EVERY)


def test_off_for_a_box_that_is_off_already_is_not_an_error(nas, lan):
    lan.on("alpha")
    status, out, _ = nas("off")
    assert status == 0
    assert on(lan) == []
    assert "already off" in out


def test_off_with_an_unknown_name_shuts_nothing_down(nas, lan):
    lan.on(*EVERY)
    status, _, err = nas("off", "alpha", "nope")
    assert status == 2
    assert on(lan) == list(EVERY)
    assert "nope" in err


def test_off_that_one_box_refuses_is_an_error_but_the_rest_still_go_off(nas, lan):
    lan.on(*EVERY).box("beta").login = "denied"
    status, _, err = nas("off")
    assert status == 1
    assert on(lan) == ["beta"]
    assert "beta" in err and "Permission denied" in err


def test_off_works_from_the_macs_alone(nas, lan, devices_file):
    lan.on(*EVERY)
    status, _, _ = nas("off", "gamma", file=devices_file(addresses=False))
    assert status == 0
    assert on(lan) == ["alpha", "beta"]


# --- shares, on the machine the command is typed on ------------------------

WITH_A_SLOT = {"mountpoints": {"alpha": ["films"]}}


def test_off_says_which_shares_it_unmounted_first(nas, lan, here, devices_file):
    lan.on("alpha")
    here.fstab = {"/mnt/films": "alpha"}
    here.mounted = {"/mnt/films"}
    status, out, _ = nas("off", "alpha", file=devices_file(**WITH_A_SLOT),
                         mounts_env="FILMS_MOUNTPOINT=/mnt/films\n")
    assert status == 0
    assert here.mounted == set() and not lan.box("alpha").on
    assert "unmounted films" in out


def test_off_leaves_on_a_box_whose_share_will_not_unmount(nas, lan, here, devices_file):
    lan.on("alpha", "beta")
    here.fstab = {"/mnt/films": "alpha"}
    here.mounted = {"/mnt/films"}
    here.busy = {"/mnt/films"}
    status, _, err = nas("off", file=devices_file(**WITH_A_SLOT),
                         mounts_env="FILMS_MOUNTPOINT=/mnt/films\n")
    assert status == 1
    assert on(lan) == ["alpha"]
    assert "alpha" in err and "busy" in err


# --- the API ----------------------------------------------------------------


def unreachable(method, url, body, timeout):
    raise ApiError(f"could not reach the API at {API}: no route to host")


@pytest.mark.parametrize("command", ["wake", "off"])
def test_an_api_that_cannot_be_reached_is_an_error_that_says_so(nas, lan, command):
    lan.on("beta")
    status, _, err = nas(command, send=unreachable)
    assert status == 1
    assert "could not reach the API at http://animal.test/nas" in err
    assert on(lan) == ["beta"]


@pytest.mark.parametrize("command", ["wake", "off"])
def test_a_key_the_api_does_not_know_is_an_error_and_nothing_is_done(nas, lan, api_keys, command):
    lan.on("beta")
    status, _, err = nas(command, key=api_keys.stranger)
    assert status == 1
    assert "refused" in err
    assert on(lan) == ["beta"]


def test_without_a_key_to_sign_with_the_key_is_named(nas, lan, tmp_path):
    status, _, err = nas("wake", "alpha", key=tmp_path / "no-such-key")
    assert status == 1
    assert "no-such-key" in err
    assert on(lan) == []


def test_the_command_does_nothing_on_the_network_it_is_on(nas, lan, here):
    lan.on("beta")
    nas("wake")
    nas("off")
    assert here.wire == []


def test_with_no_command_the_usage_is_shown(nas):
    status, _, err = nas()
    assert status == 2
    assert "wake" in err and "off" in err and "status" in err


# --- what the commands are given to work with -------------------------------


def home_with(tmp_path, api_keys, mounts_env=None):
    home = tmp_path / "home"
    home.mkdir()
    if mounts_env is not None:
        (home / ".config" / "nixos").mkdir(parents=True)
        (home / ".config" / "nixos" / "mounts.env").write_text(mounts_env)
    return {"HOME": str(home), "NAS_API": API, "NAS_API_KEY": str(api_keys.known)}


@pytest.fixture
def api_with_a_slot(serve, devices_file):
    return serve(load(devices_file(**WITH_A_SLOT)))


def test_slot_names_are_looked_up_in_the_private_mounts_file(here, tmp_path, api_keys, api_with_a_slot):
    environ = home_with(tmp_path, api_keys, "FILMS_MOUNTPOINT=/home/martin/mounts/shares/films\n")
    nas = open_nas(environ, here, api_with_a_slot)
    assert [share.path for share in nas.here.shares(nas.boxes[0])] == [
        "/home/martin/mounts/shares/films"]


def test_a_machine_without_the_private_mounts_file_still_has_its_boxes(here, tmp_path, api_keys,
                                                                        api_with_a_slot):
    nas = open_nas(home_with(tmp_path, api_keys), here, api_with_a_slot)
    assert [box.name for box in nas.boxes] == list(EVERY)
    assert [share.path for share in nas.here.shares(nas.boxes[0])] == [None]


def test_the_private_mounts_file_can_be_somewhere_else(here, tmp_path, api_keys, api_with_a_slot):
    environ = home_with(tmp_path, api_keys)
    elsewhere = tmp_path / "elsewhere.env"
    elsewhere.write_text("FILMS_MOUNTPOINT=/mnt/films\n")
    environ["NAS_MOUNTS_FILE"] = str(elsewhere)
    nas = open_nas(environ, here, api_with_a_slot)
    assert [share.path for share in nas.here.shares(nas.boxes[0])] == ["/mnt/films"]


def test_the_api_is_on_animal_unless_told_otherwise(here, tmp_path, api_keys):
    asked = []

    def send(method, url, body, timeout):
        asked.append(url)
        return 200, b'{"boxes": []}'

    environ = home_with(tmp_path, api_keys)
    del environ["NAS_API"]
    open_nas(environ, here, send)
    assert asked == ["http://animal/nas/boxes"]


def test_requests_are_signed_with_the_post_quantum_key_unless_told_otherwise(here, tmp_path, api_keys,
                                                                             api_with_a_slot):
    environ = home_with(tmp_path, api_keys)
    del environ["NAS_API_KEY"]
    nas = open_nas(environ, here, api_with_a_slot)
    assert str(nas.api.key) == str(tmp_path / "home" / ".ssh" / "id_mldsa44_ed25519")
