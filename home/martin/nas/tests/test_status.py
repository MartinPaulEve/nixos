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
