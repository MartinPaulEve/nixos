"""The devices file: which boxes there are.

    {
      "mac_addresses": {"lg": "aa:bb:cc:dd:ee:ff", ...},
      "ip_addresses":  {"lg": "192.168.1.20", ...}
    }

mac_addresses names every box and gives the address a wake-up packet is made
for. ip_addresses is optional, as is each entry in it: a box's address on the
local network, which is where it is looked for and logged in to. A box
without one is found by its MAC address instead (see nas.py).
"""

import ipaddress
import json
import re
from dataclasses import dataclass

# The range Tailscale hands its addresses out from. An address in it reaches
# a box over the tailnet, which is exactly what ip_addresses is not for.
TAILSCALE = ipaddress.ip_network("100.64.0.0/10")

_MAC = re.compile(r"[0-9a-f]{2}([:-][0-9a-f]{2}){5}")


class DevicesError(Exception):
    """The devices file is missing or cannot be used as it stands."""


class UnknownBox(Exception):
    """A name that the devices file does not have."""


@dataclass(frozen=True)
class Box:
    name: str
    mac: str
    address: str | None = None


def _mac(name, value):
    if not isinstance(value, str) or not _MAC.fullmatch(value.strip().lower()):
        raise DevicesError(
            f"the MAC address of {name} must be six pairs of hex digits, like 00:11:22:aa:bb:cc")
    return value.strip().lower().replace("-", ":")


def _address(name, value):
    try:
        address = ipaddress.IPv4Address(value)
    except (ValueError, TypeError):
        raise DevicesError(
            f"the address of {name} must be an IPv4 address, like 192.168.1.20") from None
    if address in TAILSCALE:
        raise DevicesError(
            f"the address of {name} is a Tailscale one; "
            "ip_addresses takes its address on the local network")
    return str(address)


def load(path):
    """The boxes a devices file lists, in the order it lists them."""
    try:
        with open(path) as file:
            content = json.load(file)
    except FileNotFoundError:
        raise DevicesError(f"there is no devices file at {path}") from None
    except (OSError, ValueError) as problem:
        raise DevicesError(f"{path} cannot be read: {problem}") from None

    macs = content.get("mac_addresses") if isinstance(content, dict) else None
    if not isinstance(macs, dict) or not macs:
        raise DevicesError(f"{path} lists no boxes: it needs a mac_addresses section")
    addresses = content.get("ip_addresses", {})
    if not isinstance(addresses, dict):
        raise DevicesError(f"ip_addresses in {path} must give an address for each name")
    for name in addresses:
        if name not in macs:
            raise DevicesError(
                f"{path} gives an address for {name}, which is not in mac_addresses")

    return [
        Box(name, _mac(name, mac),
            _address(name, addresses[name]) if name in addresses else None)
        for name, mac in macs.items()
    ]


def choose(boxes, names):
    """The boxes with these names, in the order asked for; all of them for none."""
    if not names:
        return list(boxes)
    by_name = {box.name: box for box in boxes}
    unknown = [name for name in names if name not in by_name]
    if unknown:
        raise UnknownBox(
            f"no box called {', '.join(unknown)} (there are: {', '.join(by_name)})")
    return [by_name[name] for name in dict.fromkeys(names)]
