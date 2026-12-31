"""The commands' side of the API: asking it, and doing here what has to be
done on the machine a command is typed on."""

import http.server
import json
import shutil
import threading

import pytest
from conftest import ADDRESSES, API, MACS
from nasboxes.auth import Verifier
from nasboxes.client import Api, ApiError, RemoteNas, Row
from nasboxes.devices import Box
from nasboxes.nas import Mounting, Nas, Outcome, Status, WakeError
from nasboxes.server import create_app

pytestmark = pytest.mark.skipif(shutil.which("ssh-keygen") is None, reason="needs ssh-keygen")

EVERY = ("alpha", "beta", "gamma")
FILMS = "/home/martin/mounts/shares/films"
MUSIC = "/home/martin/mounts/shares/music"
PHOTOS = "/home/martin/mounts/my photos"
# Where the machine the API runs on has the same shares.
ITS_FILMS = "/srv/shares/films"
ITS_MUSIC = "/srv/shares/music"


def with_shares():
    return [
        Box("alpha", MACS["alpha"], ADDRESSES["alpha"], ("films", "music")),
        Box("beta", MACS["beta"], ADDRESSES["beta"], (PHOTOS,)),
        Box("gamma", MACS["gamma"], ADDRESSES["gamma"]),
    ]


@pytest.fixture
def nas(remote, lan, here):
    """alpha serves two shares and beta one. Both machines have alpha's,
    each in a place of its own; only this one has beta's."""
    lan.fstab = {ITS_FILMS: "alpha", ITS_MUSIC: "alpha"}
    here.fstab = {FILMS: "alpha", MUSIC: "alpha", PHOTOS: "beta"}
    return remote(with_shares(), slots={"films": FILMS, "music": MUSIC},
                  its_slots={"films": ITS_FILMS, "music": ITS_MUSIC})


def box(nas, name):
    return next(box for box in nas.boxes if box.name == name)


def on(lan):
    return [name for name in EVERY if lan.box(name).on]


# --- the boxes, and whether they are on -----------------------------------


def test_the_boxes_are_the_ones_the_api_has(nas):
    assert nas.boxes == with_shares()


def test_whether_each_box_is_on_comes_from_the_api(nas, lan):
    lan.on("alpha", "beta").box("beta").ssh = "closed"
    assert nas.statuses() == {
        "alpha": Status(True, ADDRESSES["alpha"], True),
        "beta": Status(True, ADDRESSES["beta"], False),
        "gamma": Status(False, ADDRESSES["gamma"], False),
    }


def test_some_boxes_can_be_looked_at_without_the_rest(nas, lan):
    lan.on(*EVERY)
    assert nas.statuses([box(nas, "gamma")]) == {"gamma": Status(True, ADDRESSES["gamma"], True)}
    assert lan.box("alpha").ssh_connections == 0


def test_whether_each_box_answers_comes_from_the_api_and_leaves_ssh_alone(nas, lan):
    lan.on("beta")
    assert nas.answering() == {"alpha": False, "beta": True, "gamma": False}
    assert nas.answering([box(nas, "beta")]) == {"beta": True}
    assert lan.box("beta").ssh_connections == 0


def test_this_machine_does_not_look_for_the_boxes_itself(nas, lan, here):
    lan.on(*EVERY)
    nas.statuses()
    nas.answering()
    assert here.wire == []


# --- wake -----------------------------------------------------------------


def test_waking_a_box_is_done_by_the_api(nas, lan, here):
    nas.wake(box(nas, "beta"))
    assert on(lan) == ["beta"]
    assert here.wire == []


def test_a_wake_that_could_not_be_sent_is_an_error_that_says_why(nas, lan):
    lan.interfaces = []
    with pytest.raises(WakeError, match="no local network"):
        nas.wake(box(nas, "alpha"))


def test_waking_several_boxes_says_how_each_went(nas, lan):
    assert nas.wake_each([box(nas, "alpha"), box(nas, "gamma")]) == {"alpha": None, "gamma": None}
    assert on(lan) == ["alpha", "gamma"]


def test_waking_every_box(nas, lan):
    assert nas.wake_each(nas.boxes, every=True) == dict.fromkeys(EVERY)
    assert on(lan) == list(EVERY)


