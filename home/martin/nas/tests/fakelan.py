"""A made-up local network, standing in for the real one in every test.

It has the same methods as nasboxes.lan.Lan, and behind them a handful of
boxes that behave as real ones do: a wake-up packet for a box's MAC address,
broadcast on the network the box is on, turns it on; a shutdown that gets as
far as running `poweroff` on it as root turns it off. Nothing leaves the
machine the tests run on.

What a login runs really is run, by sh, against stand-ins for the three
programs it can call on a box (id, sudo, poweroff), so that a test finds out
what a command would do there and not merely how it is spelled.
"""

import ipaddress
import json
import subprocess
from dataclasses import dataclass, field
from types import SimpleNamespace

ETHERNET = {
    "ifname": "eth0",
    "flags": ["BROADCAST", "MULTICAST", "UP", "LOWER_UP"],
    "operstate": "UP",
    "addr_info": [{
        "family": "inet", "local": "192.168.7.2", "prefixlen": 24,
        "broadcast": "192.168.7.255", "scope": "global", "label": "eth0",
    }],
}
SECOND_ETHERNET = {
    "ifname": "eth1",
    "flags": ["BROADCAST", "MULTICAST", "UP", "LOWER_UP"],
    "operstate": "UP",
    "addr_info": [{
        "family": "inet", "local": "10.20.30.2", "prefixlen": 24,
        "broadcast": "10.20.30.255", "scope": "global", "label": "eth1",
    }],
}
# An address given by hand, as `ip address add 192.168.9.2/24` leaves it: the
# interface can broadcast, but no broadcast address is written against it.
STATIC_ETHERNET = {
    "ifname": "eth2",
    "flags": ["BROADCAST", "MULTICAST", "UP", "LOWER_UP"],
    "operstate": "UP",
    "addr_info": [{
        "family": "inet", "local": "192.168.9.2", "prefixlen": 24,
        "scope": "global", "label": "eth2",
    }],
}
# One end of a link to a single other machine: nobody to broadcast to.
POINT_TO_POINT = {
    "ifname": "eth3",
    "flags": ["BROADCAST", "MULTICAST", "UP", "LOWER_UP"],
    "operstate": "UP",
    "addr_info": [{
        "family": "inet", "local": "192.168.31.4", "prefixlen": 31,
        "scope": "global", "label": "eth3",
    }],
}
LOOPBACK = {
    "ifname": "lo",
    "flags": ["LOOPBACK", "UP", "LOWER_UP"],
    "operstate": "UNKNOWN",
    "addr_info": [{
        "family": "inet", "local": "127.0.0.1", "prefixlen": 8,
        "scope": "host", "label": "lo",
    }],
}
TAILSCALE = {
    "ifname": "tailscale0",
    "flags": ["POINTOPOINT", "MULTICAST", "NOARP", "UP", "LOWER_UP"],
    "operstate": "UNKNOWN",
    "addr_info": [{
        "family": "inet", "local": "100.90.1.2", "prefixlen": 32,
        "scope": "global", "label": "tailscale0",
    }],
}
# A bridge with nothing plugged into it: configured, but down.
DOWN_BRIDGE = {
    "ifname": "docker0",
    "flags": ["NO-CARRIER", "BROADCAST", "MULTICAST", "UP"],
    "operstate": "DOWN",
    "addr_info": [{
        "family": "inet", "local": "172.17.0.1", "prefixlen": 16,
        "broadcast": "172.17.255.255", "scope": "global", "label": "docker0",
    }],
}
USUAL_INTERFACES = [LOOPBACK, ETHERNET, TAILSCALE, DOWN_BRIDGE]


@dataclass
class FakeBox:
    mac: str
    address: str
    on: bool = False
    # What its ssh port does while it is on: "open", "closed" (refuses the
    # connection) or "silent" (drops it; the box still answers a ping).
    ssh: str = "open"
    # Who a login is: "root", "sudo" (may run what sudo_allows through sudo
    # without a password), "sudo-password" (sudo asks for one whatever is
    # run) or "denied" (no key gets in).
    login: str = "sudo"
    # The programs sudo lets a "sudo" login run without a password. Anything
    # else and it asks for one.
    sudo_allows: tuple = ("shutdown",)
    # Whether powering off cuts the connection before ssh hears how the
    # command ended.
    drops_connection: bool = False
    # Whether this machine has exchanged packets with it: only then is it
    # in the neighbour table.
    heard: bool = False
    # Off, but still in the neighbour table from when it was on.
    lingers: bool = False
    # Whether a login has handed it the use of this machine's ssh agent.
    handed_agent: bool = False
    # What has reached it, as its own log would have it: connections to its
    # ssh port (whether or not anyone logged in), and pings.
    ssh_connections: int = 0
    pings: int = 0


def _magic(mac):
    return b"\xff" * 6 + bytes.fromhex(mac.replace(":", "")) * 16


