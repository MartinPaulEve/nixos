import html
import re
import time

import pytest
from conftest import ADDRESSES, API, MACS
from nasboxes.client import ApiError
from nasboxes.devices import Box
from nasboxes.tui import StatusApp
from textual.widgets import DataTable


def app_for(remote, refresh_every=3600):
    """The screen on a machine somewhere else, with the API in front of the
    made-up network (the `remote` fixture)."""
    # Unless a test is about it, no refreshing on a timer: a test looks
    # when it has done something.
    return StatusApp(remote(), refresh_every=refresh_every)


async def settle(app, pilot):
    """Wait for whatever the app set going to finish and be drawn."""
    for _ in range(3):
        await pilot.pause()
        await app.workers.wait_for_complete()
    await pilot.pause()


async def eventually(app, pilot, holds, within=5.0):
    """Wait, for a while, for something to become true of the screen."""
    deadline = time.monotonic() + within
    while time.monotonic() < deadline:
        await settle(app, pilot)
        if holds():
            return True
        await pilot.pause(0.05)
    return holds()


def rows(app):
    """What the table shows: for each box, the text of its row."""
    table = app.screen_stack[0].query_one(DataTable)
    shown = {}
    for index in range(table.row_count):
        cells = [str(cell) for cell in table.get_row_at(index)]
        shown[cells[0]] = cells
    return shown


def state(app, name):
    return rows(app)[name][1]


def drawn(app):
    """Everything on the screen as it is actually drawn, as plain text."""
    picture = app.export_screenshot()
    pieces = re.findall(r"<text[^>]*>(.*?)</text>", picture, flags=re.DOTALL)
    return html.unescape(" ".join(pieces)).replace("\xa0", " ")


def message(app):
    return str(app.screen_stack[0].query_one("#message").render())


async def test_there_is_a_row_for_each_box_with_its_state(lan, remote):
    lan.on("beta")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        assert list(rows(app)) == ["alpha", "beta", "gamma"]
        assert [state(app, name) for name in MACS] == ["off", "on", "off"]
        assert "192.168.7.11" in rows(app)["beta"]
        assert MACS["beta"] in rows(app)["beta"]


async def test_r_looks_again(lan, remote):
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        assert state(app, "alpha") == "off"
        lan.on("alpha")
        await pilot.press("r")
        await settle(app, pilot)
        assert state(app, "alpha") == "on"


# --- keeping up to date on its own ------------------------------------------


def test_left_alone_it_looks_every_fifteen_seconds(remote):
    assert StatusApp(remote()).refresh_every == 15


async def test_a_box_coming_on_is_noticed_without_a_key_being_pressed(lan, remote):
    app = app_for(remote, refresh_every=0.1)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        assert state(app, "alpha") == "off"
        lan.on("alpha")
        assert await eventually(app, pilot, lambda: state(app, "alpha") == "on")
        # The rest of its row is brought up to date with it.
        assert rows(app)["alpha"][2:4] == ["192.168.7.10", "yes"]


async def test_a_box_going_off_is_noticed_without_a_key_being_pressed(lan, remote):
    lan.on("alpha", "beta")
    app = app_for(remote, refresh_every=0.1)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        assert state(app, "beta") == "on"
        lan.box("beta").on = False
        assert await eventually(app, pilot, lambda: state(app, "beta") == "off")
        assert rows(app)["beta"][3] == ""
        assert state(app, "alpha") == "on"


async def test_keeping_up_to_date_is_done_by_ping_and_leaves_ssh_alone(lan, remote):
    lan.on("alpha")
    app = app_for(remote, refresh_every=0.05)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        looked_at_first = lan.box("alpha").ssh_connections
        pinged_at_first = lan.box("alpha").pings
        # Long enough for it to have looked again several times.
        assert await eventually(
            app, pilot, lambda: lan.box("alpha").pings >= pinged_at_first + 3)
        assert lan.box("alpha").ssh_connections == looked_at_first
        assert state(app, "alpha") == "on"


async def test_only_a_box_whose_state_changed_has_its_ssh_port_tried(lan, remote):
    lan.on("alpha")
    app = app_for(remote, refresh_every=0.1)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        alpha_before = lan.box("alpha").ssh_connections
        lan.on("beta")
        assert await eventually(app, pilot, lambda: rows(app)["beta"][3] == "yes")
        assert lan.box("alpha").ssh_connections == alpha_before


