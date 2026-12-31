#!/usr/bin/env bash
# Tests for the NAS boxes program (home/martin/nas) and the fish functions
# that run it (home/martin/functions/naswake.fish, nasoff.fish and
# nasstatus.fish).
#
# The program's own tests come first: they try all of it — the commands, the
# API they ask and what the API does — against a made-up network
# (home/martin/nas/tests/fakelan.py), so no box is woken or shut down and
# nothing leaves this machine.
#
# Then each function is run as it will be once installed: in a fish with no
# configuration of its own, in a home directory that has the program where
# Home Manager puts it — read-only, as a copy in the Nix store is — and from
# a directory that is some other Python project, which must make no
# difference. The API they ask is a real one, started here on a port of this
# machine with a made-up devices file. A running API looks at its boxes all
# the time, so the made-up ones are given addresses on this machine itself:
# what it sends to them goes nowhere else. The functions are only asked for
# things that send nothing: their help, a box that is not in the devices
# file, and an API that is not there.
#
#   tests/nas_test.sh
#
# Needs fish, uv and curl, and the network the first time, for uv to fetch
# what the program is built on.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
PROGRAM="$REPO/home/martin/nas"
FUNCTIONS="$REPO/home/martin/functions"
WORK="$(mktemp -d)"
API_PID=""
trap '[ -n "$API_PID" ] && kill "$API_PID" 2> /dev/null; chmod -R u+w "$WORK"; rm -rf "$WORK"' EXIT

for tool in fish uv curl; do
  command -v "$tool" > /dev/null || { echo "error: $tool is needed to run these tests" >&2; exit 2; }
done

fails=0
ok() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
check() { # check NAME ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (got '$2', wanted '$3')"; fi
}
contains() { # contains NAME TEXT WANTED
  case "$2" in
    *"$3"*) ok "$1" ;;
    *) fail "$1 (no '$3' in: $2)" ;;
  esac
}

# --- the program's own tests ---------------------------------------------

# Run so as to leave nothing behind in the checkout: the virtualenv is kept
# with martin's other caches, and Python and pytest write no caches of their
# own. (Anything left here is copied into the Nix store whenever the host
# checks evaluate the flake from this directory.)
TEST_VENV="${XDG_CACHE_HOME:-$HOME/.cache}/nasboxes/test-venv"
if (cd "$PROGRAM" && UV_PROJECT_ENVIRONMENT="$TEST_VENV" PYTHONDONTWRITEBYTECODE=1 \
  uv run --quiet --frozen pytest -q -p no:cacheprovider > "$WORK/pytest.log" 2>&1); then
  ok "the program's own tests pass ($(tail -n 1 "$WORK/pytest.log"))"
else
  fail "the program's own tests pass"
  cat "$WORK/pytest.log"
fi

# --- the fish functions ----------------------------------------------------

# What uv has already fetched is this machine's; only the home directory is
# made up.
UV_CACHE="$(uv cache dir)"
UV_PYTHONS="$(uv python dir)"

FAKE_HOME="$WORK/home"
mkdir -p "$FAKE_HOME/.local/share/nasboxes" "$WORK/elsewhere" "$WORK/api"

# The API, as the machine on the boxes' network runs it: with the devices
# file, and a list of the keys that may act which has nobody in it.
cat > "$WORK/api/nas_devices.json" <<'JSON'
{ "mac_addresses": { "attic": "02:00:00:00:00:01", "cellar": "02:00:00:00:00:02" },
  "ip_addresses":  { "attic": "127.0.0.2", "cellar": "127.0.0.3" } }
JSON
: > "$WORK/api/signers"
PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
API="http://127.0.0.1:$PORT"
(cd "$PROGRAM" && exec env UV_PROJECT_ENVIRONMENT="$TEST_VENV" PYTHONDONTWRITEBYTECODE=1 \
  NAS_DEVICES_FILE="$WORK/api/nas_devices.json" NAS_MOUNTS_FILE="$WORK/api/none.env" \
  NAS_API_SIGNERS="$WORK/api/signers" NAS_API_LISTEN="127.0.0.1:$PORT" \
  uv run --quiet --frozen python -m nasboxes.server > "$WORK/api.log" 2>&1) &
