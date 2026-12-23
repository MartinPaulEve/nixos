#!/usr/bin/env bash
# Tests for scripts/update_wispr_flow.sh.
#
# Each case runs the script in a throwaway repository holding a pin file and
# two release keys made up for the test, with a stand-in for `curl` that
# serves an update feed from a file. Nothing is fetched, and Wispr's real
# keys and feed are never involved. The feeds are signed here with the
# made-up keys, by openssl, exactly as upstream signs the real one.
#
#   tests/update_wispr_flow_test.sh
#
# Needs openssl and jq, as the script itself does.
set -uo pipefail

REPO="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

for tool in openssl jq git; do
  command -v "$tool" > /dev/null || { echo "error: $tool is needed to run these tests" >&2; exit 2; }
done

fails=0
ok() { echo "ok    $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }
check() { # check NAME ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then ok "$1"; else fail "$1 (got '$2', wanted '$3')"; fi
}

# The stand-in: `curl ... URL` prints $FEED_FILE, or fails as curl does when
# a server cannot be reached if there is no such file.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'CURL'
#!/usr/bin/env bash
[ -f "${FEED_FILE:-}" ] || { echo "curl: (6) Could not resolve host" >&2; exit 6; }
cat "$FEED_FILE"
CURL
chmod +x "$WORK/bin/curl"

# Three key pairs: the two "release keys" the repository trusts, and one it
# does not.
for name in first second stranger; do
  openssl genpkey -algorithm ed25519 -out "$WORK/$name.key" 2> /dev/null
  openssl pkey -in "$WORK/$name.key" -pubout -out "$WORK/$name.pub"
done

# Two digests whose base64 forms are known: of the empty string, and of "abc".
EMPTY_HEX=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
EMPTY_SRI="sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
ABC_HEX=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
ABC_SRI="sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0="

PINNED_VERSION=1.6.100
PIN=modules/nixos/wispr-flow/pin.json

# feed KEY VERSION HEX [URL] [SIGNED_HEX]: an update feed for VERSION, signed
# with KEY. URL defaults to the file name upstream gives that version;
# SIGNED_HEX is the digest the signature is made over, when the case wants it
# to differ from the one the feed states.
feed() {
  local key="$1" version="$2" hex="$3"
  local url="${4:-WisprFlow-$version-x64.AppImage}" signed="${5:-$3}"
  local signature
  signature="$(printf 'wispr-flow-linux-update-v1\narch=x64\nversion=%s\nurl=%s\nsha256=%s\n' \
      "$version" "$url" "$signed" > "$WORK/message"
    openssl pkeyutl -sign -inkey "$WORK/$key.key" -rawin -in "$WORK/message" | base64 -w0)"
  jq -n --arg version "$version" --arg url "$url" --arg sha256 "$hex" --arg signature "$signature" \
    '{version: $version, url: $url, sha256: $sha256, size: 1, signature: $signature}' > "$WORK/feed.json"
}

# A fresh repository pinned to PINNED_VERSION, everything committed.
fresh_repo() {
  DIR="$WORK/repo"
  rm -rf "$DIR"
  mkdir -p "$DIR/scripts" "$DIR/modules/nixos/wispr-flow"
  cp "$REPO/scripts/update_wispr_flow.sh" "$DIR/scripts/"
  cp "$WORK/first.pub" "$DIR/modules/nixos/wispr-flow/release-key-1.pem"
  cp "$WORK/second.pub" "$DIR/modules/nixos/wispr-flow/release-key-2.pem"
  jq -n --arg version "$PINNED_VERSION" --arg hash "$EMPTY_SRI" \
    '{version: $version, hash: $hash}' > "$DIR/$PIN"
  git -C "$DIR" init -q
  git -C "$DIR" add -A
  git -C "$DIR" -c user.name=test -c user.email=test@example.invalid commit -q -m start
}

# Run the script against $WORK/feed.json (or against nothing, with
# FEED_FILE=/nonexistent in the environment). Sets STATUS.
run() {
  FEED_FILE="${FEED_FILE:-$WORK/feed.json}" PATH="$WORK/bin:$PATH" \
    GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid \
    GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid \
    "$DIR/scripts/update_wispr_flow.sh" > "$WORK/output" 2>&1
  STATUS=$?
}

pinned() { jq -r "$1" "$DIR/$PIN"; }
commits() { git -C "$DIR" rev-list --count HEAD; }
uncommitted() { git -C "$DIR" status --porcelain | wc -l; }
succeeded() { if [ "$STATUS" -eq 0 ]; then echo yes; else echo no; fi; }
# Whatever a refused feed said, the pin is as it was and nothing was committed.
untouched() {
  if [ "$(pinned .version)" = "$PINNED_VERSION" ] && [ "$(pinned .hash)" = "$EMPTY_SRI" ] \
     && [ "$(commits)" = 1 ]; then echo yes; else echo no; fi
}

