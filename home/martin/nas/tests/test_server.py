"""The API, asked over HTTP for everything it does, against the made-up
network. Requests that make something happen are signed with keys made for
the tests."""

import shutil
import time

import pytest
from conftest import ADDRESSES, MACS
from nasboxes.auth import Verifier, sign
from nasboxes.devices import Box, DevicesError
from nasboxes.nas import Nas
from nasboxes.server import create_app, nas_here
from starlette.testclient import TestClient

pytestmark = pytest.mark.skipif(shutil.which("ssh-keygen") is None, reason="needs ssh-keygen")

EVERY = ("alpha", "beta", "gamma")
FILMS = "/home/martin/mounts/shares/films"
MUSIC = "/home/martin/mounts/shares/music"
PHOTOS = "/home/martin/mounts/my photos"
ACTIONS = ("wake", "shutdown", "mount", "unmount")


def app_for(lan, api_keys, **settings):
    """The API in front of three boxes: alpha serves two shares, named by
    slot; beta one, by its path; gamma none."""
    lan.fstab = {FILMS: "alpha", MUSIC: "alpha", PHOTOS: "beta"}
    boxes = [
        Box("alpha", MACS["alpha"], ADDRESSES["alpha"], ("films", "music")),
        Box("beta", MACS["beta"], ADDRESSES["beta"], (PHOTOS,)),
        Box("gamma", MACS["gamma"], ADDRESSES["gamma"]),
    ]
    nas = Nas(boxes, lan, slots={"films": FILMS, "music": MUSIC})
    return create_app(nas, Verifier(api_keys.signers), **settings)


@pytest.fixture
def api(lan, api_keys):
    """The API, asked. It is not running here: nothing happens in it
    between one request and the next."""
    return TestClient(app_for(lan, api_keys), raise_server_exceptions=False)


@pytest.fixture
def running(lan, api_keys):
    """The API as it runs: started, and looking at the boxes on its own
    every so often (here, very often)."""
    with TestClient(app_for(lan, api_keys, refresh_every=0.05)) as client:
        yield client


def rows(api, **params):
    """What GET /boxes says of each box, by name."""
    answer = api.get("/boxes", params=params)
    assert answer.status_code == 200
    return {box["name"]: box for box in answer.json()["boxes"]}


def eventually(holds, within=5.0):
    deadline = time.monotonic() + within
    while time.monotonic() < deadline:
        if holds():
            return True
        time.sleep(0.02)
    return holds()


@pytest.fixture
def act(api, api_keys):
    """Send a signed request to do something; gives back the response."""
    def post(path, key=None):
        return api.post(path, json=sign("POST", path, key or api_keys.known))
    return post


def on(lan):
    return [name for name in EVERY if lan.box(name).on]


# --- looking, which anyone may do -----------------------------------------


def test_the_boxes_are_listed_as_the_devices_file_has_them(api):
    answer = api.get("/boxes")
    assert answer.status_code == 200
    listed = [{key: box[key] for key in ("name", "mac", "address", "mountpoints")}
              for box in answer.json()["boxes"]]
    assert listed == [
        {"name": "alpha", "mac": MACS["alpha"], "address": ADDRESSES["alpha"],
         "mountpoints": ["films", "music"]},
        {"name": "beta", "mac": MACS["beta"], "address": ADDRESSES["beta"],
         "mountpoints": [PHOTOS]},
        {"name": "gamma", "mac": MACS["gamma"], "address": ADDRESSES["gamma"],
         "mountpoints": []},
    ]


# --- what the status screen shows of each box, kept by the API -------------


def test_each_box_comes_with_its_state_its_local_address_and_whether_ssh_answers(api, lan):
    lan.on("alpha", "beta").box("beta").ssh = "closed"
    found = rows(api)
    assert [(box["on"], box["local_address"], box["ssh"]) for box in found.values()] == [
        (True, ADDRESSES["alpha"], True),
        (True, ADDRESSES["beta"], False),
        (False, ADDRESSES["gamma"], False),
    ]


def test_each_box_comes_with_which_of_its_shares_are_mounted(api, lan):
    lan.mounted = {MUSIC}
    found = rows(api)
    assert found["alpha"]["shares"] == [
        {"name": "films", "known": True, "mounted": False},
        {"name": "music", "known": True, "mounted": True}]
    assert found["beta"]["shares"] == [{"name": PHOTOS, "known": True, "mounted": False}]
    assert found["gamma"]["shares"] == []


