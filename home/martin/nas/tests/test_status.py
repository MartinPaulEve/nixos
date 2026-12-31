from conftest import ADDRESSES, MACS
from nasboxes.devices import Box
from nasboxes.nas import Nas, Status


def listed(addresses=True):
    return [Box(name, MACS[name], ADDRESSES[name] if addresses else None) for name in MACS]


def status(lan, name, addresses=True):
    return Nas(listed(addresses), lan).statuses()[name]


def test_every_box_has_a_status(lan):
    assert set(Nas(listed(), lan).statuses()) == {"alpha", "beta", "gamma"}


def test_only_the_boxes_asked_about_are_looked_at(lan):
    nas = Nas(listed(), lan)
    assert set(nas.statuses(nas.boxes[1:2])) == {"beta"}


def test_a_box_that_answers_ssh_is_on(lan):
    lan.on("alpha")
    assert status(lan, "alpha") == Status(on=True, address="192.168.7.10", ssh=True)


def test_a_box_that_refuses_ssh_is_on_without_it(lan):
    lan.on("alpha").box("alpha").ssh = "closed"
    assert status(lan, "alpha") == Status(on=True, address="192.168.7.10", ssh=False)


def test_a_box_that_only_answers_a_ping_is_on_without_ssh(lan):
    lan.on("alpha").box("alpha").ssh = "silent"
    assert status(lan, "alpha") == Status(on=True, address="192.168.7.10", ssh=False)


def test_a_box_that_answers_nothing_is_off(lan):
    assert status(lan, "alpha") == Status(on=False, address="192.168.7.10", ssh=False)


def test_boxes_are_told_apart(lan):
    lan.on("beta")
    found = Nas(listed(), lan).statuses()
    assert [found[name].on for name in ("alpha", "beta", "gamma")] == [False, True, False]


def test_without_an_address_in_the_file_a_box_is_found_by_its_mac(lan):
    lan.on("gamma")
    assert status(lan, "gamma", addresses=False) == Status(
        on=True, address="192.168.7.12", ssh=True)


def test_without_an_address_a_box_that_is_off_is_off(lan):
    found = status(lan, "gamma", addresses=False)
    assert not found.on and not found.ssh


def test_a_box_lingering_in_the_neighbour_table_after_going_off_is_off(lan):
    lan.box("gamma").lingers = True
    assert not status(lan, "gamma", addresses=False).on


def test_the_address_in_the_file_is_the_one_tried(lan):
    # Something else is at the address the file gives for alpha; alpha
    # itself has moved. The file is taken at its word.
    lan.on("alpha").box("alpha").address = "192.168.7.77"
    assert status(lan, "alpha") == Status(on=False, address="192.168.7.10", ssh=False)


def test_looking_twice_in_a_row_does_not_search_the_network_twice(lan):
    nas = Nas(listed(addresses=False), lan)
    nas.statuses()
    after_first = len(lan.wire)
    nas.statuses()
    assert after_first > 0
    assert len(lan.wire) == after_first


def test_the_network_is_searched_again_after_a_while(lan):
    nas = Nas(listed(addresses=False), lan)
    nas.statuses()
    after_first = len(lan.wire)
    lan.advance(120)
    lan.on("beta")
    assert nas.statuses()["beta"].on
    assert len(lan.wire) > after_first


def test_a_box_already_in_the_neighbour_table_is_found_without_a_search(lan):
    nas = Nas(listed(addresses=False), lan)
    nas.statuses()
    lan.on("beta").box("beta").heard = True
    assert nas.statuses()["beta"] == Status(on=True, address="192.168.7.11", ssh=True)


# --- a box found by its MAC address, looked for again ----------------------


def found_then_forgotten(lan, name="beta"):
    """A box that was found by a search, went off, and has come on again at
    the same address before another search is due: the neighbour table no
    longer has it."""
    nas = Nas(listed(addresses=False), lan)
    lan.on(name)
    assert nas.statuses()[name].on
    lan.box(name).on = False
    assert not nas.statuses()[name].on
    lan.box(name).heard = False
    lan.on(name)
    return nas


def test_a_box_is_tried_where_it_was_last_found_without_searching_the_network(lan):
    nas = found_then_forgotten(lan)
    sent = len(lan.wire)
    assert nas.statuses()["beta"] == Status(on=True, address="192.168.7.11", ssh=True)
    assert len(lan.wire) == sent


def test_a_ping_is_tried_where_the_box_was_last_found_too(lan):
    nas = found_then_forgotten(lan)
    sent = len(lan.wire)
    assert nas.answering()["beta"] is True
    assert len(lan.wire) == sent


