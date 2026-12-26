#!/usr/bin/env bash
# Builds build/MTP for Mac.app.
#   scripts/bundle.sh             for yourself: signed ad hoc, and without a feed, so it does not update by itself.
#   scripts/bundle.sh --release   what scripts/release.sh publishes: signed with the release certificate, follows the feed.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; NAME=MTPforMac; TITLE="MTP for Mac"
FEED="https://github.com/ounce-jailbreak/mtpformac/releases/latest/download/appcast.xml"
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
SCRATCH="$ROOT/.build/release-build"
RELEASE=0; [[ "${1:-}" == --release ]] && RELEASE=1

swift build -c release --scratch-path "$SCRATCH" --product "$NAME" 2>&1 | grep -E "error|Build" | tail -5
SPARKLE="$(find "$SCRATCH/artifacts" -type d -name Sparkle.framework -path '*macos*' | head -1)"
[[ -n "$SPARKLE" ]] || { echo "Sparkle.framework not found: swift package resolve" >&2; exit 1; }
SPARKLE="$(dirname "$SPARKLE")"

licence() { [[ -s "$2" ]] || { echo "Missing licence: $2" >&2; exit 1; }; printf '\n\n%s\n\n' "$1"; cat "$2"; }
licences() {
  echo "MTP for Mac is free software under the MIT License. It uses this open source library."
  licence "Sparkle (https://sparkle-project.org)" "$SPARKLE/../../LICENSE"
}

# Made apart and moved into place at the end, so a failed build leaves the previous app alone.
work="$(mktemp -d "$ROOT/.build/bundle.XXXXXX")"
app="$work/$TITLE.app"; contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
cp "$SCRATCH/release/$NAME" "$contents/MacOS/$NAME"
strip -x "$contents/MacOS/$NAME" 2>/dev/null
ditto "$SPARKLE/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
cp "Resources/$NAME.icns" "$contents/Resources/AppIcon.icns"
cp -R Resources/es.lproj "$contents/Resources/es.lproj"; mkdir "$contents/Resources/en.lproj"
# The first versions were called Airlock. The identifier stays, or those copies would not know that this is their update.
sed -e "s/@NAME@/$NAME/g" -e "s/@TITLE@/$TITLE/g" -e "s/@ID@/com.juanraz89.airlock/g" -e "s/@VERSION@/$VERSION/g" -e "s/@BUILD@/$BUILD/g" "Resources/$NAME.plist" > "$contents/Info.plist"
if [[ $RELEASE == 1 ]]; then
  plutil -insert SUFeedURL -string "${FEED_URL:-$FEED}" "$contents/Info.plist"
  plutil -insert SUPublicEDKey -string "$(tr -d '[:space:]' < Resources/sparkle_public_key.txt)" "$contents/Info.plist"
fi
plutil -lint -s "$contents/Info.plist"
licences > "$work/licences.txt"
textutil -convert rtf -inputencoding UTF-8 -font Helvetica -fontsize 10 "$work/licences.txt" -output "$contents/Resources/Credits.rtf"

if [[ $RELEASE == 1 ]]; then source scripts/signing.sh; else sign() { codesign --force --sign - "$@" 2>/dev/null; }; fi
inside="$contents/Frameworks/Sparkle.framework/Versions/B"
for part in "$inside"/XPCServices/*.xpc; do sign --preserve-metadata=entitlements "$part"; done
sign "$inside/Autoupdate"; sign "$inside/Updater.app"; sign "$contents/Frameworks/Sparkle.framework"
if [[ $RELEASE == 1 ]]; then sign --entitlements Resources/release.entitlements "$app"; else sign "$app"; fi
codesign --verify --deep --strict "$app"

mkdir -p build
if [[ -d "build/$TITLE.app" ]]; then rm -rf "build/${TITLE:?}.app"; fi
mv "$app" "build/$TITLE.app"
rm -rf "${work:?}"
echo "build/$TITLE.app $VERSION ($BUILD), $(du -sh "build/$TITLE.app" | cut -f1)"