def test_a_box_found_by_its_mac_address_comes_with_the_address_it_was_found_at(lan, api_keys):
    lan.on("beta")
    nas = Nas([Box(name, MACS[name]) for name in EVERY], lan)
    api = TestClient(create_app(nas, Verifier(api_keys.signers)))
    found = rows(api)
    assert found["beta"]["address"] is None
    assert found["beta"]["local_address"] == ADDRESSES["beta"]
    assert found["alpha"]["local_address"] is None


def test_the_answer_says_when_the_boxes_were_last_looked_at(api):
    before = time.time()
    as_of = api.get("/boxes").json()["as_of"]
    assert before <= as_of <= time.time()


def test_asking_does_not_make_the_api_look_again(api, lan):
    lan.on("alpha")
    rows(api)
    looked = (lan.box("alpha").pings, lan.box("alpha").ssh_connections)
    as_of = api.get("/boxes").json()["as_of"]
    lan.on("beta")
    for _ in range(3):
        found = rows(api)
    # It says what it last saw, and has asked nothing more of the boxes.
    assert found["beta"]["on"] is False
    assert (lan.box("alpha").pings, lan.box("alpha").ssh_connections) == looked
    assert api.get("/boxes").json()["as_of"] == as_of


def test_it_can_be_asked_to_look_again_now(api, lan):
    rows(api)
    lan.on("beta")
    lan.mounted = {FILMS}
    found = rows(api, look="full")
    assert (found["beta"]["on"], found["beta"]["ssh"]) == (True, True)
    assert found["alpha"]["shares"][0]["mounted"] is True


def test_looking_some_other_way_is_a_bad_request(api):
    assert api.get("/boxes", params={"look": "sideways"}).status_code in (400, 422)


def test_left_running_it_notices_a_box_coming_on_without_being_asked_to_look(running, lan):
    assert rows(running)["alpha"]["on"] is False
    lan.on("alpha")
    assert eventually(lambda: rows(running)["alpha"]["on"])
    # The rest of what it knows of the box is brought up to date with it.
    assert eventually(lambda: rows(running)["alpha"]["ssh"])
    assert rows(running)["alpha"]["local_address"] == ADDRESSES["alpha"]


def test_left_running_it_notices_a_box_going_off(running, lan):
    lan.on("alpha", "beta")
    assert eventually(lambda: rows(running)["beta"]["on"])
    lan.box("beta").on = False
    assert eventually(lambda: not rows(running)["beta"]["on"])
    assert rows(running)["beta"]["ssh"] is False
    assert rows(running)["alpha"]["on"] is True


def test_left_running_it_notices_what_is_mounted_and_unmounted(running, lan):
    assert rows(running)["alpha"]["shares"][0]["mounted"] is False
    lan.mounted = {FILMS}
    assert eventually(lambda: rows(running)["alpha"]["shares"][0]["mounted"])
    lan.mounted = set()
    assert eventually(lambda: not rows(running)["alpha"]["shares"][0]["mounted"])


def test_left_running_it_says_when_it_last_looked_and_that_moves_on(running):
    first = running.get("/boxes").json()["as_of"]
    assert eventually(lambda: running.get("/boxes").json()["as_of"] > first)


def test_keeping_up_to_date_is_done_by_ping_and_leaves_ssh_alone(running, lan):
    lan.on("alpha")
    assert eventually(lambda: rows(running)["alpha"]["ssh"])
    tried = lan.box("alpha").ssh_connections
    pinged = lan.box("alpha").pings
    # Long enough for it to have looked again several times.
    assert eventually(lambda: lan.box("alpha").pings >= pinged + 3)
    assert lan.box("alpha").ssh_connections == tried


def test_only_a_box_that_has_come_on_or_gone_off_has_its_ssh_port_tried(running, lan):
    lan.on("alpha")
    assert eventually(lambda: rows(running)["alpha"]["ssh"])
    tried = lan.box("alpha").ssh_connections
    lan.on("beta")
    assert eventually(lambda: rows(running)["beta"]["ssh"])
    assert lan.box("alpha").ssh_connections == tried


