#!/bin/bash
# Prepare the SwiftPM download cache. SwiftPM still verifies the artifact
# against the manifest in the locked Sparkle revision before extraction.
set -euo pipefail
cd "$(dirname "$0")/.."
cache="$PWD/.build/PackageCache/artifacts"
mkdir -p "$cache"
url="https://github.com/sparkle-project/Sparkle/releases/download/2.8.0/Sparkle-for-Swift-Package-Manager.zip"
expected="dfb69c5b4d040a162c8076817e96ef635f5627f3af606222376c870e03b9f8ca"
# Match SwiftPM's URL-derived cache key. A future change to the key is a
# cache miss, so SwiftPM can still use its own download mechanism.
archive="$cache/$(printf '%s' "$url" | LC_ALL=C tr -c '[:alnum:]_' '_')"

verified() {
    [[ -f "$1" && ! -L "$1" ]] && [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$expected" ]]
}

if verified "$archive"; then exit 0; fi
if [[ -e "$archive" || -L "$archive" ]]; then
    echo "Unexpected Sparkle download. Inspect the local .build/PackageCache/artifacts directory." >&2
    exit 1
fi
download="$(mktemp "$cache/.sparkle.XXXXXXXX")"
trap '/bin/rm -f -- "$download"' EXIT
curl -q --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --connect-timeout 15 --max-time 150 --retry 2 --output "$download" "$url"
if ! verified "$download"; then
    echo "Sparkle archive checksum mismatch. Stopping before extraction." >&2
    exit 1
fi
mv "$download" "$archive"
printf '%s\n' 'Verified Sparkle download.'
