"""What can be done with the boxes: wake them, look at them, shut them down.

Everything here reaches the network through a `lan` object (lan.py), which
is the only part that touches it. The tests hand in a made-up one.
"""

import ipaddress
import json
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass

# Where a wake-up packet is sent: the "discard" port, by convention. The box
# is off, so nothing is listening; its network card only looks for the
# pattern going by.
WAKE_PORT = 9
SSH_PORT = 22

# A network larger than this (a /22) is not searched for a MAC address:
# that is a home network's size several times over, and anything bigger is
# something else (a container bridge, say).
LARGEST_SEARCHED = 1024
# How long to leave between two searches of the network, in seconds, and how
# long the neighbour table is given to fill in after one.
SEARCH_EVERY = 30.0
SEARCH_WAIT = 1.0

# Printed by a login before it shuts the box down, so that a connection the
# shutdown itself cuts short can be told from one that never got in.
REACHED = "nasboxes: logged in"
# Run on the box. Root shuts it down outright; anyone else needs sudo to let
# them run shutdown without asking for a password (-n: nothing here could
# type one, so sudo is to say so instead of asking).
SHUTDOWN = (
    f'echo "{REACHED}"; '
    'if [ "$(id -u)" -eq 0 ]; then shutdown -h now; else sudo -n shutdown -h now; fi'
)


class WakeError(Exception):
    """No wake-up packet could be sent."""


@dataclass(frozen=True)
class Status:
    on: bool
    address: str | None = None
    ssh: bool = False


@dataclass(frozen=True)
class Outcome:
    """How a shutdown went: "shutting-down", "already-off" or "failed"."""
    result: str
    detail: str = ""


def magic_packet(mac):
    """The Wake-on-LAN packet for a MAC address."""
    return b"\xff" * 6 + bytes.fromhex(mac.replace(":", "")) * 16


def local_networks(interfaces_json):
    """The networks this machine is on that a broadcast can go out on.

    From `ip -json -4 address show`. Loopback and Tailscale have no
    broadcast address and so are not among them; nor is an interface that
    is down, whose network a packet would not reach.
    """
    networks = []
    for interface in json.loads(interfaces_json):
        if interface.get("operstate") == "DOWN":
            continue
        for info in interface.get("addr_info", []):
            if info.get("family", "inet") == "inet" and "broadcast" in info:
                networks.append(ipaddress.ip_network(
                    f"{info['local']}/{info['prefixlen']}", strict=False))
    return networks


def addresses_of(mac, neighbours_json):
    """The addresses the neighbour table has against a MAC address.

    From `ip -json -4 neighbour show`. An address nobody answered for is in
    there too, without a MAC address, and matches nothing.
    """
    return [
        entry["dst"] for entry in json.loads(neighbours_json)
        if entry.get("lladdr", "").lower() == mac
    ]