def test_left_running_it_searches_the_network_for_a_box_only_now_and_then(lan, api_keys):
    nas = Nas([Box(name, MACS[name]) for name in EVERY], lan)
    with TestClient(create_app(nas, Verifier(api_keys.signers), refresh_every=0.05)) as running:
        rows(running)
        searched = len(lan.wire)
        assert searched > 0
        # A minute goes by, and it looks several times more.
        lan.advance(60)
        for _ in range(3):
            last = running.get("/boxes").json()["as_of"]
            assert eventually(lambda last=last: running.get("/boxes").json()["as_of"] > last)
        assert len(lan.wire) == searched
        # Asked to look, it searches there and then.
        lan.on("beta")
        assert rows(running, look="full")["beta"]["on"] is True
        assert len(lan.wire) > searched


def test_left_running_it_notices_a_box_coming_back_on_where_it_was_last_found(lan, api_keys):
    nas = Nas([Box(name, MACS[name]) for name in EVERY], lan)
    lan.on("beta")
    with TestClient(create_app(nas, Verifier(api_keys.signers), refresh_every=0.05)) as running:
        assert eventually(lambda: rows(running)["beta"]["on"])
        lan.box("beta").on = False
        assert eventually(lambda: not rows(running)["beta"]["on"])
        assert rows(running)["beta"]["local_address"] == ADDRESSES["beta"]
        # It comes on again, with no search of the network due for a while.
        lan.box("beta").heard = False
        lan.on("beta")
        assert eventually(lambda: rows(running)["beta"]["on"])


def test_what_an_action_changed_shows_the_next_time_it_is_asked(act, api, lan):
    lan.on("alpha")
    assert rows(api)["alpha"]["shares"][0]["mounted"] is False
    act("/boxes/alpha/mount")
    assert [share["mounted"] for share in rows(api)["alpha"]["shares"]] == [True, True]
    act("/boxes/beta/wake")
    assert rows(api)["beta"]["on"] is True
    act("/boxes/alpha/unmount")
    assert [share["mounted"] for share in rows(api)["alpha"]["shares"]] == [False, False]


def test_status_says_which_boxes_are_on_and_whether_ssh_answers(api, lan):
    lan.on("alpha", "beta").box("beta").ssh = "closed"
    answer = api.get("/boxes/status")
    assert answer.status_code == 200
    assert answer.json()["statuses"] == {
        "alpha": {"on": True, "address": ADDRESSES["alpha"], "ssh": True},
        "beta": {"on": True, "address": ADDRESSES["beta"], "ssh": False},
        "gamma": {"on": False, "address": ADDRESSES["gamma"], "ssh": False},
    }


def test_status_by_ping_says_only_whether_each_box_is_on(api, lan):
    lan.on("beta")
    answer = api.get("/boxes/status", params={"probe": "ping"})
    assert answer.status_code == 200
    assert answer.json()["statuses"] == {
        "alpha": {"on": False}, "beta": {"on": True}, "gamma": {"on": False}}


def test_status_by_ping_leaves_the_ssh_ports_alone(api, lan):
    lan.on(*EVERY)
    api.get("/boxes/status", params={"probe": "ping"})
    assert [lan.box(name).ssh_connections for name in EVERY] == [0, 0, 0]


def test_status_can_be_asked_of_some_boxes_only(api, lan):
    lan.on(*EVERY)
    answer = api.get("/boxes/status", params={"name": ["gamma", "alpha"]})
    assert sorted(answer.json()["statuses"]) == ["alpha", "gamma"]
    assert lan.box("beta").ssh_connections == 0


def test_status_of_a_box_that_is_not_there_is_not_found(api):
    answer = api.get("/boxes/status", params={"name": "nope"})
    assert answer.status_code == 404
    assert "nope" in answer.json()["detail"]


def test_status_by_some_other_means_is_a_bad_request(api):
    assert api.get("/boxes/status", params={"probe": "telepathy"}).status_code in (400, 422)


def test_shares_says_which_of_this_machines_are_mounted(api, lan):
    lan.mounted = {MUSIC}
    answer = api.get("/boxes/shares")
    assert answer.status_code == 200
    assert answer.json()["shares"] == {
        "alpha": [{"name": "films", "known": True, "mounted": False},
                  {"name": "music", "known": True, "mounted": True}],
        "beta": [{"name": PHOTOS, "known": True, "mounted": False}],
        "gamma": [],
    }


def test_shares_does_not_say_where_a_slot_is_mounted(api):
    assert "/home/martin/mounts/shares" not in api.get("/boxes/shares").text
    assert "/home/martin/mounts/shares" not in api.get("/boxes").text


