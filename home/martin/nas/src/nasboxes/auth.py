"""Who may tell the API to do something: whoever holds an SSH key it knows.

There is no password or token. A request that makes something happen is
signed with the sender's SSH key, by `ssh-keygen -Y sign`, and the API checks
the signature with `ssh-keygen -Y verify` against a list of public keys. So
the API keeps nothing secret, and who may use it is changed by changing that
list.

What is signed is the request itself (its method and path), the time, and a
random number used once:

  - the method and path, so that a signature for one request is no use for
    another;
  - the time, so that a signature is no use for long (clocks may differ by
    WINDOW seconds);
  - the number, so that within that time the very same request cannot be
    sent again by someone who saw it go by.

They travel with the signature as the request's body:

    {"timestamp": 1800000000, "nonce": "…", "signature": "-----BEGIN SSH SIGNATURE-----…"}
"""

import os
import secrets
import subprocess
import tempfile
import threading
import time

# Signatures say what they are for, and one made for anything else (a git
# commit, say) is not accepted here.
NAMESPACE = "nasboxes-api"
# How far apart, in seconds, the sender's clock and the API's may be.
WINDOW = 300


class SigningError(Exception):
    """This machine could not sign a request."""


class Refused(Exception):
    """A request the API will not act on, and why."""


def _signed_text(method, path, timestamp, nonce):
    return f"{method.upper()}\n{path}\n{timestamp}\n{nonce}\n".encode()


def _ssh_keygen(arguments, text):
    """Run ssh-keygen with nobody for it to ask anything of.

    Left to itself, it asks for the passphrase of a key that has one: on
    the terminal if there is one, which is the status screen's, or else in
    a window put up by the desktop. So it is given no terminal (a session
    of its own) and told not to use the desktop's (SSH_ASKPASS_REQUIRE),
    and a key it cannot use is simply an error.
    """
    return subprocess.run(
        ["ssh-keygen", *arguments], input=text, capture_output=True, check=False, timeout=30,
        start_new_session=True, env={**os.environ, "SSH_ASKPASS_REQUIRE": "never"})


def sign(method, path, key, now=None, nonce=None):
    """What to send with a request to show that the holder of `key` sent it.

    `key` is the private key's file, which must need no passphrase: nobody
    is asked for one. ssh-keygen asks the SSH agent instead if it is given a
    public key whose private half the agent holds.
    """
    key = os.fspath(key)
    if not os.path.exists(key):
        raise SigningError(f"there is no SSH key at {key} to sign with")
    timestamp = int(time.time() if now is None else now)
    nonce = secrets.token_urlsafe(18) if nonce is None else nonce
    try:
        done = _ssh_keygen(["-Y", "sign", "-q", "-f", key, "-n", NAMESPACE],
                           _signed_text(method, path, timestamp, nonce))
    except (OSError, subprocess.TimeoutExpired) as problem:
        raise SigningError(f"ssh-keygen could not be run: {problem}") from None
    if done.returncode != 0:
        said = done.stderr.decode(errors="replace").strip().splitlines()
        if any("passphrase" in line for line in said):
            raise SigningError(
                f"the SSH key at {key} needs a passphrase, and requests are signed without "
                "anybody being asked for one (see NAS_API_KEY for using another key)")
        raise SigningError(f"ssh-keygen would not sign with {key}: {said[-1] if said else '?'}")
    return {"timestamp": timestamp, "nonce": nonce, "signature": done.stdout.decode()}


class Verifier:
    """Checks what `sign` made, against a file of allowed signers.

    The file is ssh-keygen's own (ALLOWED SIGNERS in its manual): a name and
    a public key on each line.
    """

    def __init__(self, allowed_signers, clock=None):
        self.allowed_signers = os.fspath(allowed_signers)
        self.clock = clock or time.time
        self._seen = {}
        self._lock = threading.Lock()

    def check(self, method, path, proof):
        """Returns the signer's name, or raises Refused."""
        if not isinstance(proof, dict):
            raise Refused("the request is not signed")
        timestamp, nonce, signature = (proof.get(part) for part in ("timestamp", "nonce", "signature"))
        if (not isinstance(timestamp, int) or isinstance(timestamp, bool)
                or not isinstance(nonce, str) or not nonce or len(nonce) > 200
                or not isinstance(signature, str) or not signature):
            raise Refused("the request is not signed")
        now = self.clock()
        if abs(now - timestamp) > WINDOW:
            raise Refused("the request's time is too far from this machine's clock")
        with self._lock:
            self._seen = {old: when for old, when in self._seen.items() if now - when <= 2 * WINDOW}
            if nonce in self._seen:
                raise Refused("this request has already been sent once")
        signer = self._signer(signature, _signed_text(method, path, timestamp, nonce))
        with self._lock:
            # Looked at again: two copies may have been checked at once.
            if nonce in self._seen:
                raise Refused("this request has already been sent once")
            self._seen[nonce] = timestamp
        return signer

    def _signer(self, signature, text):
        with tempfile.NamedTemporaryFile("w", suffix=".sig") as file:
            file.write(signature)
            file.flush()
            try:
                found = _ssh_keygen(
                    ["-Y", "find-principals", "-s", file.name, "-f", self.allowed_signers], b"")
                names = found.stdout.decode(errors="replace").split()
                if found.returncode != 0 or not names:
                    raise Refused("the request is not signed by a key this API knows")
                checked = _ssh_keygen(
                    ["-Y", "verify", "-q", "-f", self.allowed_signers, "-I", names[0],
                     "-n", NAMESPACE, "-s", file.name], text)
            except (OSError, subprocess.TimeoutExpired):
                raise Refused("the signature could not be checked") from None
        if checked.returncode != 0:
            raise Refused("the signature does not match the request")
        return names[0]
