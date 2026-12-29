#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h:h}"
top="$PWD"
mkdir -p .build/runtime dist
runtime="$top/.build/runtime"
version="v26.15.1"
nodeTree="node-$version-darwin-arm64"
hash="61736b6519adcc3142aba5a7cffe0763cd750f96b58a27ea4c95f109d9fe6515"
(
    cd "$runtime"
    if [[ ! -f "$nodeTree.tar.gz" ]]; then
        curl -fSsL --proto '=https' --max-time 180 "https://nodejs.org/dist/$version/$nodeTree.tar.gz" -o "$nodeTree.tar.gz"
    fi
    printf '%s  %s\n' "$hash" "$nodeTree.tar.gz" | shasum -a 256 -c -
    tar -xzf "$nodeTree.tar.gz" "$nodeTree/bin/node" "$nodeTree/LICENSE"
    /usr/bin/codesign --verify --strict "$nodeTree/bin/node"
)
swift build -c release
staging="$(mktemp -d "$top/dist/build.XXXXXXXX")"
app="$staging/Local Vault.app"
body="$app/Contents"
mkdir -p "$body/MacOS" "$body/Helpers" "$body/Resources/Browser"
ditto Assets "$body/Resources/Assets"
cp Scripts/Info.plist "$body/Info.plist"
cp .build/release/LocalVault "$body/MacOS/LocalVault"
# Remove absolute source paths in linker debug records before signing.
/usr/bin/strip -S "$body/MacOS/LocalVault"
/usr/bin/swiftc -O -whole-module-optimization -target arm64-apple-macosx14.0 \
    Sources/LocalVault/UpdateProduct.swift Sources/LocalVault/UpdateRelease.swift \
    Sources/LocalVault/UpdateStorage.swift Updates/InstallCore.swift Updates/Installer.swift \
    -o "$body/Helpers/ApplyUpdate"
/usr/bin/codesign --force --sign - --options runtime --timestamp=none "$body/Helpers/ApplyUpdate"
cp "$runtime/$nodeTree/bin/node" "$body/Helpers/node"
cp "$runtime/$nodeTree/LICENSE" "$body/Resources/Node-LICENCE"
cp Browser/*.mjs Browser/package.json Browser/package-lock.json "$body/Resources/Browser/"
ditto Browser/phone "$body/Resources/Browser/phone"
npm --prefix "$body/Resources/Browser" ci --prefer-offline --ignore-scripts --omit=dev --no-fund --no-audit
if [[ -e "$body/Resources/Browser/test" || -e "$body/Resources/Browser/.env" ]]; then
    print 'Unexpected development file in release payload.' >&2
    exit 1
fi
swift Scripts/AppIcon.swift "$staging/Vault.iconset"
iconutil -c icns "$staging/Vault.iconset" -o "$body/Resources/LocalVault.icns"
plutil -lint "$body/Info.plist"
/usr/bin/codesign --sign - --options runtime --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict --verbose=1 "$app"
printf '%s\n' "$app" > .build/current-bundle
printf 'Local build verified at %s\n' "$app"