# --- who may make something happen ----------------------------------------


@pytest.mark.parametrize("action", ACTIONS)
@pytest.mark.parametrize("path", ["/boxes/alpha/{}", "/boxes/{}"])
def test_an_unsigned_request_does_nothing(api, lan, action, path):
    lan.on("beta")
    lan.mounted = {PHOTOS}
    answer = api.post(path.format(action))
    assert answer.status_code == 401
    assert on(lan) == ["beta"] and lan.mounted == {PHOTOS}


@pytest.mark.parametrize("action", ACTIONS)
@pytest.mark.parametrize("path", ["/boxes/alpha/{}", "/boxes/{}"])
def test_a_request_signed_by_a_stranger_does_nothing(act, api_keys, lan, action, path):
    lan.on("beta")
    lan.mounted = {PHOTOS}
    answer = act(path.format(action), key=api_keys.stranger)
    assert answer.status_code == 401
    assert on(lan) == ["beta"] and lan.mounted == {PHOTOS}


def test_either_known_key_will_do(act, api_keys, lan):
    assert act("/boxes/alpha/wake", key=api_keys.other).status_code == 200
    assert on(lan) == ["alpha"]


def test_a_signature_for_one_box_is_no_use_for_another(api, api_keys, lan):
    answer = api.post("/boxes/beta/wake", json=sign("POST", "/boxes/alpha/wake", api_keys.known))
    assert answer.status_code == 401
    assert on(lan) == []


def test_a_signature_for_waking_is_no_use_for_shutting_down(api, api_keys, lan):
    lan.on("alpha")
    answer = api.post("/boxes/alpha/shutdown",
                      json=sign("POST", "/boxes/alpha/wake", api_keys.known))
    assert answer.status_code == 401
    assert on(lan) == ["alpha"]


def test_a_request_caught_on_its_way_cannot_be_sent_again(api, api_keys, lan):
    proof = sign("POST", "/boxes/alpha/wake", api_keys.known)
    assert api.post("/boxes/alpha/wake", json=proof).status_code == 200
    lan.box("alpha").on = False
    assert api.post("/boxes/alpha/wake", json=proof).status_code == 401
    assert on(lan) == []


def test_a_request_that_is_not_even_json_is_refused(api, lan):
    answer = api.post("/boxes/alpha/wake", content=b"\xff\xfe let me in")
    assert answer.status_code == 401
    assert on(lan) == []


def test_a_refusal_says_why(api):
    assert "signed" in api.post("/boxes/alpha/wake").json()["detail"]


def test_a_box_that_is_not_there_is_not_found(act, lan):
    for action in ACTIONS:
        answer = act(f"/boxes/nope/{action}")
        assert answer.status_code == 404
        assert "nope" in answer.json()["detail"]
    assert on(lan) == []


def test_whether_a_box_exists_is_not_told_to_a_stranger(api):
    assert api.post("/boxes/nope/wake").status_code == 401


# --- wake -----------------------------------------------------------------


def test_waking_a_box_turns_it_on(act, lan):
    answer = act("/boxes/beta/wake")
    assert answer.status_code == 200
    assert answer.json()["results"] == {"beta": {"ok": True, "detail": ""}}
    assert on(lan) == ["beta"]


def test_waking_every_box_turns_them_all_on(act, lan):
    answer = act("/boxes/wake")
    assert answer.status_code == 200
    assert answer.json()["results"] == {name: {"ok": True, "detail": ""} for name in EVERY}
    assert on(lan) == list(EVERY)


def test_a_wake_that_cannot_be_sent_says_so(act, lan):
    lan.interfaces = []
    result = act("/boxes/alpha/wake").json()["results"]["alpha"]
    assert result["ok"] is False
    assert "no local network" in result["detail"]


# --- shut down ------------------------------------------------------------


def test_shutting_a_box_down_turns_it_off(act, lan):
    lan.on(*EVERY)
    answer = act("/boxes/beta/shutdown")
    assert answer.status_code == 200
    assert answer.json()["results"] == {
        "beta": {"ok": True, "result": "shutting-down", "detail": "", "unmounted": []}}
    assert on(lan) == ["alpha", "gamma"]


def test_shutting_a_box_down_unmounts_its_shares_first(act, lan):
    lan.on("alpha")
    lan.mounted = {FILMS, MUSIC, PHOTOS}
    result = act("/boxes/alpha/shutdown").json()["results"]["alpha"]
    assert result["ok"] is True
    assert result["unmounted"] == ["films", "music"]
    assert lan.mounted == {PHOTOS} and lan.left_hanging == set()
    assert on(lan) == []


