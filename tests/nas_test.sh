#!/usr/bin/env bash
# Tests for the NAS boxes program (home/martin/nas) and the fish functions
# that run it (home/martin/functions/naswake.fish, nasoff.fish and
# nasstatus.fish).
#
# The program's own tests come first: they try all of it against a made-up
# network (home/martin/nas/tests/fakelan.py), so no box is woken or shut
# down and nothing leaves this machine.
#
# Then each function is run as it will be once installed: in a fish with no
# configuration of its own, in a home directory that has the program where
# Home Manager puts it — read-only, as a copy in the Nix store is — and from
# a directory that is some other Python project, which must make no
# difference. They are only asked for things that send nothing: their help,
# and a box that is not in the devices file.
#
#   tests/nas_test.sh
#
# Needs fish and uv, and the network the first time, for uv to fetch what
# the program is built on.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
PROGRAM="$REPO/home/martin/nas"
FUNCTIONS="$REPO/home/martin/functions"
WORK="$(mktemp -d)"
trap 'chmod -R u+w "$WORK"; rm -rf "$WORK"' EXIT

for tool in fish uv; do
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
mkdir -p "$FAKE_HOME/mounts" "$FAKE_HOME/.local/share/nasboxes" "$WORK/elsewhere"
cat > "$FAKE_HOME/mounts/.nas_devices.json" <<'JSON'
{ "mac_addresses": { "attic": "02:00:00:00:00:01", "cellar": "02:00:00:00:00:02" } }
JSON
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
  OUT="$(cd "$WORK/elsewhere" && env -i HOME="$FAKE_HOME" PATH="$PATH" \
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
contains "naswake reads the devices file in ~/mounts" "$ERR" "attic, cellar"

run nasoff basement
check "nasoff refuses a box that is not in the devices file" "$RC" 2
contains "nasoff names the box it was given and does not know" "$ERR" "basement"

rm -f "$FAKE_HOME/mounts/.nas_devices.json"
run naswake
check "naswake with no devices file fails" "$RC" 2
contains "naswake says where the devices file should be" "$ERR" "$FAKE_HOME/mounts/.nas_devices.json"

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
