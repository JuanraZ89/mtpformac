#!/usr/bin/env bash
# Draws the icon again from the app's own art and packs it into Resources/MTPforMac.icns.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product MTPforMac
work="$(mktemp -d)"
.build/debug/MTPforMac --icon "$work/MTPforMac.iconset"
iconutil -c icns "$work/MTPforMac.iconset" -o Resources/MTPforMac.icns
echo "Resources/MTPforMac.icns, drawn in $work"
