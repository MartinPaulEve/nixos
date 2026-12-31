"""The local network and the tools on this machine that reach it.

Everything the rest of the program does to the outside world goes through
one of these few methods, none of which needs root. The tests replace the
whole object with a made-up network (tests/fakelan.py).
"""

import socket
import subprocess
import time
from types import SimpleNamespace


class Lan:
    def interfaces_json(self):
        """This machine's IPv4 addresses, as `ip -json` gives them."""
        return self._ip("address")

    def neighbours_json(self):
        """The kernel's table of which MAC address answers for which address."""
        return self._ip("neighbour")

    def _ip(self, what):
        done = self.run(["ip", "-json", "-4", what, "show"], timeout=10)
        return done.stdout if done.returncode == 0 and done.stdout.strip() else "[]"

    def mounts_text(self):
        """What is mounted on this machine, as the kernel lists it."""
        try:
            with open("/proc/self/mounts") as mounts:
                return mounts.read()
        except OSError:
            return ""

    def send(self, data, address, port):
        """Send one UDP datagram, to a broadcast address or an ordinary one."""
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
            sender.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            sender.sendto(data, (address, port))

    def tcp_probe(self, address, port, timeout=1.0):
        """What a port does with a connection: "open", "closed" or "silent".

        Closed is a machine saying no, so it is there; silent is nothing
        coming back at all in the time allowed.
        """
        try:
            with socket.create_connection((address, port), timeout=timeout):
                return "open"
        except ConnectionRefusedError:
            return "closed"
        except OSError:
            return "silent"

    def ping(self, address):
        """Whether one ping is answered within a second."""
        return self.run(["ping", "-c", "1", "-W", "1", address], timeout=5).returncode == 0

    def run(self, argv, timeout=None):
        """Run a program with no terminal to ask anything on; never raises.

        Gives back its returncode, stdout and stderr. A program that is not
        there, or takes longer than the timeout, comes back as a failure
        that says so.
        """
        try:
            done = subprocess.run(
                argv, capture_output=True, text=True, timeout=timeout,
                stdin=subprocess.DEVNULL, check=False)
        except FileNotFoundError:
            return SimpleNamespace(returncode=127, stdout="", stderr=f"{argv[0]} is not installed\n")
        except subprocess.TimeoutExpired:
            return SimpleNamespace(returncode=124, stdout="", stderr=f"{argv[0]} took too long\n")
        return SimpleNamespace(returncode=done.returncode, stdout=done.stdout, stderr=done.stderr)

    def sleep(self, seconds):
        time.sleep(seconds)

    def monotonic(self):
        return time.monotonic()
