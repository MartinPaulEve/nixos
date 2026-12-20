#!/usr/bin/env bash
# Tests for scripts/update.sh.
#
# Each case runs the script in a throwaway repository with a stand-in for
# `nix` that only notes which flake inputs it was asked to update and leaves
# the lock file alone, so the script stops at "already up to date": nothing
# is downloaded, built or switched.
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

# The inputs `update.sh ARGS...` asks for, sorted, on one line.
updated_by() {
  local dir="$WORK/repo"
  rm -rf "$dir"
  mkdir -p "$dir/scripts"
  cp "$REPO/scripts/update.sh" "$dir/scripts/"
  cp "$REPO/flake.lock" "$dir/"
  git -C "$dir" init -q
  git -C "$dir" add -A
  git -C "$dir" -c user.name=test -c user.email=test@example.invalid commit -q -m lock
  export UPDATED="$WORK/updated"
  rm -f "$UPDATED"
  PATH="$WORK/bin:$PATH" "$dir/scripts/update.sh" "$@" > /dev/null 2>&1 \
    || { echo "update.sh failed"; return; }
  sort "$UPDATED" | paste -sd' '
}

# The weekly run covers everything the system's packages are built from:
# both nixpkgs branches, and Home Manager.
check "default-updates-every-nixpkgs-and-home-manager" \
  "$(updated_by)" "home-manager nixpkgs nixpkgs-php"
check "named-inputs-only" "$(updated_by herdr)" "herdr"
check "all-names-no-input" "$(updated_by --all)" ""

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
