#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-$HOME/Applications/RayPick.app}"
mkdir -p "$app/Contents/MacOS"
swiftc -Osize -swift-version 5 *.swift -o "$app/Contents/MacOS/RayPick"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
