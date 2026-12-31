import json

import pytest
from nasboxes.devices import Box, DevicesError, UnknownBox, choose, load, load_slots


def write(tmp_path, content):
    path = tmp_path / "devices.json"
    path.write_text(content if isinstance(content, str) else json.dumps(content))
    return path


def test_boxes_are_read_in_the_order_the_file_lists_them(tmp_path):
    path = write(tmp_path, {"mac_addresses": {
        "zed": "02:00:00:00:00:01", "ay": "02:00:00:00:00:02"}})
    assert load(path) == [
        Box("zed", "02:00:00:00:00:01"), Box("ay", "02:00:00:00:00:02")]


def test_a_mac_address_may_be_written_in_capitals_or_with_dashes(tmp_path):
    path = write(tmp_path, {"mac_addresses": {
        "one": "02:AB:CD:EF:00:01", "two": "02-ab-cd-ef-00-02"}})
    assert [box.mac for box in load(path)] == ["02:ab:cd:ef:00:01", "02:ab:cd:ef:00:02"]


def test_a_box_has_the_local_address_the_file_gives_it(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01", "two": "02:00:00:00:00:02"},
        "ip_addresses": {"two": "192.168.7.20"}})
    assert load(path) == [
        Box("one", "02:00:00:00:00:01", None),
        Box("two", "02:00:00:00:00:02", "192.168.7.20")]


def test_a_missing_file_is_reported_by_name(tmp_path):
    with pytest.raises(DevicesError, match="nowhere.json"):
        load(tmp_path / "nowhere.json")


def test_a_file_that_is_not_json_is_refused(tmp_path):
    with pytest.raises(DevicesError):
        load(write(tmp_path, "mac_addresses: nope"))


@pytest.mark.parametrize("content", [{}, {"mac_addresses": {}}, {"mac_addresses": ["x"]}, []])
def test_a_file_that_lists_no_boxes_is_refused(tmp_path, content):
    with pytest.raises(DevicesError, match="mac_addresses"):
        load(write(tmp_path, content))


@pytest.mark.parametrize("mac", ["02:00:00:00:00", "02:00:00:00:00:zz", "", 7])
def test_a_bad_mac_address_is_reported_with_the_box_it_belongs_to(tmp_path, mac):
    path = write(tmp_path, {"mac_addresses": {"good": "02:00:00:00:00:01", "odd": mac}})
    with pytest.raises(DevicesError, match="odd"):
        load(path)


def test_an_address_for_a_box_that_is_not_listed_is_refused(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01"},
        "ip_addresses": {"stray": "192.168.7.20"}})
    with pytest.raises(DevicesError, match="stray"):
        load(path)


def test_an_address_that_is_not_one_is_refused(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01"},
        "ip_addresses": {"one": "192.168.7"}})
    with pytest.raises(DevicesError, match="one"):
        load(path)


def test_a_tailscale_address_is_refused_as_not_local(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01"},
        "ip_addresses": {"one": "100.101.102.103"}})
    with pytest.raises(DevicesError, match="(?i)tailscale"):
        load(path)


BOXES = [Box("a", "02:00:00:00:00:01"), Box("b", "02:00:00:00:00:02"),
         Box("c", "02:00:00:00:00:03")]


def test_no_names_means_every_box():
    assert choose(BOXES, []) == BOXES


def test_names_pick_out_their_boxes():
    assert choose(BOXES, ["c", "a"]) == [BOXES[2], BOXES[0]]


def test_a_name_given_twice_is_one_box():
    assert choose(BOXES, ["b", "b"]) == [BOXES[1]]


def test_an_unknown_name_is_refused_and_the_known_ones_listed():
    with pytest.raises(UnknownBox) as refusal:
        choose(BOXES, ["a", "nope"])
    message = str(refusal.value)
    assert "nope" in message
    assert all(name in message for name in ("a", "b", "c"))


# --- mountpoints ----------------------------------------------------------


def test_a_box_has_no_mountpoints_unless_the_file_gives_it_some(tmp_path):
    path = write(tmp_path, {"mac_addresses": {"one": "02:00:00:00:00:01"}})
    assert load(path)[0].mountpoints == ()


def test_a_box_may_have_several_mountpoints(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01", "two": "02:00:00:00:00:02"},
        "mountpoints": {"one": ["films", "/home/martin/mounts/music"]}})
    one, two = load(path)
    assert one.mountpoints == ("films", "/home/martin/mounts/music")
    assert two.mountpoints == ()


def test_a_single_mountpoint_need_not_be_a_list(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01"},
        "mountpoints": {"one": "films"}})
    assert load(path)[0].mountpoints == ("films",)


def test_mountpoints_for_a_box_that_is_not_listed_are_refused(tmp_path):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01"},
        "mountpoints": {"stray": ["films"]}})
    with pytest.raises(DevicesError, match="stray"):
        load(path)


@pytest.mark.parametrize("entry", [[""], [7], 7, {"a": "b"}, ["relative/path"]])
def test_a_mountpoint_that_is_neither_a_name_nor_a_full_path_is_refused(tmp_path, entry):
    path = write(tmp_path, {
        "mac_addresses": {"one": "02:00:00:00:00:01"},
        "mountpoints": {"one": entry}})
    with pytest.raises(DevicesError, match="one"):
        load(path)


def test_slots_are_read_from_the_private_mounts_file(tmp_path):
    path = tmp_path / "mounts.env"
    path.write_text(
        "# where the shares are\n"
        "\n"
        "FILMS_SHARE=192.0.2.10/films\n"
        "FILMS_MOUNTPOINT=/home/martin/mounts/shares/films\n"
        '  TV2_MOUNTPOINT = "/home/martin/mounts/shares/tv two" \n'
        "ODD_MOUNTPOINT='/mnt/odd=one'\n")
    assert load_slots(path) == {
        "films": "/home/martin/mounts/shares/films",
        "tv2": "/home/martin/mounts/shares/tv two",
        "odd": "/mnt/odd=one",
    }


def test_a_machine_with_no_private_mounts_file_has_no_slots(tmp_path):
    assert load_slots(tmp_path / "nowhere.env") == {}