def test_waking_several_boxes_when_none_can_be_woken(nas, lan):
    lan.interfaces = []
    problems = nas.wake_each(nas.boxes, every=True)
    assert sorted(problems) == list(EVERY)
    assert all("no local network" in problem for problem in problems.values())


# --- the status screen's rows, which the API keeps ---------------------------


def test_the_rows_are_what_the_api_knows_of_each_box(nas, lan, here):
    lan.on("alpha", "beta").box("beta").ssh = "closed"
    lan.mounted = {ITS_MUSIC}
    here.mounted = {FILMS, PHOTOS}
    # This API is not running, and last looked before any of that was so.
    seen = nas.rows(look=True)
    assert seen.rows == (
        Row(box(nas, "alpha"), True, ADDRESSES["alpha"], True,
            (("films", False), ("music", True))),
        # A share the API's machine has no place for is not mounted there.
        Row(box(nas, "beta"), True, ADDRESSES["beta"], False, ((PHOTOS, False),)),
        Row(box(nas, "gamma"), False, ADDRESSES["gamma"], False, ()),
    )
    assert seen.problem is None


def test_the_rows_say_when_the_api_last_looked(nas):
    first = nas.rows()
    assert first.as_of > 0
    assert nas.rows().as_of == first.as_of


def test_asking_for_the_rows_asks_nothing_of_the_boxes(nas, lan, here):
    lan.on("alpha")
    nas.rows()
    looked = (lan.box("alpha").pings, lan.box("alpha").ssh_connections)
    lan.on("beta")
    for _ in range(3):
        seen = nas.rows()
    assert seen.rows[1].on is False
    assert (lan.box("alpha").pings, lan.box("alpha").ssh_connections) == looked
    assert here.wire == [] and lan.box("alpha").pings == looked[0]


def test_the_api_can_be_asked_to_look_again_first(nas, lan):
    nas.rows()
    lan.on("beta")
    assert nas.rows(look=True).rows[1].on is True


def test_shares_the_api_cannot_look_at_are_unknown_and_the_rows_say_why(nas, lan):
    def mounts_text():
        raise OSError("the mount helper on the host did not answer")
    lan.mounts_text = mounts_text
    lan.on("alpha")
    seen = nas.rows(look=True)
    assert "mount helper" in seen.problem
    assert seen.rows[0].on is True and seen.rows[0].shares is None


# --- shares: mounted on the machine the API runs on ------------------------


def test_mounting_is_done_by_the_api_on_its_own_machine(nas, lan, here):
    lan.on("alpha")
    assert nas.mount(box(nas, "alpha")) == Mounting(done=("films", "music"))
    assert lan.mounted == {ITS_FILMS, ITS_MUSIC}
    assert here.mounted == set()


def test_a_mount_that_fails_says_why_for_each_share(nas, lan):
    outcome = nas.mount(box(nas, "alpha"))
    assert outcome.done == ()
    assert outcome.failed == (("films", "alpha is not on"), ("music", "alpha is not on"))
    assert lan.mounted == set()


def test_unmounting_is_done_by_the_api_on_its_own_machine(nas, lan, here):
    lan.mounted = {ITS_FILMS, ITS_MUSIC}
    here.mounted = {FILMS, PHOTOS}
    assert nas.unmount(box(nas, "alpha")) == Mounting(done=("films", "music"))
    assert lan.mounted == set()
    assert here.mounted == {FILMS, PHOTOS}


def test_what_was_mounted_shows_in_the_rows_at_once(nas, lan):
    lan.on("alpha")
    assert nas.rows().rows[0].shares == (("films", False), ("music", False))
    nas.mount(box(nas, "alpha"))
    assert nas.rows().rows[0].shares == (("films", True), ("music", True))


# --- shut down ------------------------------------------------------------


def test_shutting_a_box_down_is_done_by_the_api(nas, lan):
    lan.on(*EVERY)
    assert nas.shut_down(box(nas, "beta")) == Outcome("shutting-down")
    assert on(lan) == ["alpha", "gamma"]


def test_a_boxs_shares_are_unmounted_on_both_machines_first(nas, lan, here):
    lan.on("alpha")
    here.mounted = {FILMS, PHOTOS}
    lan.mounted = {ITS_FILMS, ITS_MUSIC}
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "shutting-down"
    assert outcome.unmounted == ("films", "films (on animal.test)", "music (on animal.test)")
    assert here.mounted == {PHOTOS} and lan.mounted == set()
    assert here.left_hanging == set() and lan.left_hanging == set()
    assert on(lan) == []


