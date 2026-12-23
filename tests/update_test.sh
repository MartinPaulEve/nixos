#!/usr/bin/env bash
# Tests for scripts/update.sh.
#
# Each case runs the script in a throwaway repository with stand-ins for
# everything it would otherwise set in motion, each of which only notes that
# it was called: `nix` (which flake inputs it was asked to update, leaving
# the lock file alone), the Wispr Flow check (update_wispr_flow.sh, which
# has tests of its own) and the two rebuild scripts. Nothing is downloaded,
# built or switched.
#
#   tests/update_test.sh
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

# The stand-in: `nix flake update [INPUT...] --commit-lock-file` writes the
# inputs it was given, one per line, to $UPDATED.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/nix" <<'NIX'
#!/usr/bin/env bash
[ "$1 $2" = "flake update" ] || { echo "unexpected: nix $*" >&2; exit 1; }
shift 2
: > "$UPDATED"
for arg in "$@"; do
  case "$arg" in -*) ;; *) echo "$arg" >> "$UPDATED" ;; esac
done
NIX
chmod +x "$WORK/bin/nix"

# `uname -m` answers $MACHINE, so either kind of machine can be played.
cat > "$WORK/bin/uname" <<'UNAME'
#!/usr/bin/env bash
echo "${MACHINE:-x86_64}"
UNAME
chmod +x "$WORK/bin/uname"

PIN=modules/nixos/wispr-flow/pin.json

# Run `update.sh ARGS...` in a fresh repository. Afterwards:
#   $UPDATED          the flake inputs nix was asked for, if it was asked
#   $WORK/checked     exists if the Wispr Flow check ran
#   $WORK/rebuilt     names the rebuild script that ran, if one did
#   $STATUS           update.sh's exit status
# WISPR decides what the stand-in check does: `current` (nothing newer, the
# default), `bump` (commits a new pin, as the real one does) or `fail`.
run_update() {
  local dir="$WORK/repo"
  rm -rf "$dir"
  mkdir -p "$dir/scripts" "$dir/$(dirname "$PIN")"
  cp "$REPO/scripts/update.sh" "$dir/scripts/"
  cp "$REPO/flake.lock" "$dir/"
  echo '{"version": "1.0.0", "hash": "sha256-old"}' > "$dir/$PIN"

  cat > "$dir/scripts/update_wispr_flow.sh" <<'CHECK'
#!/usr/bin/env bash
: > "$WORK/checked"
case "$WISPR" in
  bump)
    cd "$(dirname "$0")/.."
    echo '{"version": "1.0.1", "hash": "sha256-new"}' > modules/nixos/wispr-flow/pin.json
    git -c user.name=test -c user.email=test@example.invalid commit -q -m bump -- modules/nixos/wispr-flow/pin.json ;;
  fail) echo "error: Wispr Flow: could not fetch the update feed" >&2; exit 1 ;;
esac
CHECK
  for build in build_amd64_metal.sh build_aarch64_mac.sh; do
    printf '#!/usr/bin/env bash\necho %s > "$WORK/rebuilt"\n' "$build" > "$dir/scripts/$build"
  done
  chmod +x "$dir/scripts/"*.sh

  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=test -c user.email=test@example.invalid commit -q -m lock
  export UPDATED="$WORK/updated" WORK
  rm -f "$UPDATED" "$WORK/checked" "$WORK/rebuilt"
  WISPR="${WISPR:-current}" MACHINE="${MACHINE:-x86_64}" PATH="$WORK/bin:$PATH" \
    BOOTED_SYSTEM="$WORK/no-such-system" CURRENT_SYSTEM="$WORK/no-such-system" \
    "$dir/scripts/update.sh" "$@" > "$WORK/output" 2>&1
  STATUS=$?
}

# The inputs `update.sh ARGS...` asks for, sorted, on one line; `none` if it
# does not run a flake update at all.
updated_by() {
  run_update "$@"
  [ "$STATUS" -eq 0 ] || { echo "update.sh failed"; return; }
  if [ -e "$UPDATED" ]; then sort "$UPDATED" | paste -sd' '; else echo none; fi
}
# Whether `update.sh ARGS...` looks for a new Wispr Flow build.
checks_wispr_flow() {
  run_update "$@"
  if [ -e "$WORK/checked" ]; then echo yes; else echo no; fi
}
# The rebuild script `update.sh ARGS...` ends up running, or `none`.
rebuilds_with() {
  run_update "$@"
  cat "$WORK/rebuilt" 2> /dev/null || echo none
}

# The weekly run covers everything the system's packages are built from:
# both nixpkgs branches, and Home Manager.
check "default-updates-every-nixpkgs-and-home-manager" \
  "$(updated_by)" "home-manager nixpkgs nixpkgs-php"
check "named-inputs-only" "$(updated_by herdr)" "herdr"
check "all-names-no-input" "$(updated_by --all)" ""

# Wispr Flow is not a flake input: its build is pinned in a file of its own
# (modules/nixos/wispr-flow/pin.json), which the weekly run also brings up
# to date. By name it can be asked for like an input.
check "default-checks-wispr-flow" "$(checks_wispr_flow)" yes
check "all-checks-wispr-flow" "$(checks_wispr_flow --all)" yes
check "named-inputs-leave-wispr-flow" "$(checks_wispr_flow herdr)" no
check "wispr-flow-by-name-is-checked" "$(checks_wispr_flow wispr-flow)" yes
check "wispr-flow-by-name-updates-no-input" "$(updated_by wispr-flow)" none
check "wispr-flow-beside-an-input-checked" "$(checks_wispr_flow wispr-flow herdr)" yes
check "wispr-flow-beside-an-input-updates-it" "$(updated_by wispr-flow herdr)" "herdr"

# A feed that cannot be read is no reason to go without security updates.
check "failed-wispr-flow-check-still-updates-inputs" \
  "$(WISPR=fail updated_by)" "home-manager nixpkgs nixpkgs-php"

# A new build is installed by the rebuild, on the machines that have the app.
check "nothing-new-no-rebuild" "$(rebuilds_with)" none
check "new-wispr-flow-build-rebuilds-x86_64" \
  "$(WISPR=bump MACHINE=x86_64 rebuilds_with)" build_amd64_metal.sh
check "new-wispr-flow-build-by-name-rebuilds" \
  "$(WISPR=bump MACHINE=x86_64 rebuilds_with wispr-flow)" build_amd64_metal.sh
# The aarch64 guest does not install it, so there is nothing to rebuild for.
check "new-wispr-flow-build-no-rebuild-on-aarch64" \
  "$(WISPR=bump MACHINE=aarch64 rebuilds_with)" none
check "forced-rebuild-still-rebuilds" \
  "$(MACHINE=aarch64 rebuilds_with --rebuild)" build_aarch64_mac.sh

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
