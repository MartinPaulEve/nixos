#!/usr/bin/env bash
# Pull the latest security and package updates and rebuild the real system.
#
# On NixOS every fix arrives the same way: the `nixpkgs` flake input moves to a
# newer commit of the stable release branch (where upstream backports security
# patches) and the system is rebuilt from it. This script does that in one go:
#
#   1. refuses to run if flake.lock has uncommitted changes (the update commits
#      the lock, and must not sweep unrelated edits into that commit);
#   2. checks for a new build of Wispr Flow and commits its new pin if there
#      is one (see below);
#   3. updates the chosen inputs and commits the new flake.lock;
#   4. if either actually changed, rebuilds via this machine's build script
#      (build_aarch64_mac.sh on the Parallels guest, build_amd64_metal.sh on
#      the bare-metal AMD machine);
#   5. prints what changed between the running and the new system, and says
#      so if the kernel moved, since a switch alone keeps the old kernel running.
#
# Wispr Flow is the one package here that is neither in nixpkgs nor a flake
# input: it is upstream's AppImage at a version and hash pinned in
# modules/nixos/wispr-flow/pin.json, and it cannot update itself. So this
# script also runs update_wispr_flow.sh, which moves that pin to upstream's
# latest build. It can be named like an input, `wispr-flow`, to do that
# alone. If the check fails (no network, a feed it does not trust), that is
# reported and the rest of the update goes ahead.
#
# Usage:
#   update.sh                 update nixpkgs, nixpkgs-php + home-manager (the
#                             security path), and Wispr Flow
#   update.sh --all           update every flake input, and Wispr Flow
#   update.sh INPUT...        update only the named inputs (`wispr-flow` for
#                             Wispr Flow's pin)
#   update.sh --rebuild       rebuild even if nothing changed
#
# Other uncommitted work in the repository is left alone and will be included
# in the rebuild, exactly as the build script would include it.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
ROOT="$(cd "$SCRIPTS/.." && pwd)"
# Overridable so the reboot check can be exercised outside a live system.
BOOTED_SYSTEM="${BOOTED_SYSTEM:-/run/booted-system}"
CURRENT_SYSTEM="${CURRENT_SYSTEM:-/run/current-system}"

usage() {
  sed -n '/^# Usage:/,/^#$/p' "$0" | sed 's/^# \{0,1\}//'
}

# Wispr Flow's pinned build, which is not a flake input (see above).
WISPR_FLOW_PIN="modules/nixos/wispr-flow/pin.json"

inputs=(nixpkgs nixpkgs-php home-manager)
wispr_flow=1
flake_update=1
named=()
all=0
force_rebuild=0
for arg in "$@"; do
  case "$arg" in
    --all) all=1 ;;
    --rebuild) force_rebuild=1 ;;
    -h|--help) usage; exit 0 ;;
    -*) echo "error: unknown option '$arg'" >&2; echo >&2; usage >&2; exit 2 ;;
    *) named+=("$arg") ;;
  esac
done
if [ "$all" = 1 ]; then
  inputs=()
elif [ "${#named[@]}" -gt 0 ]; then
  inputs=()
  wispr_flow=0
  for name in "${named[@]}"; do
    if [ "$name" = wispr-flow ]; then wispr_flow=1; else inputs+=("$name"); fi
  done
  # Asked for by name and nothing else: `nix flake update` with no inputs
  # would update all of them.
  if [ "${#inputs[@]}" -eq 0 ]; then flake_update=0; fi
fi

cd "$ROOT"

if ! git diff --quiet -- flake.lock || ! git diff --cached --quiet -- flake.lock; then
  echo "error: flake.lock has uncommitted changes; commit or discard them first" >&2
  echo "       (the update commits the lock file and must start from a clean one)." >&2
  exit 1
fi

# The committed contents of a file, as an object name that changes when
# they do.
committed() {
  git rev-parse --quiet --verify "HEAD:$1" || true
}

before="$(committed flake.lock)"
pin_before="$(committed "$WISPR_FLOW_PIN")"

if [ "$wispr_flow" = 1 ]; then
  "$SCRIPTS/update_wispr_flow.sh" \
    || echo "warning: Wispr Flow was not checked for a new build (see above); carrying on." >&2
fi

if [ "$flake_update" = 1 ]; then
  if [ "${#inputs[@]}" -gt 0 ]; then
    echo "Updating inputs: ${inputs[*]}"
  else
    echo "Updating all flake inputs"
  fi
  nix flake update "${inputs[@]+"${inputs[@]}"}" --commit-lock-file
fi

after="$(committed flake.lock)"
pin_after="$(committed "$WISPR_FLOW_PIN")"

changed=0
if [ "$before" != "$after" ]; then changed=1; fi
if [ "$pin_before" != "$pin_after" ]; then
  # Only the x86_64 machines install Wispr Flow; upstream builds it for
  # nothing else (modules/nixos/wispr-flow).
  if [ "$(uname -m)" = x86_64 ]; then
    changed=1
  else
    echo "Wispr Flow's pin moved, but this machine does not install it."
  fi
fi

if [ "$changed" != 1 ] && [ "$force_rebuild" != 1 ]; then
  echo "Already up to date: nothing changed, nothing to rebuild."
  echo "(Use --rebuild to rebuild anyway.)"
  exit 0
fi
if [ "$changed" != 1 ]; then
  echo "Nothing changed; rebuilding anyway (--rebuild)."
fi

# Each machine rebuilds its own flake output.
case "$(uname -m)" in
  aarch64) "$SCRIPTS/build_aarch64_mac.sh" ;;
  x86_64) "$SCRIPTS/build_amd64_metal.sh" ;;
  *) echo "error: no rebuild script for $(uname -m)." >&2; exit 1 ;;
esac

echo
echo "Changes between the booted system and the new one:"
nix store diff-closures "$BOOTED_SYSTEM" "$CURRENT_SYSTEM" || true

if [ -e "$BOOTED_SYSTEM/kernel" ] && [ -e "$CURRENT_SYSTEM/kernel" ] \
   && ! cmp -s "$BOOTED_SYSTEM/kernel" "$CURRENT_SYSTEM/kernel"; then
  echo
  echo "The kernel changed: reboot to start running the new one."
fi
