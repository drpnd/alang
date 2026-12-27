#!/bin/bash
# Draw ios/app/icon.svg as the picture of the asset catalog
# ios/app/Assets.xcassets: 1024 by 1024 pixels without transparency, as
# App Store Connect wants.  Needs rsvg-convert (librsvg) and sips.
#
#   bash ios/app/make-icon.sh [SVG] [PNG]
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SVG="${1:-$HERE/icon.svg}"
PNG="${2:-$HERE/Assets.xcassets/AppIcon.appiconset/AppIcon.png}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
rsvg-convert -w 1024 -h 1024 -b white "$SVG" -o "$WORK/icon.png"
# a JPEG has no alpha channel: through one, the PNG has none either
sips -s format jpeg -s formatOptions 100 "$WORK/icon.png" --out "$WORK/icon.jpg" > /dev/null
sips -s format png "$WORK/icon.jpg" --out "$PNG" > /dev/null
echo "$PNG"