def test_a_box_found_by_ping_alone_is_remembered_as_well(lan):
    nas = Nas(listed(addresses=False), lan)
    lan.on("beta")
    assert nas.answering()["beta"] is True
    lan.box("beta").on = False
    nas.answering()
    lan.box("beta").heard = False
    lan.on("beta")
    assert nas.answering()["beta"] is True


def test_a_box_that_has_gone_off_keeps_the_address_it_was_last_found_at(lan):
    nas = Nas(listed(addresses=False), lan)
    lan.on("beta")
    nas.statuses()
    lan.box("beta").on = False
    assert nas.statuses()["beta"] == Status(on=False, address="192.168.7.11", ssh=False)
    # One that has never been found has none.
    assert nas.statuses()["alpha"] == Status(on=False, address=None, ssh=False)


def given_away(lan):
    """beta was found, and has gone off; the address it had has since been
    given to something else, which is on."""
    nas = Nas(listed(addresses=False), lan)
    lan.on("beta")
    assert nas.statuses()["beta"].on
    lan.box("beta").on = False
    lan.box("beta").address = "192.168.7.99"
    lan.box("alpha").address = "192.168.7.11"
    # This machine has talked to it there, so it is in the neighbour table.
    lan.on("alpha").box("alpha").heard = True
    return nas


def test_something_else_where_a_box_was_last_found_is_not_the_box(lan):
    nas = given_away(lan)
    found = nas.statuses()
    assert not found["beta"].on and not found["beta"].ssh
    assert found["alpha"] == Status(on=True, address="192.168.7.11", ssh=True)
    # Nor is the box said to be at that address any more.
    assert nas.statuses()["beta"].address is None


def test_something_else_where_a_box_was_last_found_does_not_answer_a_ping_for_it(lan):
    nas = given_away(lan)
    assert nas.answering() == {"alpha": True, "beta": False, "gamma": False}


def test_the_box_is_found_again_where_it_has_moved_to_at_the_next_search(lan):
    nas = given_away(lan)
    nas.statuses()
    lan.on("beta")
    lan.advance(120)
    assert nas.statuses()["beta"] == Status(on=True, address="192.168.7.99", ssh=True)


# --- how often the network is searched -------------------------------------


def test_whoever_looks_often_can_have_the_network_searched_seldom(lan):
    nas = Nas(listed(addresses=False), lan)
    nas.answering(search_every=300)
    after_first = len(lan.wire)
    assert after_first > 0
    for _ in range(4):
        lan.advance(60)
        nas.answering(search_every=300)
        nas.statuses(search_every=300)
    assert len(lan.wire) == after_first
    lan.advance(120)
    lan.on("beta")
    assert nas.answering(search_every=300)["beta"] is True
    assert len(lan.wire) > after_first


def test_someone_asking_has_the_network_searched_sooner_than_that(lan):
    nas = Nas(listed(addresses=False), lan)
    nas.answering(search_every=300)
    after_first = len(lan.wire)
    lan.advance(60)
    lan.on("beta")
    assert nas.statuses()["beta"].on
    assert len(lan.wire) > after_first


# --- the lighter look: does it answer a ping ------------------------------


def answering(lan, addresses=True):
    return Nas(listed(addresses), lan).answering()


def test_a_box_that_is_on_answers_and_one_that_is_off_does_not(lan):
    lan.on("beta")
    assert answering(lan) == {"alpha": False, "beta": True, "gamma": False}


def test_only_the_boxes_asked_about_are_pinged(lan):
    lan.on("alpha", "beta")
    nas = Nas(listed(), lan)
    assert nas.answering(nas.boxes[1:2]) == {"beta": True}
    assert lan.box("alpha").pings == 0


def test_asking_whether_a_box_answers_leaves_its_ssh_port_alone(lan):
    lan.on("alpha", "beta", "gamma")
    answering(lan)
    assert [lan.box(name).ssh_connections for name in MACS] == [0, 0, 0]


def test_a_box_answers_whatever_its_ssh_port_does(lan):
    lan.on("alpha", "beta")
    lan.box("alpha").ssh = "closed"
    lan.box("beta").ssh = "silent"
    assert answering(lan) == {"alpha": True, "beta": True, "gamma": False}


def test_without_an_address_in_the_file_a_box_is_pinged_where_its_mac_is(lan):
    lan.on("gamma")
    assert answering(lan, addresses=False) == {"alpha": False, "beta": False, "gamma": True}
