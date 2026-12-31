"""The command line: nas wake, nas off, nas status.

The fish functions naswake, nasoff and nasstatus each run one of these.
Each asks the API to do what it does (client.py), so they work on any
machine that can reach the one the API runs on.
"""

import argparse
import os
import sys

from .client import Api, ApiError, RemoteNas
from .devices import UnknownBox, choose, load_slots
from .lan import Lan

# Where the API is: on animal, whichever machine this is, by the name the
# tailnet gives it. (hosts/animal/nas-api.nix; $NAS_API says otherwise.)
API = "http://animal/nas"
# The SSH key requests are signed with: the one this machine logs in to
# animal with. ($NAS_API_KEY says otherwise.)
KEY = ".ssh/id_mldsa44_ed25519"
# This machine's private mounts file, which says where each share is mounted
# on it (modules/nixos/cifs-shares). A slot name in the devices file is
# looked up in it, to unmount this machine's own shares of a box before the
# box is shut down. (Mounting, and what the status screen shows as mounted,
# are the API's machine's.)
MOUNTS_FILE = ".config/nixos/mounts.env"


def _parser():
    parser = argparse.ArgumentParser(
        prog="nas", description="Wake, watch and shut down the NAS boxes, by way of the API "
                                "on the machine that shares their network.")
    commands = parser.add_subparsers(dest="command", metavar="command")
    wake = commands.add_parser(
        "wake", help="wake boxes by Wake-on-LAN",
        description="Send a Wake-on-LAN packet to the boxes named, or to all of them.")
    off = commands.add_parser(
        "off", help="shut boxes down over ssh",
        description="Log in to the boxes named, or to all of them, and shut them down.")
    for command in (wake, off):
        command.add_argument("names", nargs="*", metavar="name",
                             help="a box in the devices file (default: every box)")
    commands.add_parser(
        "status", help="watch the boxes, and wake or shut them down from there",
        description="Show what the API knows of each box. Keys: w wake, s shut down, "
                    "m mount its shares on the API's machine, u unmount them, "
                    "r look again, q quit.")
    return parser


def _wake(nas, boxes, every, out, err):
    failed = False
    for name, problem in nas.wake_each(boxes, every).items():
        if problem is None:
            print(f"{name}: wake-up packet sent", file=out)
        else:
            failed = True
            print(f"{name}: no wake-up packet could be sent: {problem}", file=err)
    return 1 if failed else 0


def _off(nas, boxes, every, out, err):
    failed = False
    outcomes = nas.shut_down_each(boxes, every)
    for box in boxes:
        outcome = outcomes[box.name]
        if outcome.unmounted:
            print(f"{box.name}: unmounted {', '.join(outcome.unmounted)}", file=out)
        if outcome.result == "shutting-down":
            print(f"{box.name}: shutting down", file=out)
        elif outcome.result == "already-off":
            print(f"{box.name}: already off", file=out)
        else:
            failed = True
            print(f"{box.name}: could not be shut down: {outcome.detail}", file=err)
    return 1 if failed else 0


def open_nas(environ, lan=None, send=None):
    """The boxes, as the API has them and keeps them.

    The API is on animal and requests are signed with this machine's key
    for logging in there, unless $NAS_API or $NAS_API_KEY says otherwise.
    Where this machine mounts each share (which matters only to a shutdown)
    is in its private mounts file, under the home directory unless
    $NAS_MOUNTS_FILE says otherwise.
    """
    home = environ.get("HOME", "")
    api = Api(environ.get("NAS_API") or API,
              environ.get("NAS_API_KEY") or os.path.join(home, KEY), send=send)
    mounts = environ.get("NAS_MOUNTS_FILE") or os.path.join(home, MOUNTS_FILE)
    return RemoteNas(api, lan if lan is not None else Lan(), slots=load_slots(mounts))


def main(argv=None, lan=None, out=None, err=None, environ=None, send=None):
    """Run one command; gives back the exit status.

    0 if it was done, 1 if it could not be for some box or the API could
    not be asked, 2 if what was asked made no sense (an unknown box).
    """
    out = sys.stdout if out is None else out
    err = sys.stderr if err is None else err
    environ = os.environ if environ is None else environ

    parser = _parser()
    try:
        arguments = parser.parse_args(argv)
    except SystemExit as stop:
        return stop.code if isinstance(stop.code, int) else 2
    if arguments.command is None:
        print(parser.format_help().strip(), file=err)
        return 2

    names = getattr(arguments, "names", [])
    try:
        nas = open_nas(environ, lan, send)
        chosen = choose(nas.boxes, names)
    except ApiError as problem:
        print(f"nas: {problem}", file=err)
        return 1
    except UnknownBox as problem:
        print(f"nas: {problem}", file=err)
        return 2

    if arguments.command == "wake":
        return _wake(nas, chosen, not names, out, err)
    if arguments.command == "off":
        return _off(nas, chosen, not names, out, err)
    from .tui import StatusApp  # only the status screen needs Textual loaded
    StatusApp(nas).run()
    return 0


def run():
    sys.exit(main())