def test_a_box_whose_share_will_not_unmount_is_left_on(act, lan):
    lan.on("alpha")
    lan.mounted = {FILMS}
    lan.busy = {FILMS}
    result = act("/boxes/alpha/shutdown").json()["results"]["alpha"]
    assert result["ok"] is False and result["result"] == "failed"
    assert "busy" in result["detail"]
    assert on(lan) == ["alpha"]


def test_shutting_down_a_box_that_is_off_is_not_a_failure(act):
    result = act("/boxes/alpha/shutdown").json()["results"]["alpha"]
    assert result["ok"] is True and result["result"] == "already-off"


def test_a_box_that_refuses_the_login_says_so(act, lan):
    lan.on("alpha").box("alpha").login = "denied"
    result = act("/boxes/alpha/shutdown").json()["results"]["alpha"]
    assert result["ok"] is False and result["result"] == "failed"
    assert "Permission denied" in result["detail"]
    assert on(lan) == ["alpha"]


def test_shutting_every_box_down_reports_on_each(act, lan):
    lan.on("alpha", "beta").box("beta").login = "denied"
    lan.mounted = {FILMS}
    answer = act("/boxes/shutdown")
    assert answer.status_code == 200
    results = answer.json()["results"]
    assert results["alpha"] == {
        "ok": True, "result": "shutting-down", "detail": "", "unmounted": ["films"]}
    assert results["beta"]["ok"] is False and "Permission denied" in results["beta"]["detail"]
    assert results["gamma"]["result"] == "already-off"
    assert on(lan) == ["beta"]


# --- mount and unmount, on the machine the API runs on --------------------


def test_mounting_a_boxs_shares(act, lan):
    lan.on("alpha")
    answer = act("/boxes/alpha/mount")
    assert answer.status_code == 200
    assert answer.json()["results"] == {
        "alpha": {"ok": True, "done": ["films", "music"], "failed": []}}
    assert lan.mounted == {FILMS, MUSIC}


def test_mounting_the_shares_of_a_box_that_is_off_fails_for_each(act, lan):
    result = act("/boxes/alpha/mount").json()["results"]["alpha"]
    assert result["ok"] is False and result["done"] == []
    assert [failure["name"] for failure in result["failed"]] == ["films", "music"]
    assert all("not on" in failure["why"] for failure in result["failed"])
    assert lan.mounted == set()


def test_mounting_every_boxs_shares_reports_on_each(act, lan):
    lan.on("alpha")
    results = act("/boxes/mount").json()["results"]
    assert results["alpha"] == {"ok": True, "done": ["films", "music"], "failed": []}
    assert results["beta"]["ok"] is False
    assert results["gamma"] == {"ok": True, "done": [], "failed": []}
    assert lan.mounted == {FILMS, MUSIC}


def test_unmounting_a_boxs_shares(act, lan):
    lan.on("alpha", "beta")
    lan.mounted = {FILMS, MUSIC, PHOTOS}
    answer = act("/boxes/alpha/unmount")
    assert answer.status_code == 200
    assert answer.json()["results"] == {
        "alpha": {"ok": True, "done": ["films", "music"], "failed": []}}
    assert lan.mounted == {PHOTOS}


def test_a_share_that_will_not_unmount_says_why(act, lan):
    lan.mounted = {FILMS, MUSIC}
    lan.busy = {MUSIC}
    result = act("/boxes/alpha/unmount").json()["results"]["alpha"]
    assert result["ok"] is False and result["done"] == ["films"]
    assert result["failed"][0]["name"] == "music" and "busy" in result["failed"][0]["why"]


def test_unmounting_every_boxs_shares(act, lan):
    lan.mounted = {FILMS, MUSIC, PHOTOS}
    results = act("/boxes/unmount").json()["results"]
    assert sorted(results) == list(EVERY)
    assert results["beta"]["done"] == [PHOTOS]
    assert lan.mounted == set()


# --- when the machine the API runs on cannot do its part -------------------


@pytest.fixture
def helpless(lan):
    """The machine cannot say what is mounted: its mount helper is not there."""
    def mounts_text():
        raise OSError("the mount helper on the host did not answer")
    lan.mounts_text = mounts_text
    return lan


