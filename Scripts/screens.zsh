#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h:h}"
swift build --target VaultCore
build="$(swift build --show-bin-path)"
qa="$PWD/.build/ScreenCheck.app/Contents"
mkdir -p "$qa/MacOS" "$qa/Resources" artifacts
ditto Assets "$qa/Resources/Assets"
files=(Sources/LocalVault/*.swift)
swiftc -parse-as-library -I "$build" "$build/VaultCore.o" "${(@)files:#Sources/LocalVault/App.swift}" Scripts/QA/Screens.swift -o "$qa/MacOS/ScreenCheck"
"$qa/MacOS/ScreenCheck"
