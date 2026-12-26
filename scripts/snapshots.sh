#!/usr/bin/env bash
# Draws screens of an app into PNG files without opening windows: scripts/snapshots.sh MTPforMac OUTDIR scene...
set -euo pipefail
APP="$1"; OUT="$2"; shift 2
mkdir -p "$OUT"
running=0
for scene in "$@"; do
  "$(dirname "$0")/../.build/debug/$APP" --snapshot "$OUT/$APP-$scene.png" --scene "$scene" ${SNAPSHOT_FLAGS:-} 2>/dev/null &
  running=$((running + 1)); [[ $((running % 4)) == 0 ]] && wait
done
wait
