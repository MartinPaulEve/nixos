#!/usr/bin/env bash
# Check for a new build of Wispr Flow and, if there is one, pin it.
#
# Wispr Flow (modules/nixos/wispr-flow) is installed from upstream's AppImage
# at the version and hash in modules/nixos/wispr-flow/pin.json. Upstream
# releases often, and the app cannot update itself from /nix/store, so this
# script moves the pin instead. update.sh runs it; it can also be run alone.
#
# It reads the feed the app's own updater reads: a few hundred bytes of JSON
# naming the latest version, its file, and that file's SHA-256, signed with
# one of upstream's two release keys. Those keys are built into the app, and
# are kept beside the pin file as release-key-*.pem. So nothing is
# downloaded here beyond the feed: the hash comes from it, and the image
# itself is fetched by the next rebuild, which refuses it if it does not
# match.
#
#   1. refuses to run if pin.json has uncommitted changes (the bump commits
#      it, and must not sweep an edit in progress into that commit);
#   2. fetches the feed and checks its signature against the release keys;
#   3. if it names a newer version than the pin (or the same version with a
#      different hash: a build published again), rewrites pin.json and
#      commits it, alone.
#
# Exits 0 when the pin is current, whether or not it had to move, and
# non-zero, with the pin untouched, when the feed could not be fetched or
# was not what upstream would sign.
#
# Usage:
#   update_wispr_flow.sh
#
# The release keys change only if upstream rotates them, which would show up
# here as a refused signature on every run. The new ones would then be in
# the app (search its app.asar for "BEGIN PUBLIC KEY").
set -euo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
PIN_DIR="modules/nixos/wispr-flow"
PIN="$PIN_DIR/pin.json"
# Overridable so the script can be pointed at a feed elsewhere.
FEED_URL="${WISPR_FLOW_FEED_URL:-https://dl.wisprflow.com/wispr-flow/linux/x64/latest.json}"

fail() {
  echo "error: Wispr Flow: $*" >&2
  exit 1
}

for tool in curl jq openssl; do
  command -v "$tool" > /dev/null || fail "$tool is needed to check for a new build."
done

cd "$ROOT"

if ! git diff --quiet -- "$PIN" || ! git diff --cached --quiet -- "$PIN"; then
  fail "$PIN has uncommitted changes; commit or discard them first."
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl --fail --silent --show-error --location --max-time 30 "$FEED_URL" > "$work/feed.json" \
  || fail "could not fetch the update feed ($FEED_URL)."

# One field of the feed, or nothing if it is missing or not a string.
field() {
  jq -er --arg name "$1" '.[$name] | strings' "$work/feed.json" 2> /dev/null || true
}
version="$(field version)"
url="$(field url)"
sha256="$(field sha256)"
signature="$(field signature)"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "the update feed names no valid version."
[[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || fail "the update feed has no valid SHA-256."
[ -n "$signature" ] || fail "the update feed is not signed."
# The package builds its download address from the version alone
# (package.nix), so the feed must be describing that same file.
[ "$url" = "WisprFlow-$version-x64.AppImage" ] \
  || fail "the update feed names an unexpected file ('$url')."

# What upstream signs, byte for byte.
printf 'wispr-flow-linux-update-v1\narch=x64\nversion=%s\nurl=%s\nsha256=%s\n' \
  "$version" "$url" "$sha256" > "$work/message"
printf '%s' "$signature" | base64 --decode > "$work/signature" 2> /dev/null \
  || fail "the update feed's signature is not base64."

signed=0
for key in "$PIN_DIR"/release-key-*.pem; do
  if openssl pkeyutl -verify -pubin -inkey "$key" -rawin \
       -in "$work/message" -sigfile "$work/signature" > /dev/null 2>&1; then
    signed=1
    break
  fi
done
[ "$signed" = 1 ] || fail "the update feed's signature matches neither release key; leaving $PIN alone."

# The digest as Nix writes it: base64 of the bytes, not of the hex digits.
hash="sha256-$(printf '%b' "$(printf '%s' "$sha256" | sed 's/../\\x&/g')" | base64 --wrap=0)"

current_version="$(jq -r .version "$PIN")"
current_hash="$(jq -r .hash "$PIN")"

if [ "$version" = "$current_version" ] && [ "$hash" = "$current_hash" ]; then
  echo "Wispr Flow: $current_version is the latest build."
  exit 0
fi
# Versions compare part by part, as numbers: 1.6.1000 is newer than 1.6.999.
newest="$(printf '%s\n%s\n' "$version" "$current_version" | sort --version-sort | tail -n 1)"
if [ "$newest" != "$version" ]; then
  echo "Wispr Flow: pinned at $current_version, which is newer than the feed's $version; leaving it."
  exit 0
fi

jq --null-input --arg version "$version" --arg hash "$hash" \
  '{version: $version, hash: $hash}' > "$work/pin.json"
cp "$work/pin.json" "$PIN"

if [ "$version" = "$current_version" ]; then
  subject="chore(wispr-flow): new hash for $version"
  echo "Wispr Flow: $version was published again; hash updated."
else
  subject="chore(wispr-flow): update to $version"
  echo "Wispr Flow: $current_version -> $version."
fi
# Only the pin file: anything else staged stays staged.
git commit --quiet --only --message "$subject" -- "$PIN"