def test_shares_that_cannot_be_looked_at_are_an_error_that_says_why(api, helpless):
    answer = api.get("/boxes/shares")
    assert answer.status_code == 503
    assert "mount helper" in answer.json()["detail"]


def test_a_box_is_not_shut_down_while_its_shares_cannot_be_looked_at(act, helpless):
    helpless.on("alpha")
    answer = act("/boxes/alpha/shutdown")
    assert answer.status_code == 503
    assert "mount helper" in answer.json()["detail"]
    assert on(helpless) == ["alpha"]


def test_looking_at_the_boxes_does_not_need_the_mount_helper(api, helpless):
    helpless.on("alpha")
    assert api.get("/boxes/status").json()["statuses"]["alpha"]["on"] is True


def test_without_the_mount_helper_the_boxes_are_still_listed_and_the_answer_says_what_is_wrong(
        api, helpless):
    helpless.on("alpha")
    answer = api.get("/boxes")
    assert answer.status_code == 200
    assert "mount helper" in answer.json()["problem"]
    found = {box["name"]: box for box in answer.json()["boxes"]}
    assert found["alpha"]["on"] is True
    # What is mounted is not known, which is not the same as nothing.
    assert found["alpha"]["shares"] is None


def test_with_nothing_wrong_the_answer_says_so(api):
    assert api.get("/boxes").json()["problem"] is None


# --- what the API is given to work with -----------------------------------

DEVICES_WITH_A_SLOT = (
    '{"mac_addresses": {"alpha": "02:00:00:00:00:0a"}, "mountpoints": {"alpha": ["films"]}}')


def home_with(tmp_path, devices, mounts_env=None):
    home = tmp_path / "home"
    (home / "mounts").mkdir(parents=True)
    (home / "mounts" / ".nas_devices.json").write_text(devices)
    if mounts_env is not None:
        (home / ".config" / "nixos").mkdir(parents=True)
        (home / ".config" / "nixos" / "mounts.env").write_text(mounts_env)
    return {"HOME": str(home)}


def test_the_devices_file_is_looked_for_beside_the_credentials_files(lan, tmp_path):
    nas = nas_here(home_with(tmp_path, DEVICES_WITH_A_SLOT), lan)
    assert [(box.name, box.mac) for box in nas.boxes] == [("alpha", "02:00:00:00:00:0a")]


def test_the_devices_file_can_be_somewhere_else(lan, devices_file):
    nas = nas_here({"HOME": "/nowhere", "NAS_DEVICES_FILE": str(devices_file())}, lan)
    assert [box.name for box in nas.boxes] == list(EVERY)


def test_a_missing_devices_file_is_an_error_that_names_it(lan, tmp_path):
    with pytest.raises(DevicesError, match="gone.json"):
        nas_here({"HOME": str(tmp_path), "NAS_DEVICES_FILE": str(tmp_path / "gone.json")}, lan)


def test_slot_names_are_looked_up_in_the_private_mounts_file(lan, tmp_path):
    environ = home_with(tmp_path, DEVICES_WITH_A_SLOT, "FILMS_MOUNTPOINT=/mnt/films\n")
    nas = nas_here(environ, lan)
    assert [share.path for share in nas.shares(nas.boxes[0])] == ["/mnt/films"]


def test_the_private_mounts_file_can_be_somewhere_else(lan, tmp_path):
    environ = home_with(tmp_path, DEVICES_WITH_A_SLOT)
    (tmp_path / "elsewhere.env").write_text("FILMS_MOUNTPOINT=/mnt/films\n")
    environ["NAS_MOUNTS_FILE"] = str(tmp_path / "elsewhere.env")
    nas = nas_here(environ, lan)
    assert [share.path for share in nas.shares(nas.boxes[0])] == ["/mnt/films"]


def test_with_a_mount_helper_named_mounting_is_asked_of_it(lan, tmp_path):
    environ = home_with(tmp_path, DEVICES_WITH_A_SLOT, "FILMS_MOUNTPOINT=/mnt/films\n")
    environ["NAS_MOUNT_SOCKET"] = str(tmp_path / "nothing-here.socket")
    lan.on("alpha")
    lan.fstab = {"/mnt/films": "alpha"}
    nas = nas_here(environ, lan)
    with pytest.raises(OSError, match="helper"):
        nas.shares(nas.boxes[0])
    assert lan.mounted == set()