@dataclass
class FakeLan:
    workdir: object
    boxes: dict
    interfaces: list = field(default_factory=lambda: list(USUAL_INTERFACES))
    clock: float = 1000.0
    # Every datagram this machine put on the wire, as (address, port, data).
    wire: list = field(default_factory=list)
    # Set, the kernel refuses to send anything at all, and says this.
    unreachable: str = ""
    # The hosts ~/.ssh/config says to forward the ssh agent to, as it does
    # for some of the real boxes' names.
    config_forwards_agent: set = field(default_factory=set)
    # This machine's fstab: each mountpoint in it, and the box whose share
    # it is. Then what is mounted, what would not unmount for being in use,
    # and what a share's server says to a mount it will not allow.
    fstab: dict = field(default_factory=dict)
    mounted: set = field(default_factory=set)
    # Shares that were still mounted when their box went off: left pointing
    # at a server that is no longer there.
    left_hanging: set = field(default_factory=set)
    busy: set = field(default_factory=set)
    refuses: dict = field(default_factory=dict)
    # Set, this machine is somewhere else: nothing it sends reaches the
    # boxes' own network, and nothing there answers it. It can still mount
    # their shares, which it reaches some other way (over Tailscale).
    away: bool = False
    # How many pings this machine has sent, whether or not any was answered.
    pings_sent: int = 0

    # --- what the tests ask of it -------------------------------------

    def box(self, name):
        return self.boxes[name]

    def on(self, *names):
        for name in names:
            self.boxes[name].on = True
        return self

    def advance(self, seconds):
        self.clock += seconds

    # --- the same methods as nasboxes.lan.Lan -------------------------

    def interfaces_json(self):
        return json.dumps(self.interfaces)

    def neighbours_json(self):
        entries = []
        for box in ([] if self.away else self.boxes.values()):
            if box.on and box.heard:
                state = "REACHABLE"
            elif not box.on and box.lingers:
                state = "STALE"
            else:
                continue
            entries.append({
                "dst": box.address, "dev": self._interface_of(box.address),
                "lladdr": box.mac, "state": [state],
            })
        # An address nobody answered for, as the kernel lists one.
        entries.append({"dst": "192.168.7.199", "dev": "eth0", "state": ["FAILED"]})
        return json.dumps(entries)

    def mounts_text(self):
        """What is mounted, as /proc/self/mounts has it."""
        lines = [
            "/dev/nvme0n1p2 / btrfs rw,relatime 0 0",
            "tmpfs /run tmpfs rw,nosuid,nodev 0 0",
            # Somebody else's share, and a folder that merely starts the same.
            "//192.168.7.50/other /home/martin/mounts/other cifs rw,relatime 0 0",
        ]
        for path in sorted(self.mounted):
            escaped = path.replace("\\", "\\134").replace(" ", "\\040")
            lines.append(f"//{self.boxes[self.fstab[path]].address}/share {escaped} cifs rw,relatime 0 0")
        return "\n".join(lines) + "\n"

    def send(self, data, address, port):
        if self.unreachable:
            raise OSError(101, self.unreachable)
        self.wire.append((address, port, data))
        if self.away:
            return
        for network in self._up_networks():
            if address == str(network.broadcast_address):
                for box in self.boxes.values():
                    if ipaddress.ip_address(box.address) in network and data == _magic(box.mac):
                        box.on = True
                return
        box = self._box_at(address)
        if box is not None:
            box.heard = True

    def tcp_probe(self, address, port, timeout=1.0):
        box = self._box_at(address)
        if box is None:
            return "silent"
        box.heard = True
        if port == 22:
            box.ssh_connections += 1
        return box.ssh if port == 22 else "closed"

    def ping(self, address):
        self.pings_sent += 1
        box = self._box_at(address)
        if box is None:
            return False
        box.heard = True
        box.pings += 1
        return True

    def run(self, argv, timeout=None):
        if argv[0] in ("mount", "umount"):
            return self._mount(argv[0], argv[-1])
        if argv[0] != "ssh":
            raise AssertionError(f"the fake network cannot run {argv[0]}")
        options, rest = {}, []
        arguments = iter(argv[1:])
        for argument in arguments:
            if argument == "-o":
                key, _, value = next(arguments).partition("=")
                options[key.lower()] = value
            elif argument.startswith("-"):
                continue
            else:
                rest.append(argument)
        host, command = rest[0], " ".join(rest[1:])
        address = options.get("hostname", host)

        def failed(message):
            return SimpleNamespace(returncode=255, stdout="", stderr=f"ssh: {message}\n")

        try:
            ipaddress.ip_address(address)
        except ValueError:
            # Names resolve over Tailscale, and this network has none of it.
            return failed(f"Could not resolve hostname {address}: Name or service not known")
        box = self._box_at(address)
        if box is None:
            return failed(f"connect to host {address} port 22: No route to host")
        box.heard = True
        box.ssh_connections += 1
        if box.ssh != "open":
            return failed(f"connect to host {address} port 22: Connection refused")
        # Whatever answers at the address gets the agent, before any login,
        # unless the command line overrules the configuration.
        forward = options.get("forwardagent", "yes" if host in self.config_forwards_agent else "no")
        if forward != "no":
            box.handed_agent = True
        if box.login == "denied":
            return SimpleNamespace(
                returncode=255, stdout="",
                stderr=f"{host}@{address}: Permission denied (publickey).\n")
        return self._run_on(box, command)

    def sleep(self, seconds):
        self.clock += seconds

    def monotonic(self):
        return self.clock

    # --- inside the fake ----------------------------------------------

    def _mount(self, program, path):
        def failed(message):
            return SimpleNamespace(returncode=32, stdout="", stderr=f"{message}\n")

        if program == "umount":
            if path not in self.mounted:
                return failed(f"umount: {path}: not mounted.")
            if path in self.busy:
                return failed(f"umount: {path}: target is busy.")
            self.mounted.discard(path)
            return SimpleNamespace(returncode=0, stdout="", stderr="")
        if path not in self.fstab:
            return failed(f"mount: {path}: can't find in /etc/fstab.")
        if path in self.mounted:
            return failed(f"mount: {path}: already mounted.")
        manual = ("Refer to the mount.cifs(8) manual page (e.g. man mount.cifs) "
                  "and kernel log messages (dmesg)")
        if not self.boxes[self.fstab[path]].on:
            return failed(f"mount error(113): could not connect to the server\n{manual}")
        if path in self.refuses:
            return failed(f"{self.refuses[path]}\n{manual}")
        self.mounted.add(path)
        return SimpleNamespace(returncode=0, stdout="", stderr="")

    def _up_networks(self):
        networks = []
        for interface in self.interfaces:
            if interface["operstate"] == "DOWN" or "BROADCAST" not in interface["flags"]:
                continue
            for info in interface["addr_info"]:
                if info["prefixlen"] < 31:
                    networks.append(ipaddress.ip_network(
                        f"{info['local']}/{info['prefixlen']}", strict=False))
        return networks

    def _interface_of(self, address):
        for interface in self.interfaces:
            for info in interface["addr_info"]:
                network = ipaddress.ip_network(
                    f"{info['local']}/{info['prefixlen']}", strict=False)
                if ipaddress.ip_address(address) in network:
                    return interface["ifname"]
        return "eth0"

    def _box_at(self, address):
        for box in ([] if self.away else self.boxes.values()):
            if box.on and box.address == address:
                return box
        return None

    def _run_on(self, box, command):
        """Run a login's command with sh, as the box would."""
        bin_dir = self.workdir / f"bin-{box.address}"
        bin_dir.mkdir(exist_ok=True)
        powered_off = self.workdir / f"powered-off-{box.address}"

        def program(name, body):
            path = bin_dir / name
            path.write_text("#!/bin/sh\n" + body)
            path.chmod(0o755)

        # Only root can power a box off; sudo makes its command root's.
        program("id", 'if [ -n "$FAKE_ROOT" ]; then echo 0; else echo 1000; fi\n')
        program("poweroff",
                f'if [ -n "$FAKE_ROOT" ]; then : > "{powered_off}"; else\n'
                '  echo "poweroff: must be superuser." >&2; exit 1\nfi\n')
        program("shutdown",
                'if [ -z "$FAKE_ROOT" ]; then echo "shutdown: must be superuser." >&2; exit 1; fi\n'
                'if [ "$*" != "-h now" ]; then echo "shutdown: unknown arguments: $*" >&2; exit 1; fi\n'
                f': > "{powered_off}"\n')
        if box.login == "sudo":
            allowed = " ".join(box.sudo_allows)
            program("sudo",
                    'while [ "${1#-}" != "$1" ]; do shift; done\n'
                    f'for allowed in {allowed}; do\n'
                    '  if [ "$1" = "$allowed" ]; then FAKE_ROOT=1 "$@"; exit $?; fi\n'
                    'done\n'
                    'echo "sudo: a password is required" >&2; exit 1\n')
        elif box.login == "sudo-password":
            program("sudo", 'echo "sudo: a password is required" >&2; exit 1\n')
        else:
            (bin_dir / "sudo").unlink(missing_ok=True)

        environment = {"PATH": str(bin_dir)}
        if box.login == "root":
            environment["FAKE_ROOT"] = "1"
        done = subprocess.run(
            ["/bin/sh", "-c", command], capture_output=True, text=True,
            env=environment, timeout=30, check=False)
        if powered_off.exists():
            powered_off.unlink()
            box.on = False
            self.left_hanging |= {
                path for path in self.mounted if self.boxes[self.fstab[path]] is box}
            if box.drops_connection:
                return SimpleNamespace(
                    returncode=255, stdout=done.stdout,
                    stderr=f"Connection to {box.address} closed by remote host.\n")
        return SimpleNamespace(
            returncode=done.returncode, stdout=done.stdout, stderr=done.stderr)