async def test_w_wakes_the_selected_box(lan, remote):
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("down", "w")
        await settle(app, pilot)
        assert [lan.box(name).on for name in MACS] == [False, True, False]
        assert state(app, "beta") == "on"
        assert "beta" in message(app)


async def test_s_then_y_shuts_the_selected_box_down(lan, remote):
    lan.on("alpha", "beta", "gamma")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("down", "down", "s")
        await settle(app, pilot)
        await pilot.press("y")
        await settle(app, pilot)
        assert [lan.box(name).on for name in MACS] == [True, True, False]
        assert state(app, "gamma") == "off"
        assert "gamma" in message(app)


async def test_s_asks_a_question_that_can_be_read_and_says_how_to_answer(lan, remote):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        shown = " ".join(drawn(app).split())
        assert "Shut alpha down?" in shown
        assert "y to shut it down" in shown
        assert "n to leave it on" in shown


@pytest.mark.parametrize("key", ["n", "N", "escape", "q"])
async def test_the_question_goes_away_without_a_shutdown(lan, remote, key):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press(key)
        await settle(app, pilot)
        assert app.is_running
        assert "Shut alpha down?" not in " ".join(drawn(app).split())
        assert lan.box("alpha").on
        assert "left on" in message(app)


async def test_capital_y_answers_yes_too(lan, remote):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press("Y")
        await settle(app, pilot)
        assert not lan.box("alpha").on


async def test_what_is_happening_is_said_while_a_shutdown_is_under_way(lan, remote):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press("y")
        await settle(app, pilot)
        assert "alpha" in message(app) and "shutting down" in message(app)


async def test_s_then_n_leaves_the_box_on(lan, remote):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press("n")
        await settle(app, pilot)
        assert lan.box("alpha").on
        assert state(app, "alpha") == "on"


async def test_nothing_is_shut_down_before_the_question_is_answered(lan, remote):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        assert lan.box("alpha").on


async def test_a_shutdown_that_fails_says_why(lan, remote):
    lan.on("alpha").box("alpha").login = "sudo-password"
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press("y")
        await settle(app, pilot)
        assert lan.box("alpha").on
        assert "password" in message(app)


async def test_a_wake_that_fails_says_why_word_for_word(lan, remote):
    # Square brackets, which a screen might take for formatting.
    lan.unreachable = "no route to [fe80::1%eth0] [/via]"
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("w")
        await settle(app, pilot)
        assert "[Errno 101] no route to [fe80::1%eth0] [/via]" in message(app)


# --- shares -----------------------------------------------------------------

FILMS = "/home/martin/mounts/shares/films"
MUSIC = "/home/martin/mounts/shares/music"
PHOTOS = "/home/martin/mounts/my photos"


ITS_FILMS = "/srv/shares/films"


def app_with_shares(remote, here, refresh_every=3600):
    """alpha serves two shares, beta one, gamma none: mounted, when they
    are, on the machine the screen is on."""
    here.fstab = {FILMS: "alpha", MUSIC: "alpha", PHOTOS: "beta"}
    boxes = [
        Box("alpha", MACS["alpha"], ADDRESSES["alpha"], ("films", "music")),
        Box("beta", MACS["beta"], ADDRESSES["beta"], (PHOTOS,)),
        Box("gamma", MACS["gamma"], ADDRESSES["gamma"]),
    ]
    nas = remote(boxes, slots={"films": FILMS, "music": MUSIC}, its_slots={"films": ITS_FILMS})
    return StatusApp(nas, refresh_every=refresh_every)


def mounted(app, name):
    return rows(app)[name][4]


async def test_each_row_says_how_many_of_the_boxs_shares_are_mounted(lan, remote, here):
    lan.on("alpha")
    here.mounted = {MUSIC}
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        assert [mounted(app, name) for name in MACS] == ["1 of 2", "0 of 1", ""]


async def test_m_mounts_the_selected_boxs_shares(lan, remote, here):
    lan.on("alpha", "beta")
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("m")
        await settle(app, pilot)
        assert here.mounted == {FILMS, MUSIC}
        assert [mounted(app, name) for name in MACS] == ["2 of 2", "0 of 1", ""]
        assert "alpha" in message(app) and "mounted films, music" in message(app)