API_PID=$!
for _ in $(seq 50); do
  curl --silent --fail --max-time 2 "$API/boxes" > /dev/null 2>&1 && break
  sleep 0.2
done
if curl --silent --fail --max-time 2 "$API/boxes" | grep -q attic; then
  ok "the API starts and lists the boxes in its devices file"
else
  fail "the API starts and lists the boxes in its devices file"
  cat "$WORK/api.log"
fi
# What the status screen shows of each box is the API's to know: it comes
# with the list, with when the API last looked.
ROWS="$(curl --silent --fail --max-time 10 "$API/boxes")"
if python3 -c '
import json, sys
answer = json.loads(sys.argv[1])
assert answer["as_of"] > 0
for box in answer["boxes"]:
    assert isinstance(box["on"], bool) and isinstance(box["ssh"], bool)
    assert box["local_address"] == box["address"] and box["shares"] == []
' "$ROWS" 2> "$WORK/rows.err"; then
  ok "the API says what it knows of each box: its state, address, ssh and shares"
else
  fail "the API says what it knows of each box: its state, address, ssh and shares"
  cat "$WORK/rows.err"; printf '%s\n' "$ROWS"
fi
# The program as Home Manager installs it, if it installs it at all.
for part in pyproject.toml uv.lock src; do
  [ -e "$PROGRAM/$part" ] && cp -r "$PROGRAM/$part" "$FAKE_HOME/.local/share/nasboxes/"
done
find "$FAKE_HOME/.local/share/nasboxes" -name __pycache__ -prune -exec rm -rf {} +
chmod -R a-w "$FAKE_HOME/.local/share/nasboxes"
# Somebody else's project, with its own ideas about Python.
cat > "$WORK/elsewhere/pyproject.toml" <<'TOML'
[project]
name = "something-else"
version = "0"
requires-python = "==3.8.*"
TOML
echo "3.8" > "$WORK/elsewhere/.python-version"

# run FUNCTION [ARG...]: run one of the functions from the other project's
# directory. Leaves its output in $OUT and $ERR and its exit status in $RC.
run() {
  local name="$1"
  shift
  OUT="$(cd "$WORK/elsewhere" && env -i HOME="$FAKE_HOME" PATH="$PATH" NAS_API="$API" \
    UV_CACHE_DIR="$UV_CACHE" UV_PYTHON_INSTALL_DIR="$UV_PYTHONS" \
    VIRTUAL_ENV="$WORK/elsewhere/.venv" \
    fish --no-config -c 'source $argv[1]; $argv[2..]' \
    "$FUNCTIONS/$name.fish" "$name" "$@" 2> "$WORK/stderr")"
  RC=$?
  ERR="$(cat "$WORK/stderr")"
}

for name in naswake nasoff nasstatus; do
  if [ -f "$FUNCTIONS/$name.fish" ]; then ok "$name is a fish function"; else fail "$name is a fish function"; fi
done

run naswake --help
check "naswake runs from another project's directory" "$RC" 0
contains "naswake is the wake command" "$OUT" "Wake-on-LAN"

run nasoff --help
check "nasoff runs from another project's directory" "$RC" 0
contains "nasoff is the shutdown command" "$OUT" "shut them down"

run nasstatus --help
check "nasstatus runs from another project's directory" "$RC" 0
contains "nasstatus is the status screen" "$OUT" "shut down"

run naswake attic basement loft
check "naswake refuses a box that is not in the devices file" "$RC" 2
contains "naswake names the boxes it was given and does not know" "$ERR" "basement, loft"
contains "naswake knows the boxes the API has" "$ERR" "attic, cellar"

run nasoff basement
check "nasoff refuses a box that is not in the devices file" "$RC" 2
contains "nasoff names the box it was given and does not know" "$ERR" "basement"

# Nobody may act: the list of keys is empty, and this home has no key anyway.
run naswake attic
check "naswake without a key to sign with fails" "$RC" 1
contains "naswake names the key it has not got" "$ERR" "$FAKE_HOME/.ssh/id_mldsa44_ed25519"

kill "$API_PID" 2> /dev/null
wait "$API_PID" 2> /dev/null
API_PID=""
for name in naswake nasoff nasstatus; do
  run "$name"
  check "$name fails while the API is not there" "$RC" 1
  contains "$name says that the API could not be reached" "$ERR" "could not reach the API at $API"
done

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
