#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-$HOME/Applications/RayPick.app}"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
binary="$app/Contents/MacOS/RayPick"
compile() {
    # Omit local symbols at link time, before assembling and signing the app.
    swiftc -Osize -Xlinker -x -swift-version 5 -target "$1-apple-macosx13.0" *.swift -o "$2"
}
if [[ "${UNIVERSAL:-0}" == 1 ]]; then
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    compile arm64 "$work/arm64"
    compile x86_64 "$work/x86_64"
    lipo -create "$work/arm64" "$work/x86_64" -output "$binary"
else
    compile "$(uname -m)" "$binary"
fi
cp Info.plist "$app/Contents/"
cp login.sh "$resources/"
./scripts/icon.sh Assets/RayPick.png "$resources/RayPick.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
