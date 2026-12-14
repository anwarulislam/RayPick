#!/bin/bash
set -euo pipefail
input="$1"
output="$2"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Keep the optimized 512px PNG intact. iconutil re-encodes it as full RGBA.
for size in 16 32 64 128; do
    sips -z "$size" "$size" "$input" --out "$work/$size.png" >/dev/null
done
perl -e '
    use strict;
    my $icons = "";
    for my $type (qw(icp4 icp5 ic12 ic07 ic09)) {
        my $path = shift;
        open my $file, "<:raw", $path or die "$path: $!";
        local $/;
        my $png = <$file>;
        $icons .= pack("a4N", $type, length($png) + 8) . $png;
    }
    die "RayPick icon exceeds 100 KB\n" if length($icons) + 8 > 100000;
    print pack("a4N", "icns", length($icons) + 8), $icons;
' "$work"/{16,32,64,128}.png "$input" > "$output"
