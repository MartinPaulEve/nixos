#!/usr/bin/env bash
# Tests for the rebuild scripts (scripts/build_*.sh).
#
# Each script is run with stand-ins for `sudo` and `uname`, so nothing is
# built or switched: `sudo` only notes the command it was handed.
#
#   tests/build_test.sh
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fails=0
ok() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
check() { # check NAME ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (got '$2', wanted '$3')"; fi
}

mkdir -p "$WORK/bin"
cat > "$WORK/bin/sudo" <<'SUDO'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$RAN"
SUDO
cat > "$WORK/bin/uname" <<'UNAME'
#!/usr/bin/env bash
echo "$FAKE_ARCH"
UNAME
chmod +x "$WORK/bin/sudo" "$WORK/bin/uname"
export RAN="$WORK/ran"

# Whether the rebuild `SCRIPT ARGS...` launches on an ARCH machine was
# given FLAG: yes or no.
rebuild_has() { # rebuild_has FLAG ARCH SCRIPT ARGS...
  local flag="$1" arch="$2" script="$3"
  shift 3
  rm -f "$RAN"
  FAKE_ARCH="$arch" PATH="$WORK/bin:$PATH" "$REPO/scripts/$script" "$@" > /dev/null 2>&1
  if grep -qxF -- "$flag" "$RAN" 2>/dev/null; then echo yes; else echo no; fi
}

# The private mounts file (modules/nixos/cifs-shares) is outside the flake,
# and a rebuild can only read it when it is not held to the flake alone.
check "metal-rebuild-can-read-the-private-mounts-file" \
  "$(rebuild_has --impure x86_64 build_amd64_metal.sh animal)" yes
check "guest-rebuild-can-read-the-private-mounts-file" \
  "$(rebuild_has --impure aarch64 build_aarch64_mac.sh)" yes
# And each still switches to the system it names.
check "metal-rebuild-switches" "$(rebuild_has switch x86_64 build_amd64_metal.sh animal)" yes
check "guest-rebuild-switches" "$(rebuild_has switch aarch64 build_aarch64_mac.sh)" yes

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
