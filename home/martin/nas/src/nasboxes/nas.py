"""What can be done with the boxes: wake them, look at them, shut them down.

Everything here reaches the network through a `lan` object (lan.py), which
is the only part that touches it. The tests hand in a made-up one.
"""

import ipaddress
import json
import re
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
class Share:
    """One of a box's mountpoints: as the devices file names it, where that
    is on this machine (None if nowhere), and whether it is mounted."""
    name: str
    path: str | None
    mounted: bool


@dataclass(frozen=True)
class Mounting:
    """How mounting or unmounting a box's shares went: the names of those
    it was done for, and why not for each of the rest."""
    done: tuple = ()
    failed: tuple = ()


@dataclass(frozen=True)
class Outcome:
    """How a shutdown went: "shutting-down", "already-off" or "failed".

    With it, why it failed, and the shares that were unmounted first.
    """
    result: str
    detail: str = ""
    unmounted: tuple = ()


def magic_packet(mac):
    """The Wake-on-LAN packet for a MAC address."""
    return b"\xff" * 6 + bytes.fromhex(mac.replace(":", "")) * 16


def local_networks(interfaces_json):
    """The networks this machine is on that a broadcast can go out on.

    From `ip -json -4 address show`. Loopback and Tailscale are not
    broadcast interfaces and so are not among them; nor is an interface
    that is down, whose network a packet would not reach, nor a link to a
    single other machine (a /31 or /32). An interface need not have a
    broadcast address written against it: one given its address by hand
    often has not, and the kernel broadcasts to the last address of the
    network all the same.
    """
    networks = []
    for interface in json.loads(interfaces_json):
        if interface.get("operstate") == "DOWN" or "BROADCAST" not in interface.get("flags", []):
            continue
        for info in interface.get("addr_info", []):
            if info.get("family", "inet") == "inet" and info["prefixlen"] < 31:
                networks.append(ipaddress.ip_network(
                    f"{info['local']}/{info['prefixlen']}", strict=False))
    return networks


def mounted_paths(mounts_text):
    """Every mountpoint in use, from /proc/self/mounts.

    The second field of each line, in which a space (and anything else that
    would break the line up) is written as a backslash and three octal digits.
    """
    paths = set()
    for line in mounts_text.splitlines():
        fields = line.split()
        if len(fields) >= 2:
            paths.add(re.sub(r"\\([0-7]{3})", lambda code: chr(int(code.group(1), 8)), fields[1]))
    return paths


