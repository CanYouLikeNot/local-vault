#!/bin/bash
# Use a disposable app and private test key, or check the public feed read-only.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/update-checks.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
src=Sources/LocalVault
app=$(cat .build/current-bundle)
/usr/bin/swiftc -warnings-as-errors "$src"/Update*.swift "$src"/PasswordPasteboard.swift \
  Updates/InstallCore.swift Updates/ProductChecks.swift Updates/Checks.swift -o "$work/check"
if [[ "${1:-}" != "--live" ]]; then
  mkdir "$work/assets"
  /usr/bin/python3 Updates/package.py "$app" "$work/assets"
fi
"$work/check" "$app" "$work" "$@"
