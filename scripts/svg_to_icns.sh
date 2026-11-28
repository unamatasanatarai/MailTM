#!/usr/bin/env bash
# Regenerates Resources/AppIcon.png and Resources/AppIcon.icns from Resources/AppIcon.svg.
# Uses Quick Look (qlmanage) to rasterize the SVG, sips to resize, iconutil to pack.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

svg="Resources/AppIcon.svg"
[[ -f "$svg" ]] || { printf 'Error: %s not found\n' "$svg" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/appicon.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# Quick Look always composites onto opaque white, so render over white and over black
# and recover the real alpha (including the soft shadow) from the difference.
mkdir -p "$tmp/w" "$tmp/b"
cp "$svg" "$tmp/w/AppIcon.svg"
sed -E 's|(<svg[^>]*>)|\1<rect width="100%" height="100%" fill="#000"/>|' "$svg" >"$tmp/b/AppIcon.svg"
qlmanage -t -s 1024 -o "$tmp/w" "$tmp/w/AppIcon.svg" >/dev/null 2>&1
qlmanage -t -s 1024 -o "$tmp/b" "$tmp/b/AppIcon.svg" >/dev/null 2>&1
for f in "$tmp/w/AppIcon.svg.png" "$tmp/b/AppIcon.svg.png"; do
    [[ -f "$f" ]] || { printf 'Error: Quick Look failed to render %s\n' "$svg" >&2; exit 1; }
done
master="$tmp/AppIcon.png"
swift scripts/matte.swift "$tmp/w/AppIcon.svg.png" "$tmp/b/AppIcon.svg.png" "$master"

iconset="$tmp/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$master" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$master" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done

iconutil -c icns "$iconset" -o Resources/AppIcon.icns
cp "$master" Resources/AppIcon.png
printf '%s\n' "✅ Icon generated: Resources/AppIcon.icns, Resources/AppIcon.png"
