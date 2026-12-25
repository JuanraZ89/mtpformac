#!/usr/bin/env bash
# Draws the icon again from the app's own art and packs it into Resources/Airlock.icns.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product Airlock
work="$(mktemp -d)"
.build/debug/Airlock --icon "$work/Airlock.iconset"
iconutil -c icns "$work/Airlock.iconset" -o Resources/Airlock.icns
echo "Resources/Airlock.icns, drawn in $work"
