import io

import pytest
from nasboxes.cli import main, open_nas

EVERY = ("alpha", "beta", "gamma")


@pytest.fixture
def nas(lan, devices_file):
    """Runs the command line against the made-up network.

    Gives back the exit status and what was printed, normally and as errors.
    """
    def run(*argv, file=None):
        out, err = io.StringIO(), io.StringIO()
        environ = {"NAS_DEVICES_FILE": str(file or devices_file())}
        status = main(list(argv), lan=lan, out=out, err=err, environ=environ)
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


# --- the devices file ---------------------------------------------------


def test_a_missing_devices_file_is_an_error_that_names_it(nas, lan, tmp_path):
    status, _, err = nas("wake", file=tmp_path / "gone.json")
    assert status == 2
    assert "gone.json" in err
    assert on(lan) == []


def test_the_devices_file_is_looked_for_beside_the_credentials_files(lan, devices_file, tmp_path):
    home = tmp_path / "home"
    (home / "mounts").mkdir(parents=True)
    devices_file().rename(home / "mounts" / ".nas_devices.json")
    out, err = io.StringIO(), io.StringIO()
    status = main(["wake", "alpha"], lan=lan, out=out, err=err, environ={"HOME": str(home)})
    assert status == 0
    assert on(lan) == ["alpha"]


def test_with_no_command_the_usage_is_shown(nas):
    status, _, err = nas()
    assert status == 2
    assert "wake" in err and "off" in err and "status" in err


def home_with(tmp_path, devices, mounts_env=None):
    home = tmp_path / "home"
    (home / "mounts").mkdir(parents=True)
    (home / "mounts" / ".nas_devices.json").write_text(devices)
    if mounts_env is not None:
        (home / ".config" / "nixos").mkdir(parents=True)
        (home / ".config" / "nixos" / "mounts.env").write_text(mounts_env)
    return {"HOME": str(home)}


DEVICES_WITH_A_SLOT = (
    '{"mac_addresses": {"alpha": "02:00:00:00:00:0a"}, "mountpoints": {"alpha": ["films"]}}')


def test_off_says_which_shares_it_unmounted_first(lan, tmp_path):
    lan.on("alpha")
    lan.fstab = {"/mnt/films": "alpha"}
    lan.mounted = {"/mnt/films"}
    environ = home_with(tmp_path, DEVICES_WITH_A_SLOT, "FILMS_MOUNTPOINT=/mnt/films\n")
    out, err = io.StringIO(), io.StringIO()
    status = main(["off", "alpha"], lan=lan, out=out, err=err, environ=environ)
    assert status == 0
    assert lan.mounted == set() and not lan.box("alpha").on
    assert "unmounted films" in out.getvalue()


# --- what the commands are given to work with -------------------------------


def test_slot_names_are_looked_up_in_the_private_mounts_file(lan, tmp_path):
    environ = home_with(tmp_path, DEVICES_WITH_A_SLOT,
                        "FILMS_MOUNTPOINT=/home/martin/mounts/shares/films\n")
    nas = open_nas(environ, lan)
    assert [share.path for share in nas.shares(nas.boxes[0])] == [
        "/home/martin/mounts/shares/films"]


def test_a_machine_without_the_private_mounts_file_still_has_its_boxes(lan, tmp_path):
    nas = open_nas(home_with(tmp_path, DEVICES_WITH_A_SLOT), lan)
    assert [box.name for box in nas.boxes] == ["alpha"]
    assert [share.path for share in nas.shares(nas.boxes[0])] == [None]


def test_the_private_mounts_file_can_be_somewhere_else(lan, tmp_path):
    environ = home_with(tmp_path, DEVICES_WITH_A_SLOT)
    elsewhere = tmp_path / "elsewhere.env"
    elsewhere.write_text("FILMS_MOUNTPOINT=/mnt/films\n")
    environ["NAS_MOUNTS_FILE"] = str(elsewhere)
    nas = open_nas(environ, lan)
    assert [share.path for share in nas.shares(nas.boxes[0])] == ["/mnt/films"]
