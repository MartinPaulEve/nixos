import pytest
from conftest import ADDRESSES, MACS
from nasboxes.devices import Box
from nasboxes.nas import Nas, Share

FILMS = "/home/martin/mounts/shares/films"
MUSIC = "/home/martin/mounts/shares/music"
PHOTOS = "/home/martin/mounts/my photos"


@pytest.fixture
def nas(lan):
    """alpha serves two shares, named by slot; beta one, by its path."""
    lan.fstab = {FILMS: "alpha", MUSIC: "alpha", PHOTOS: "beta"}
    boxes = [
        Box("alpha", MACS["alpha"], ADDRESSES["alpha"], ("films", "music")),
        Box("beta", MACS["beta"], ADDRESSES["beta"], (PHOTOS,)),
        Box("gamma", MACS["gamma"], ADDRESSES["gamma"]),
    ]
    return Nas(boxes, lan, slots={"films": FILMS, "music": MUSIC})


def box(nas, name):
    return next(box for box in nas.boxes if box.name == name)


# --- what a box's shares are, and whether they are mounted ----------------


def test_a_slot_name_is_wherever_the_private_mounts_file_puts_it(nas):
    assert nas.shares(box(nas, "alpha")) == [
        Share("films", FILMS, False), Share("music", MUSIC, False)]


def test_a_full_path_is_itself(nas):
    assert nas.shares(box(nas, "beta")) == [Share(PHOTOS, PHOTOS, False)]


def test_a_box_with_no_mountpoints_has_no_shares(nas):
    assert nas.shares(box(nas, "gamma")) == []


def test_a_mounted_share_is_seen_to_be_mounted(nas, lan):
    lan.mounted = {MUSIC}
    assert [share.mounted for share in nas.shares(box(nas, "alpha"))] == [False, True]


def test_a_mounted_share_whose_path_has_a_space_in_it_is_seen_too(nas, lan):
    lan.mounted = {PHOTOS}
    assert nas.shares(box(nas, "beta")) == [Share(PHOTOS, PHOTOS, True)]


def test_a_slot_this_machine_has_no_mountpoint_for_is_nowhere(nas, lan):
    nas.slots.pop("music")
    assert nas.shares(box(nas, "alpha")) == [
        Share("films", FILMS, False), Share("music", None, False)]


def test_the_shares_of_every_box_at_once(nas, lan):
    lan.mounted = {MUSIC, PHOTOS}
    assert nas.shares_of() == {
        "alpha": [Share("films", FILMS, False), Share("music", MUSIC, True)],
        "beta": [Share(PHOTOS, PHOTOS, True)],
        "gamma": [],
    }


def test_the_shares_of_some_boxes(nas):
    assert nas.shares_of([box(nas, "beta")]) == {"beta": [Share(PHOTOS, PHOTOS, False)]}


# --- mount ----------------------------------------------------------------


def test_mounting_a_box_mounts_every_one_of_its_shares(nas, lan):
    lan.on("alpha", "beta")
    outcome = nas.mount(box(nas, "alpha"))
    assert lan.mounted == {FILMS, MUSIC}
    assert outcome.done == ("films", "music")
    assert outcome.failed == ()


def test_a_share_that_is_mounted_already_is_left_as_it_is(nas, lan):
    lan.on("alpha")
    lan.mounted = {FILMS}
    outcome = nas.mount(box(nas, "alpha"))
    assert lan.mounted == {FILMS, MUSIC}
    assert outcome.done == ("music",)
    assert outcome.failed == ()


def test_nothing_is_mounted_from_a_box_that_is_off(nas, lan):
    outcome = nas.mount(box(nas, "alpha"))
    assert lan.mounted == set()
    assert outcome.done == ()
    assert [name for name, _ in outcome.failed] == ["films", "music"]
    assert all("not on" in why for _, why in outcome.failed)


def test_a_share_that_will_not_mount_says_why_and_the_rest_still_mount(nas, lan):
    lan.on("alpha")
    lan.refuses = {FILMS: "mount error(13): Permission denied"}
    outcome = nas.mount(box(nas, "alpha"))
    assert lan.mounted == {MUSIC}
    assert outcome.done == ("music",)
    assert outcome.failed == (("films", "mount error(13): Permission denied"),)


def test_a_share_that_is_not_in_the_fstab_says_so(nas, lan):
    lan.on("beta")
    del lan.fstab[PHOTOS]
    outcome = nas.mount(box(nas, "beta"))
    assert outcome.done == ()
    assert "fstab" in outcome.failed[0][1]


def test_a_slot_with_no_mountpoint_on_this_machine_cannot_be_mounted(nas, lan):
    lan.on("alpha")
    nas.slots.pop("music")
    outcome = nas.mount(box(nas, "alpha"))
    assert lan.mounted == {FILMS}
    assert outcome.done == ("films",)
    assert [name for name, _ in outcome.failed] == ["music"]
    assert "no mountpoint" in outcome.failed[0][1]


# --- unmount --------------------------------------------------------------


def test_unmounting_a_box_unmounts_every_one_of_its_shares(nas, lan):
    lan.on("alpha", "beta")
    lan.mounted = {FILMS, MUSIC, PHOTOS}
    outcome = nas.unmount(box(nas, "alpha"))
    assert lan.mounted == {PHOTOS}
    assert outcome.done == ("films", "music")
    assert outcome.failed == ()


def test_a_share_that_is_not_mounted_is_not_an_unmount_gone_wrong(nas, lan):
    lan.mounted = {MUSIC}
    outcome = nas.unmount(box(nas, "alpha"))
    assert lan.mounted == set()
    assert outcome.done == ("music",)
    assert outcome.failed == ()


def test_shares_can_be_unmounted_from_a_box_that_has_gone_off(nas, lan):
    lan.mounted = {FILMS, MUSIC}
    assert nas.unmount(box(nas, "alpha")).done == ("films", "music")
    assert lan.mounted == set()


def test_a_share_in_use_stays_mounted_and_says_why(nas, lan):
    lan.mounted = {FILMS, MUSIC}
    lan.busy = {FILMS}
    outcome = nas.unmount(box(nas, "alpha"))
    assert lan.mounted == {FILMS}
    assert outcome.done == ("music",)
    assert outcome.failed[0][0] == "films"
    assert "busy" in outcome.failed[0][1]


# --- shutting a box down unmounts its shares first --------------------------


def test_shutting_a_box_down_unmounts_its_shares_before_it_goes_off(nas, lan):
    lan.on("alpha", "beta")
    lan.mounted = {FILMS, MUSIC, PHOTOS}
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "shutting-down"
    assert outcome.unmounted == ("films", "music")
    assert not lan.box("alpha").on
    assert lan.mounted == {PHOTOS}
    assert lan.left_hanging == set()


def test_a_box_with_nothing_mounted_is_shut_down_as_before(nas, lan):
    lan.on("alpha")
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "shutting-down"
    assert outcome.unmounted == ()
    assert not lan.box("alpha").on


def test_a_box_whose_share_will_not_unmount_is_left_on(nas, lan):
    lan.on("alpha")
    lan.mounted = {FILMS, MUSIC}
    lan.busy = {FILMS}
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "failed"
    assert "films" in outcome.detail and "busy" in outcome.detail
    assert lan.box("alpha").on
    assert lan.left_hanging == set()
