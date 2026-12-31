"""The command line: nas wake, nas off, nas status.

The fish functions naswake, nasoff and nasstatus each run one of these.
"""

import argparse
import os
import sys

from .devices import DevicesError, UnknownBox, choose, load, load_slots
from .lan import Lan
from .nas import Nas, WakeError

# Beside the credentials files of the shares the boxes serve.
DEVICES_FILE = "mounts/.nas_devices.json"
# The machine's private mounts file, which says where each share is mounted
# (modules/nixos/cifs-shares). A slot name in the devices file is looked up
# in it.
MOUNTS_FILE = ".config/nixos/mounts.env"


def _parser():
    parser = argparse.ArgumentParser(
        prog="nas", description="Wake, watch and shut down the NAS boxes on the local network.")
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
        description="Show which boxes are on. Keys: w wake, s shut down, "
                    "m mount its shares, u unmount them, r look again, q quit.")
    return parser


def _wake(nas, boxes, out, err):
    failed = False
    for box in boxes:
        try:
            nas.wake(box)
        except WakeError as problem:
            failed = True
            print(f"{box.name}: no wake-up packet could be sent: {problem}", file=err)
        else:
            print(f"{box.name}: wake-up packet sent", file=out)
    return 1 if failed else 0


def _off(nas, boxes, out, err):
    failed = False
    for box in boxes:
        outcome = nas.shut_down(box)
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


def open_nas(environ, lan=None):
    """The boxes this machine knows of, from its devices and mounts files.

    Both are under the home directory unless $NAS_DEVICES_FILE or
    $NAS_MOUNTS_FILE says otherwise.
    """
    home = environ.get("HOME", "")
    devices = environ.get("NAS_DEVICES_FILE") or os.path.join(home, DEVICES_FILE)
    mounts = environ.get("NAS_MOUNTS_FILE") or os.path.join(home, MOUNTS_FILE)
    return Nas(load(devices), lan if lan is not None else Lan(), slots=load_slots(mounts))


def main(argv=None, lan=None, out=None, err=None, environ=None):
    """Run one command; gives back the exit status.

    0 if it was done, 1 if it could not be for some box, 2 if what was asked
    made no sense (an unknown box, no devices file).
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

    try:
        nas = open_nas(environ, lan)
        chosen = choose(nas.boxes, getattr(arguments, "names", []))
    except (DevicesError, UnknownBox) as problem:
        print(f"nas: {problem}", file=err)
        return 2

    if arguments.command == "wake":
        return _wake(nas, chosen, out, err)
    if arguments.command == "off":
        return _off(nas, chosen, out, err)
    from .tui import StatusApp  # only the status screen needs Textual loaded
    StatusApp(nas).run()
    return 0


def run():
    sys.exit(main())
