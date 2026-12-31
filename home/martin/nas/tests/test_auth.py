"""Signing a request and checking the signature, with real ssh-keygen and
keys made for the purpose."""

import shutil
import subprocess

import pytest
from nasboxes.auth import Refused, SigningError, Verifier, sign

pytestmark = pytest.mark.skipif(shutil.which("ssh-keygen") is None, reason="needs ssh-keygen")


def new_key(directory, name, kind="ed25519"):
    path = directory / name
    subprocess.run(["ssh-keygen", "-q", "-t", kind, "-N", "", "-C", name, "-f", str(path)],
                   check=True)
    return path


@pytest.fixture(scope="module")
def keys(tmp_path_factory):
    """Two keys the API knows and one it does not, and its list of signers."""
    directory = tmp_path_factory.mktemp("keys")
    laptop, desktop, stranger = (new_key(directory, name) for name in ("laptop", "desktop", "stranger"))
    signers = directory / "allowed_signers"
    signers.write_text("".join(
        f"martin {key.with_suffix('.pub').read_text()}" for key in (laptop, desktop)))
    return {"laptop": laptop, "desktop": desktop, "stranger": stranger, "signers": signers}


class Clock:
    def __init__(self, now=1_800_000_000):
        self.now = now

    def __call__(self):
        return self.now


@pytest.fixture
def clock():
    return Clock()


@pytest.fixture
def verifier(keys, clock):
    return Verifier(keys["signers"], clock=clock)


def test_a_request_signed_with_a_known_key_is_accepted(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now)
    verifier.check("POST", "/boxes/alpha/wake", proof)


def test_any_of_the_known_keys_will_do(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["desktop"], now=clock.now)
    verifier.check("POST", "/boxes/alpha/wake", proof)


def test_a_request_signed_with_an_unknown_key_is_refused(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["stranger"], now=clock.now)
    with pytest.raises(Refused):
        verifier.check("POST", "/boxes/alpha/wake", proof)


def test_a_signature_for_one_request_does_not_cover_another(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now)
    with pytest.raises(Refused):
        verifier.check("POST", "/boxes/alpha/shutdown", proof)
    with pytest.raises(Refused):
        verifier.check("DELETE", "/boxes/alpha/wake", proof)


def test_a_request_cannot_be_sent_twice(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now)
    verifier.check("POST", "/boxes/alpha/wake", proof)
    with pytest.raises(Refused, match="already"):
        verifier.check("POST", "/boxes/alpha/wake", proof)


def test_the_same_request_signed_afresh_is_accepted_again(keys, verifier, clock):
    for _ in range(2):
        verifier.check("POST", "/boxes/alpha/wake",
                       sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now))


@pytest.mark.parametrize("seconds", [-301, 301])
def test_a_request_from_too_long_ago_or_too_far_ahead_is_refused(keys, verifier, clock, seconds):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now + seconds)
    with pytest.raises(Refused, match="clock"):
        verifier.check("POST", "/boxes/alpha/wake", proof)


@pytest.mark.parametrize("seconds", [-290, 290])
def test_clocks_a_few_minutes_apart_are_tolerated(keys, verifier, clock, seconds):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now + seconds)
    verifier.check("POST", "/boxes/alpha/wake", proof)


def test_a_timestamp_changed_after_signing_is_refused(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now - 200)
    proof["timestamp"] = clock.now
    with pytest.raises(Refused):
        verifier.check("POST", "/boxes/alpha/wake", proof)


@pytest.mark.parametrize("proof", [
    None, {}, [], "signed, honest",
    {"timestamp": 1_800_000_000, "nonce": "abc"},
    {"timestamp": "now", "nonce": "abc", "signature": "x"},
    {"timestamp": 1_800_000_000, "nonce": "abc", "signature": "not a signature"},
    {"timestamp": 1_800_000_000, "nonce": "", "signature": "x"},
])
def test_a_request_with_no_proper_signature_is_refused(verifier, proof):
    with pytest.raises(Refused):
        verifier.check("POST", "/boxes/alpha/wake", proof)


def test_a_refused_request_does_not_use_up_a_good_one(keys, verifier, clock):
    proof = sign("POST", "/boxes/alpha/wake", keys["laptop"], now=clock.now)
    forged = dict(proof, signature=sign(
        "POST", "/boxes/alpha/wake", keys["stranger"], now=clock.now)["signature"])
    with pytest.raises(Refused):
        verifier.check("POST", "/boxes/alpha/wake", forged)
    verifier.check("POST", "/boxes/alpha/wake", proof)


def test_signing_without_the_key_says_which_key_is_missing(tmp_path):
    with pytest.raises(SigningError, match="no-such-key"):
        sign("POST", "/boxes/alpha/wake", tmp_path / "no-such-key")


def test_each_signature_has_a_nonce_of_its_own(keys):
    first = sign("POST", "/boxes/alpha/wake", keys["laptop"])
    second = sign("POST", "/boxes/alpha/wake", keys["laptop"])
    assert first["nonce"] != second["nonce"]


def test_a_post_quantum_key_signs_and_is_accepted(tmp_path, clock):
    kinds = subprocess.run(
        ["ssh", "-Q", "key"], capture_output=True, text=True, check=False).stdout
    if "ssh-mldsa44-ed25519" not in kinds.split():
        pytest.skip("this OpenSSH has no ML-DSA keys")
    key = new_key(tmp_path, "pq", kind="mldsa44-ed25519")
    signers = tmp_path / "signers"
    signers.write_text(f"martin {key.with_suffix('.pub').read_text()}")
    proof = sign("POST", "/boxes/wake", key, now=clock.now)
    Verifier(signers, clock=clock).check("POST", "/boxes/wake", proof)


def test_a_key_that_needs_a_passphrase_is_an_error_and_nobody_is_asked(tmp_path, monkeypatch):
    locked = tmp_path / "locked"
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "secret", "-f", str(locked)],
                   check=True)
    # Whatever a desktop would put up to ask for the passphrase: here, a
    # stand-in that only leaves a mark that it was run.
    asked = tmp_path / "asked"
    askpass = tmp_path / "askpass"
    askpass.write_text(f'#!/bin/sh\n: > "{asked}"\nexit 1\n')
    askpass.chmod(0o755)
    monkeypatch.setenv("SSH_ASKPASS", str(askpass))
    monkeypatch.setenv("DISPLAY", ":0")
    monkeypatch.delenv("SSH_ASKPASS_REQUIRE", raising=False)
    monkeypatch.delenv("SSH_AUTH_SOCK", raising=False)
    with pytest.raises(SigningError, match="passphrase"):
        sign("POST", "/boxes/alpha/wake", locked)
    assert not asked.exists()