# --- A newer build -----------------------------------------------------------
fresh_repo; feed first 1.6.101 "$ABC_HEX"; run
check "newer-build-succeeds" "$(succeeded)" yes
check "newer-build-version-pinned" "$(pinned .version)" 1.6.101
# The feed gives the digest in hex; Nix wants it as base64.
check "newer-build-hash-pinned" "$(pinned .hash)" "$ABC_SRI"
check "newer-build-committed" "$(commits) $(uncommitted)" "2 0"
check "newer-build-commit-names-the-version" \
  "$(git -C "$DIR" log -1 --format=%s | grep -c '1\.6\.101')" 1
check "newer-build-commit-touches-only-the-pin" \
  "$(git -C "$DIR" show --name-only --format= HEAD)" "$PIN"

# Versions compare as numbers, part by part: 1.6.1000 is newer than 1.6.999.
PINNED_VERSION=1.6.999
fresh_repo; feed first 1.6.1000 "$ABC_HEX"; run
check "numerically-newer-build-pinned" "$(pinned .version)" 1.6.1000
fresh_repo; feed first 1.6.99 "$ABC_HEX"; run
check "numerically-older-build-left" "$(succeeded) $(untouched)" "yes yes"
PINNED_VERSION=1.6.100

# Either release key may sign.
fresh_repo; feed second 1.6.101 "$ABC_HEX"; run
check "second-release-key-accepted" "$(succeeded) $(pinned .version)" "yes 1.6.101"

# Work in progress elsewhere in the repository is not swept into the commit.
fresh_repo; echo draft > "$DIR/notes.txt"; git -C "$DIR" add notes.txt
feed first 1.6.101 "$ABC_HEX"; run
check "other-staged-work-left-staged" \
  "$(git -C "$DIR" show --name-only --format= HEAD) $(git -C "$DIR" diff --cached --name-only)" \
  "$PIN notes.txt"

# --- Nothing newer -----------------------------------------------------------
fresh_repo; feed first "$PINNED_VERSION" "$EMPTY_HEX"; run
check "same-build-changes-nothing" "$(succeeded) $(untouched)" "yes yes"
fresh_repo; feed first 1.5.900 "$ABC_HEX"; run
check "older-build-changes-nothing" "$(succeeded) $(untouched)" "yes yes"

# The same version published again with different contents: the old hash
# would no longer match what the URL serves, so the new one is taken.
fresh_repo; feed first "$PINNED_VERSION" "$ABC_HEX"; run
check "republished-build-hash-pinned" \
  "$(succeeded) $(pinned .version) $(pinned .hash) $(commits)" "yes $PINNED_VERSION $ABC_SRI 2"

# --- Feeds that must be refused ----------------------------------------------
fresh_repo; feed stranger 1.6.101 "$ABC_HEX"; run
check "unknown-signer-refused" "$(succeeded) $(untouched)" "no yes"

# A real signature, but made over a different digest from the one stated.
fresh_repo; feed first 1.6.101 "$ABC_HEX" "" "$EMPTY_HEX"; run
check "altered-hash-refused" "$(succeeded) $(untouched)" "no yes"

fresh_repo; feed first 1.6.101 "$ABC_HEX"
jq 'del(.signature)' "$WORK/feed.json" > "$WORK/unsigned.json"; mv "$WORK/unsigned.json" "$WORK/feed.json"; run
check "unsigned-feed-refused" "$(succeeded) $(untouched)" "no yes"

# Properly signed, but naming a file other than the one the package fetches
# for that version: the hash would be pinned against the wrong download.
fresh_repo; feed first 1.6.101 "$ABC_HEX" "https://example.invalid/other.AppImage"; run
check "unexpected-file-name-refused" "$(succeeded) $(untouched)" "no yes"

fresh_repo; feed first "1.6.101; rm -rf /" "$ABC_HEX"; run
check "malformed-version-refused" "$(succeeded) $(untouched)" "no yes"
fresh_repo; feed first 1.6.101 "not-a-digest"; run
check "malformed-hash-refused" "$(succeeded) $(untouched)" "no yes"
fresh_repo; echo "<html>Service Unavailable</html>" > "$WORK/feed.json"; run
check "not-json-refused" "$(succeeded) $(untouched)" "no yes"
fresh_repo; : > "$WORK/feed.json"; run
check "empty-feed-refused" "$(succeeded) $(untouched)" "no yes"

# --- Trouble that is not the feed's ------------------------------------------
fresh_repo; FEED_FILE=/nonexistent run
check "unreachable-feed-fails-and-changes-nothing" "$(succeeded) $(untouched)" "no yes"

# Like flake.lock in update.sh: the bump commits the pin file, so it must
# start from a committed one, and an edit in progress is left as it is.
fresh_repo; feed first 1.6.101 "$ABC_HEX"
jq '.version = "9.9.9"' "$DIR/$PIN" > "$WORK/edited.json"; cp "$WORK/edited.json" "$DIR/$PIN"; run
check "uncommitted-pin-refused" "$(succeeded) $(pinned .version) $(commits)" "no 9.9.9 1"

echo
if [ "$fails" -ne 0 ]; then
  echo "$fails checks failed."
  exit 1
fi
echo "All checks passed."