class Nas:
    def __init__(self, boxes, lan):
        self.boxes = list(boxes)
        self.lan = lan
        self._searched_at = None

    # --- wake -----------------------------------------------------------

    def wake(self, box):
        """Broadcast the box's wake-up packet on every local network."""
        networks = local_networks(self.lan.interfaces_json())
        if not networks:
            raise WakeError("this machine is on no local network to send it on")
        problems = []
        for network in networks:
            try:
                self.lan.send(magic_packet(box.mac), str(network.broadcast_address), WAKE_PORT)
            except OSError as problem:
                problems.append(str(problem))
        if len(problems) == len(networks):
            raise WakeError("; ".join(problems))

    # --- status ---------------------------------------------------------

    def statuses(self, boxes=None):
        """Whether each box is on, by name."""
        boxes = self.boxes if boxes is None else list(boxes)
        candidates = self._candidates(boxes)
        with ThreadPoolExecutor(max_workers=max(len(boxes), 1)) as pool:
            found = pool.map(lambda box: self._look_at(candidates[box.name]), boxes)
            return {box.name: status for box, status in zip(boxes, found)}

    def answering(self, boxes=None):
        """Whether each box answers a ping, by name.

        The light way of telling whether a box is on, for asking often: its
        ssh port is left alone.
        """
        boxes = self.boxes if boxes is None else list(boxes)
        candidates = self._candidates(boxes)
        with ThreadPoolExecutor(max_workers=max(len(boxes), 1)) as pool:
            found = pool.map(
                lambda box: any(self.lan.ping(address) for address in candidates[box.name]),
                boxes)
            return {box.name: answers for box, answers in zip(boxes, found)}

    def _candidates(self, boxes):
        """For each box, the local addresses it might be at.

        The one the devices file gives, if it gives one. Otherwise whatever
        the neighbour table has against its MAC address, after sending a
        packet to every address on the local networks if it has nothing:
        the table only knows the machines this one has talked to, and one
        packet each is enough to make it ask after them all.
        """
        unlisted = [box for box in boxes if box.address is None]

        def found():
            table = self.lan.neighbours_json() if unlisted else "[]"
            return {box.name: addresses_of(box.mac, table) for box in unlisted}

        candidates = found()
        if any(not addresses for addresses in candidates.values()) and self._search_due():
            self._search()
            candidates = found()
        candidates.update({box.name: [box.address] for box in boxes if box.address})
        return candidates

    def _search_due(self):
        return (self._searched_at is None
                or self.lan.monotonic() - self._searched_at >= SEARCH_EVERY)

    def _search(self):
        self._searched_at = self.lan.monotonic()
        for network in local_networks(self.lan.interfaces_json()):
            if network.num_addresses > LARGEST_SEARCHED:
                continue
            for host in network.hosts():
                try:
                    self.lan.send(b"", str(host), WAKE_PORT)
                except OSError:
                    pass
        self.lan.sleep(SEARCH_WAIT)

    def _look_at(self, addresses):
        """On if something answers at one of the addresses.

        The neighbour table goes on listing a box for a while after it has
        gone off, so being in it is not enough: the box has to answer.
        """
        for address in addresses:
            answer = self.lan.tcp_probe(address, SSH_PORT)
            if answer == "open":
                return Status(on=True, address=address, ssh=True)
            if answer == "closed" or self.lan.ping(address):
                return Status(on=True, address=address, ssh=False)
        return Status(on=False, address=addresses[0] if len(addresses) == 1 else None)

    # --- shut down ------------------------------------------------------

    def shut_down(self, box):
        """Log in to the box at its local address and shut it down."""
        status = self.statuses([box])[box.name]
        if not status.on:
            return Outcome("already-off")
        done = self.lan.run([
            "ssh",
            # Nothing here can answer a question, so none may be asked.
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=5",
            # The box's name picks up whatever ~/.ssh/config says about it
            # (the user, the key); the address it gives there, which is its
            # Tailscale one, is replaced with the local one.
            "-o", f"HostName={status.address}",
            # The box's key is remembered under its name, not under an
            # address that may change: taken on trust the first time, and
            # checked from then on.
            "-o", f"HostKeyAlias={box.name}",
            "-o", "StrictHostKeyChecking=accept-new",
            # ~/.ssh/config forwards the ssh agent to some of these names,
            # which is for logging in by hand. Powering a box off needs no
            # agent on it, and this login goes to whatever answers at an
            # address on the local network, so nothing is forwarded.
            "-o", "ForwardAgent=no",
            "-o", "ClearAllForwardings=yes",
            box.name,
            SHUTDOWN,
        ], timeout=60)
        # 255 is ssh's own status, for a connection that ended without the
        # command's: here, by the box going down.
        if REACHED in done.stdout and done.returncode in (0, 255):
            return Outcome("shutting-down")
        said = [line.strip() for line in done.stderr.splitlines() if line.strip()]
        return Outcome("failed", said[-1] if said else f"ssh ended with status {done.returncode}")
