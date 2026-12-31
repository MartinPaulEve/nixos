"""Mounting on the host from inside a container.

The API runs in a container, and a container has its own view of what is
mounted: a share it mounted would be mounted for it alone, and it would need
privileges no web service should have to do even that. So it does not
mount. A small helper on the host does, for it, and this file is both ends
of that:

  serve    the helper. systemd starts one for each connection to a socket
           only martin may open, as martin, with the connection as its
           input and output (see hosts/animal/nas-api.nix). It reads one
           request, a line of JSON, and writes one answer:

               {"do": "mount", "path": "/a/mountpoint"}
               {"do": "umount", "path": "/a/mountpoint"}
                   -> {"returncode": 0, "stdout": "", "stderr": ""}
               {"do": "mounted"}
                   -> {"returncode": 0, "mounts": "…"}

  OnHost   the container's end: the local network as lan.py has it, except
           that mount, umount and what is mounted are asked of the helper.

The helper will only touch a mountpoint that /etc/fstab lets an ordinary
user mount (the `user` or `users` option), which is what martin could do at
a prompt anyway, and it passes mount nothing but that mountpoint. What it
says is mounted is likewise only those.
"""

import json
import os
import re
import socket
import sys
from types import SimpleNamespace

# How long one mount or unmount is given on the host, in seconds; and how
# much longer than that the container waits to hear how it went.
PATIENCE = 45
MARGIN = 10
LONGEST_REQUEST = 4096


def _unescaped(field):
    """A field of fstab or of /proc/self/mounts, with its \\040s made spaces."""
    return re.sub(r"\\([0-7]{3})", lambda code: chr(int(code.group(1), 8)), field)


def user_mountpoints(fstab_text):
    """The mountpoints in an fstab that an ordinary user may mount."""
    found = set()
    for line in fstab_text.splitlines():
        fields = line.split("#", 1)[0].split()
        if len(fields) >= 4 and {"user", "users"} & set(fields[3].split(",")):
            found.add(_unescaped(fields[1]))
    return found


def _answer(request, lan, fstab):
    def refused(why):
        return {"returncode": 1, "stdout": "", "stderr": f"{why}\n"}

    try:
        asked = json.loads(request)
    except ValueError:
        return refused("the mount helper was sent something that is not a request")
    if not isinstance(asked, dict):
        return refused("the mount helper was sent something that is not a request")
    try:
        with open(fstab) as file:
            allowed = user_mountpoints(file.read())
    except OSError as problem:
        return refused(f"the mount helper could not read {fstab}: {problem}")

    do, path = asked.get("do"), asked.get("path")
    if do == "mounted":
        lines = [line for line in lan.mounts_text().splitlines()
                 if len(line.split()) >= 2 and _unescaped(line.split()[1]) in allowed]
        return {"returncode": 0, "mounts": "".join(f"{line}\n" for line in lines)}
    if do not in ("mount", "umount"):
        return refused("the mount helper only mounts, unmounts and says what is mounted")
    if not isinstance(path, str) or path not in allowed:
        return refused(f"{do}: {path}: a user may not {do} this here (it is not in "
                       "/etc/fstab with the user option)")
    done = lan.run([do, path], timeout=PATIENCE)
    return {"returncode": done.returncode, "stdout": done.stdout, "stderr": done.stderr}


def serve(reader, writer, lan, fstab="/etc/fstab"):
    """Answer the one request on a connection."""
    answer = _answer(reader.readline(LONGEST_REQUEST), lan, fstab)
    writer.write(json.dumps(answer) + "\n")
    writer.flush()


class OnHost:
    """A Lan whose mounting is done by the helper on the host."""

    def __init__(self, lan, socket_path):
        self.lan = lan
        self.socket_path = os.fspath(socket_path)

    def __getattr__(self, name):
        return getattr(self.lan, name)

    def _ask(self, request, timeout):
        try:
            with socket.socket(socket.AF_UNIX) as connection:
                connection.settimeout(timeout)
                connection.connect(self.socket_path)
                connection.sendall((json.dumps(request) + "\n").encode())
                with connection.makefile("r") as reader:
                    return json.loads(reader.readline())
        except (OSError, ValueError) as problem:
            raise OSError(
                f"the mount helper on the host did not answer ({self.socket_path}): "
                f"{problem or type(problem).__name__}") from None

    def mounts_text(self):
        """Raises OSError if the helper cannot say: guessing that nothing is
        mounted would let a box be shut down with its shares still mounted."""
        answer = self._ask({"do": "mounted"}, timeout=MARGIN)
        if answer.get("returncode") != 0:
            raise OSError(answer.get("stderr", "the mount helper on the host failed").strip())
        return answer.get("mounts", "")

    def run(self, argv, timeout=None):
        if argv[0] not in ("mount", "umount"):
            return self.lan.run(argv, timeout=timeout)
        try:
            answer = self._ask({"do": argv[0], "path": argv[-1]}, timeout=PATIENCE + MARGIN)
        except OSError as problem:
            return SimpleNamespace(returncode=1, stdout="", stderr=f"{problem}\n")
        return SimpleNamespace(
            returncode=answer.get("returncode", 1),
            stdout=answer.get("stdout", ""), stderr=answer.get("stderr", ""))


def main():
    from .lan import Lan
    serve(sys.stdin, sys.stdout, Lan(), os.environ.get("NAS_FSTAB", "/etc/fstab"))


if __name__ == "__main__":
    main()