def _reason(done, program):
    """Why a mount or unmount failed: the first thing it said.

    mount.cifs follows its reason with a line pointing at its manual, so
    the first line is the one worth showing, not the last.
    """
    said = [line.strip() for line in done.stderr.splitlines() if line.strip()]
    return said[0] if said else f"{program} ended with status {done.returncode}"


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
    def __init__(self, boxes, lan, slots=None):
        self.boxes = list(boxes)
        self.lan = lan
        self.slots = dict(slots or {})
        self._searched_at = None
        # Where each box without an address in the devices file was last
        # found, by name.
        self._last_found = {}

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

    def statuses(self, boxes=None, search_every=None):
        """Whether each box is on, by name.

        `search_every` is how long to leave between two searches of the
        network for boxes without an address (SEARCH_EVERY if not given):
        longer, for whoever looks all the time.
        """
        boxes = self.boxes if boxes is None else list(boxes)
        candidates, recalled = self._candidates(boxes, search_every)
        with ThreadPoolExecutor(max_workers=max(len(boxes), 1)) as pool:
            found = pool.map(lambda box: self._look_at(candidates[box.name]), boxes)
            statuses = {box.name: status for box, status in zip(boxes, found)}
        answered = {box.name: statuses[box.name].address for box in boxes if statuses[box.name].on}
        for name in self._settle(boxes, answered, recalled):
            statuses[name] = Status(on=False)
        return statuses

    def answering(self, boxes=None, search_every=None):
        """Whether each box answers a ping, by name.

        The light way of telling whether a box is on, for asking often: its
        ssh port is left alone.
        """
        boxes = self.boxes if boxes is None else list(boxes)
        candidates, recalled = self._candidates(boxes, search_every)

        def answers_at(box):
            return next((address for address in candidates[box.name]
                         if self.lan.ping(address)), None)

        with ThreadPoolExecutor(max_workers=max(len(boxes), 1)) as pool:
            found = dict(zip((box.name for box in boxes), pool.map(answers_at, boxes)))
        answered = {name: address for name, address in found.items() if address is not None}
        mistaken = self._settle(boxes, answered, recalled)
        return {box.name: box.name in answered and box.name not in mistaken for box in boxes}

    def _settle(self, boxes, answered, recalled):
        """Remember where each box without a listed address answered; gives
        back the names of those that did not, whatever answered for them.

        An address a box was last found at may have been given to something
        else since. Whatever answers there is in the neighbour table by now,
        under its own MAC address: if that is not the box's, the box is not
        there, and the address is forgotten.
        """
        table = self.lan.neighbours_json() if recalled & set(answered) else "[]"
        mistaken = set()
        for box in boxes:
            if box.address is not None or box.name not in answered:
                continue
            if box.name in recalled and answered[box.name] not in addresses_of(box.mac, table):
                mistaken.add(box.name)
                self._last_found.pop(box.name, None)
            else:
                self._last_found[box.name] = answered[box.name]
        return mistaken

    def _candidates(self, boxes, search_every=None):
        """For each box, the local addresses it might be at.

        The one the devices file gives, if it gives one. Otherwise whatever
        the neighbour table has against its MAC address, after sending a
        packet to every address on the local networks if it has nothing:
        the table only knows the machines this one has talked to, and one
        packet each is enough to make it ask after them all. Failing that
        too, the address the box was last found at: a box mostly comes back
        where it was, and trying there costs one packet where a search of
        the network costs hundreds.
        """
        unlisted = [box for box in boxes if box.address is None]

        def found():
            table = self.lan.neighbours_json() if unlisted else "[]"
            return {box.name: addresses_of(box.mac, table) for box in unlisted}

        candidates = found()
        if any(not addresses for addresses in candidates.values()) \
                and self._search_due(SEARCH_EVERY if search_every is None else search_every):
            self._search()
            candidates = found()
        recalled = set()
        for box in unlisted:
            if not candidates[box.name] and box.name in self._last_found:
                candidates[box.name] = [self._last_found[box.name]]
                recalled.add(box.name)
        candidates.update({box.name: [box.address] for box in boxes if box.address})
        return candidates, recalled

    def _search_due(self, every):
        return (self._searched_at is None
                or self.lan.monotonic() - self._searched_at >= every)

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

    # --- shares ---------------------------------------------------------

    def shares(self, box):
        """The box's mountpoints on this machine, and which are mounted."""
        return self.shares_of([box])[box.name]

    def shares_of(self, boxes=None):
        """The same for several boxes, by name, with one look at what is
        mounted between them."""
        mounted = mounted_paths(self.lan.mounts_text())
        found = {}
        for box in self.boxes if boxes is None else boxes:
            found[box.name] = []
            for name in box.mountpoints:
                # A full path is itself; anything else is a slot of the
                # private mounts file, which may not have it on this machine.
                path = name if name.startswith("/") else self.slots.get(name.lower())
                found[box.name].append(
                    Share(name, path, path is not None and path.rstrip("/") in mounted))
        return found

    def mount(self, box):
        """Mount each of the box's shares that is not mounted yet.

        Each is mounted as /etc/fstab has it (`mount <mountpoint>`), which
        the `user` option there lets martin do. Nothing is tried while the
        box does not answer: a mount of a share whose server is not there
        only waits a long time to fail.
        """
        wanted = [share for share in self.shares(box) if not share.mounted]
        on = bool(wanted) and self.answering([box])[box.name]
        done, failed = [], []
        for share in wanted:
            if share.path is None:
                failed.append((share.name, "this machine's mounts file has no mountpoint for it"))
            elif not on:
                failed.append((share.name, f"{box.name} is not on"))
            else:
                result = self.lan.run(["mount", share.path], timeout=45)
                if result.returncode == 0:
                    done.append(share.name)
                else:
                    failed.append((share.name, _reason(result, "mount")))
        return Mounting(tuple(done), tuple(failed))

    def unmount(self, box):
        """Unmount each of the box's shares that is mounted."""
        done, failed = [], []
        for share in self.shares(box):
            if not share.mounted:
                continue
            result = self.lan.run(["umount", share.path], timeout=45)
            if result.returncode == 0:
                done.append(share.name)
            else:
                failed.append((share.name, _reason(result, "umount")))
        return Mounting(tuple(done), tuple(failed))

    # --- shut down ------------------------------------------------------

    def shut_down(self, box):
        """Log in to the box at its local address and shut it down.

        Its shares are unmounted from this machine first: one left mounted
        would go on pointing at a server that is no longer there, and hold
        up whatever next looks at it. If one will not unmount, the box is
        left on.
        """
        status = self.statuses([box])[box.name]
        if not status.on:
            return Outcome("already-off")
        unmounting = self.unmount(box)
        if unmounting.failed:
            stuck = "; ".join(f"{name}: {why}" for name, why in unmounting.failed)
            return Outcome(
                "failed", f"left on, as its shares would not unmount ({stuck})",
                unmounting.done)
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
            return Outcome("shutting-down", unmounted=unmounting.done)
        said = [line.strip() for line in done.stderr.splitlines() if line.strip()]
        return Outcome(
            "failed", said[-1] if said else f"ssh ended with status {done.returncode}",
            unmounting.done)