async def test_u_unmounts_the_selected_boxs_shares(lan, remote, here):
    lan.on("alpha", "beta")
    here.mounted = {FILMS, MUSIC, PHOTOS}
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("u")
        await settle(app, pilot)
        assert here.mounted == {PHOTOS}
        assert [mounted(app, name) for name in MACS] == ["0 of 2", "1 of 1", ""]
        assert "alpha" in message(app) and "unmounted films, music" in message(app)


async def test_m_for_a_box_that_is_off_mounts_nothing_and_says_so(lan, remote, here):
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("m")
        await settle(app, pilot)
        assert here.mounted == set()
        assert "not on" in message(app)


async def test_a_share_that_will_not_mount_says_why(lan, remote, here):
    lan.on("alpha")
    here.refuses = {FILMS: "mount error(13): Permission denied"}
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("m")
        await settle(app, pilot)
        assert mounted(app, "alpha") == "1 of 2"
        assert "mounted music" in message(app)
        assert "films: mount error(13): Permission denied" in message(app)


async def test_m_and_u_for_a_box_with_no_shares_say_so(lan, remote, here):
    lan.on("gamma")
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("down", "down", "m")
        await settle(app, pilot)
        assert "gamma" in message(app) and "no mountpoints" in message(app)
        await pilot.press("u")
        await settle(app, pilot)
        assert "gamma" in message(app) and "no mountpoints" in message(app)


async def test_shutting_a_box_down_from_the_screen_unmounts_its_shares_first(lan, remote, here):
    lan.on("alpha")
    here.mounted = {FILMS, MUSIC}
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press("y")
        await settle(app, pilot)
        assert here.mounted == set() and here.left_hanging == set()
        assert not lan.box("alpha").on
        assert mounted(app, "alpha") == "0 of 2"
        assert "unmounted films, music" in message(app) and "shutting down" in message(app)


async def test_what_is_mounted_is_kept_up_to_date_without_a_key_being_pressed(lan, remote, here):
    lan.on("alpha")
    app = app_with_shares(remote, here, refresh_every=0.1)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        assert mounted(app, "alpha") == "0 of 2"
        here.mounted = {FILMS}
        assert await eventually(app, pilot, lambda: mounted(app, "alpha") == "1 of 2")


async def test_q_quits(lan, remote, here):
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("q")
        await settle(app, pilot)
    assert not app.is_running


# --- the API ------------------------------------------------------------------


async def test_the_other_machines_shares_are_unmounted_too_and_the_screen_says_so(lan, remote, here):
    lan.on("alpha")
    lan.fstab = {ITS_FILMS: "alpha"}
    lan.mounted = {ITS_FILMS}
    here.mounted = {MUSIC}
    app = app_with_shares(remote, here)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("s")
        await settle(app, pilot)
        await pilot.press("y")
        await settle(app, pilot)
        assert lan.mounted == set() and here.mounted == set()
        assert not lan.box("alpha").on
        assert "unmounted music, films (on animal.test)" in message(app)


async def test_the_screen_does_nothing_on_the_network_it_is_on(lan, remote, here):
    lan.on("alpha")
    app = app_for(remote, refresh_every=0.05)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("down", "w")
        assert await eventually(app, pilot, lambda: state(app, "beta") == "on")
        assert here.wire == []


def unreachable(method, url, body, timeout):
    raise ApiError(f"could not reach the API at {API}: no route to host")


async def test_the_screen_outlives_the_api_going_away_and_says_what_is_wrong(lan, remote):
    lan.on("alpha")
    app = app_for(remote)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        app.nas.api.send = unreachable
        await pilot.press("r")
        await settle(app, pilot)
        assert app.is_running
        assert "could not reach the API" in message(app)
        # What it last knew is still shown.
        assert state(app, "alpha") == "on"
        await pilot.press("w")
        await settle(app, pilot)
        assert app.is_running
        assert "could not reach the API" in message(app)


async def test_a_key_the_api_does_not_know_wakes_nothing_and_the_screen_says_so(lan, remote, api_keys):
    app = StatusApp(remote(key=api_keys.stranger), refresh_every=3600)
    async with app.run_test() as pilot:
        await settle(app, pilot)
        await pilot.press("w")
        await settle(app, pilot)
        assert not lan.box("alpha").on
        assert "refused" in message(app)