def test_a_box_whose_share_will_not_unmount_here_is_left_on(nas, lan, here):
    lan.on("alpha")
    here.mounted = {FILMS, MUSIC}
    here.busy = {MUSIC}
    lan.mounted = {ITS_FILMS}
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "failed"
    assert "music" in outcome.detail and "busy" in outcome.detail
    assert outcome.unmounted == ("films",)
    assert on(lan) == ["alpha"]
    # Nor has the other machine been made to let go of its shares for nothing.
    assert lan.mounted == {ITS_FILMS}


def test_a_box_whose_share_will_not_unmount_there_is_left_on(nas, lan, here):
    lan.on("alpha")
    lan.mounted = {ITS_FILMS}
    lan.busy = {ITS_FILMS}
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "failed" and "busy" in outcome.detail
    assert on(lan) == ["alpha"]


def test_a_box_that_is_off_already_has_nothing_done_to_it(nas, here):
    here.mounted = {FILMS}
    assert nas.shut_down(box(nas, "alpha")) == Outcome("already-off")
    assert here.mounted == {FILMS}


def test_a_shutdown_the_box_refuses_says_why(nas, lan):
    lan.on("alpha").box("alpha").login = "denied"
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "failed" and "Permission denied" in outcome.detail
    assert on(lan) == ["alpha"]


def test_shutting_several_boxes_down_says_how_each_went(nas, lan, here):
    lan.on("alpha", "beta").box("beta").login = "denied"
    here.mounted = {FILMS}
    outcomes = nas.shut_down_each(nas.boxes, every=True)
    assert outcomes["alpha"] == Outcome("shutting-down", unmounted=("films",))
    assert outcomes["beta"].result == "failed"
    assert outcomes["gamma"] == Outcome("already-off")
    assert on(lan) == ["beta"]


def test_shutting_every_box_down_leaves_on_one_whose_share_is_stuck_here(nas, lan, here):
    lan.on(*EVERY)
    here.mounted = {PHOTOS}
    here.busy = {PHOTOS}
    outcomes = nas.shut_down_each(nas.boxes, every=True)
    assert outcomes["beta"].result == "failed"
    assert outcomes["alpha"].result == outcomes["gamma"].result == "shutting-down"
    assert on(lan) == ["beta"]


def test_shutting_some_boxes_down_leaves_the_rest_alone(nas, lan):
    lan.on(*EVERY)
    outcomes = nas.shut_down_each([box(nas, "alpha"), box(nas, "gamma")])
    assert sorted(outcomes) == ["alpha", "gamma"]
    assert on(lan) == ["beta"]


# --- when the API will not or cannot --------------------------------------


def test_a_key_the_api_does_not_know_gets_nothing_done(remote, api_keys, lan):
    nas = remote(key=api_keys.stranger)
    lan.on("beta")
    with pytest.raises(WakeError, match="refused"):
        nas.wake(box(nas, "alpha"))
    with pytest.raises(ApiError, match="refused"):
        nas.mount(box(nas, "beta"))
    outcome = nas.shut_down(box(nas, "beta"))
    assert outcome.result == "failed" and "refused" in outcome.detail
    assert on(lan) == ["beta"]


def test_looking_needs_no_key_at_all(remote, tmp_path, lan):
    lan.on("alpha")
    nas = remote(key=tmp_path / "no-such-key")
    assert nas.answering()["alpha"] is True
    assert nas.rows().rows[0].on is True


def test_without_the_key_nothing_is_asked_and_the_key_is_named(remote, tmp_path, lan):
    nas = remote(key=tmp_path / "no-such-key")
    with pytest.raises(WakeError, match="no-such-key"):
        nas.wake(box(nas, "alpha"))
    assert on(lan) == []


def unreachable(method, url, body, timeout):
    raise ApiError(f"could not reach the API at {API}: no route to host")


def test_an_api_that_cannot_be_reached_is_an_error_from_the_start(here, api_keys):
    with pytest.raises(ApiError, match="could not reach the API"):
        RemoteNas(Api(API, api_keys.known, send=unreachable), here)


