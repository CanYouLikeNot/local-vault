#!/bin/sh
# Run from a trusted checkout on the release Mac. This never publishes.
set -eu
umask 077
cd "$(dirname "$0")/.."
if [ "$#" -ne 3 ] || [ -z "${UPDATE_SIGNING_KEY:-}" ]; then
  echo "Set UPDATE_SIGNING_KEY to a private key file. Supply app, empty output folder and release notes." >&2
  exit 2
fi
app=$1
out=$2
notes=$3
work=$(mktemp -d "${TMPDIR:-/tmp}/verified-release.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
src=Sources/LocalVault
/usr/bin/swiftc "$src/UpdateProduct.swift" "$src/UpdateRelease.swift" "$src/UpdateStorage.swift" \
  Updates/Sign.swift -o "$work/sign"
/usr/bin/python3 Updates/package.py "$app" "$out"
mkdir "$work/test"
/usr/bin/ditto -x -k "$out"/*.zip "$work/test"
"$work/sign" "$app" "$out" "$notes" "$work/test"
