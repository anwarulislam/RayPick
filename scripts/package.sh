#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
dest="$PWD/.build/release"
stage="$work/volume"
app="$stage/RayPick.app"
mkdir -p "$stage" "$dest"
UNIVERSAL=1 ./build.sh "$app"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/RayPick" -verify_arch "$arch"
done
plutil -lint "$app/Contents/Info.plist"
test -s "$app/Contents/Resources/RayPick.icns"
test -f "$app/Contents/Resources/login.sh"
"$app/Contents/MacOS/RayPick" --test
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname RayPick -srcfolder "$stage" "$dest/RayPick.dmg"
hdiutil verify -quiet "$dest/RayPick.dmg"
cd "$dest"
shasum -a 256 RayPick.dmg > RayPick.dmg.sha256
shasum -a 256 -c RayPick.dmg.sha256