def test_an_api_that_goes_away_fails_each_thing_asked_of_it(nas, here, lan):
    lan.on("alpha")
    here.mounted = {FILMS}
    nas.api.send = unreachable
    with pytest.raises(ApiError):
        nas.statuses()
    with pytest.raises(ApiError):
        nas.answering()
    with pytest.raises(WakeError, match="could not reach the API"):
        nas.wake(box(nas, "beta"))
    outcome = nas.shut_down(box(nas, "alpha"))
    assert outcome.result == "failed" and "could not reach the API" in outcome.detail
    # Nothing was unmounted for a shutdown that could not be asked for.
    assert here.mounted == {FILMS}
    with pytest.raises(ApiError):
        nas.rows()
    with pytest.raises(ApiError, match="could not reach the API"):
        nas.mount(box(nas, "alpha"))
    with pytest.raises(ApiError, match="could not reach the API"):
        nas.unmount(box(nas, "alpha"))


# --- over real HTTP, on this machine only ---------------------------------


class Canned(http.server.BaseHTTPRequestHandler):
    """Answers every request with whatever the test put in `answer`."""
    answer = (200, b"{}")

    def do_GET(self):
        status, body = self.answer
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *arguments):
        pass


@pytest.fixture
def canned():
    """A web server on this machine; gives its address and a way to set
    what it answers."""
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Canned)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def answer(status, body):
        Canned.answer = (status, body if isinstance(body, bytes) else json.dumps(body).encode())
    yield f"http://127.0.0.1:{server.server_address[1]}/nas", answer
    server.shutdown()
    server.server_close()


def test_an_answer_is_read(canned, api_keys):
    address, answer = canned
    answer(200, {"statuses": {"alpha": {"on": True}}})
    assert Api(address, api_keys.known).answering() == {"alpha": True}


@pytest.mark.parametrize(("status", "said"), [(404, "there is no box called nope"),
                                               (503, "the mount helper did not answer")])
def test_an_answer_that_is_an_error_is_raised_with_what_it_said(canned, api_keys, status, said):
    address, answer = canned
    answer(status, {"detail": said})
    with pytest.raises(ApiError, match=said):
        Api(address, api_keys.known).statuses()


@pytest.mark.parametrize(("status", "body"), [(200, b"<html>hello</html>"), (502, b"Bad Gateway"),
                                               (200, b"[1, 2]"), (200, b'{"other": 1}')])
def test_an_answer_that_is_not_the_apis_is_an_error_that_names_the_api(canned, api_keys, status, body):
    address, answer = canned
    answer(status, body)
    with pytest.raises(ApiError, match="127.0.0.1"):
        Api(address, api_keys.known).statuses()


def test_nothing_listening_is_an_error_that_names_the_api(canned, api_keys):
    address, _ = canned
    port = int(address.split(":")[2].split("/")[0])
    # The discard port, on this machine: nothing listens there.
    gone = address.replace(str(port), "9")
    with pytest.raises(ApiError, match="could not reach the API at http://127.0.0.1:9/nas"):
        Api(gone, api_keys.known).boxes()


def test_the_whole_way_over_http(lan, api_keys):
    """The real API on a real port of this machine, asked by the real client."""
    import uvicorn

    app = create_app(Nas(with_shares(), lan), Verifier(api_keys.signers))
    server = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=0, log_level="error"))
    thread = threading.Thread(target=server.run, daemon=True)
    thread.start()
    try:
        while not server.started:
            assert thread.is_alive()
            threading.Event().wait(0.01)
        port = server.servers[0].sockets[0].getsockname()[1]
        api = Api(f"http://127.0.0.1:{port}", api_keys.known)
        assert [box.name for box in api.boxes()] == list(EVERY)
        assert api.act("wake", "beta") == {"beta": {"ok": True, "detail": ""}}
        assert on(lan) == ["beta"]
        assert api.statuses(["beta"]) == {"beta": Status(True, ADDRESSES["beta"], True)}
        with pytest.raises(ApiError, match="refused"):
            Api(f"http://127.0.0.1:{port}", api_keys.stranger).act("shutdown", "beta")
        assert on(lan) == ["beta"]
    finally:
        server.should_exit = True
        thread.join(5)
