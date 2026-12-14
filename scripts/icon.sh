#!/bin/bash
set -euo pipefail
input="$1"
output="$2"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
icons="$work/RayPick.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$input" --out "$icons/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" "$input" --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$output"
