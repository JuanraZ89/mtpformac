#!/usr/bin/env bash
# Publishes the version in VERSION: tests, builds, signs, and uploads the app and its feed to a GitHub release.
# Every installed copy takes it from there by itself, so nothing here is left to remembering.
#   scripts/release.sh            does everything except publishing, and leaves the files in build/release
#   scripts/release.sh --publish  also publishes
# What is new goes in CHANGELOG.md, under "## <version>".
set -euo pipefail
cd "$(dirname "$0")/.."
NAME=MTPforMac; TITLE="MTP for Mac"; REPO=ounce-jailbreak/mtpformac
VERSION="$(tr -d '[:space:]' < VERSION)"; TAG="v$VERSION"; OUT="$PWD/build/release"
fail() { echo "$1" >&2; exit 1; }

[[ -z "$(git status --porcelain)" ]] || fail "There are changes without a commit."
NOTES="$(awk -v title="## $VERSION" '$0 == title { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md)"
[[ -n "${NOTES//[[:space:]]/}" ]] || fail "CHANGELOG.md says nothing about $VERSION."
if [[ "${1:-}" == --publish ]]; then
  git fetch -q origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main is not pushed."
  if gh release view "$TAG" --repo "$REPO" > /dev/null 2>&1; then fail "$TAG is already published: raise VERSION."; fi
fi

swift build --build-tests 2>&1 | tail -1
pids=(); logs="$(mktemp -d)"
for suite in LingoTests MCPKitTests MTPKitTests; do swift test --skip-build --filter "$suite" > "$logs/$suite.log" 2>&1 & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid" || fail "Tests failed: $logs"; done
echo "Tests passed."

scripts/bundle.sh --release
source scripts/signing.sh
TOOLS="$(find .build/release-build/artifacts -type d -path '*parkle/bin' | head -1)"
[[ -x "$TOOLS/generate_appcast" ]] || fail "Sparkle's tools are missing: swift package resolve"
if [[ -d "$OUT" ]]; then rm -rf "${OUT:?}"; fi
mkdir -p "$OUT"
ZIP="$OUT/$NAME-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "build/$TITLE.app" "$ZIP"
printf '%s\n' "$NOTES" > "$OUT/$NAME-$VERSION.md"
"$TOOLS/generate_appcast" --ed-key-file "$UPDATE_KEY" --embed-release-notes --download-url-prefix "https://github.com/$REPO/releases/download/$TAG/" --link "https://github.com/$REPO" "$OUT"

# The zip as somebody will get it, checked with the key the installed copies have.
check="$(mktemp -d)"
ditto -x -k "$ZIP" "$check"
codesign --verify --deep --strict "$check/$TITLE.app" || fail "The app in the zip does not verify."
SIGNATURE="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$OUT/appcast.xml" | head -1)"
[[ -n "$SIGNATURE" ]] || fail "The feed has no signature."
"$TOOLS/sign_update" --verify --ed-key-file "$UPDATE_KEY" "$ZIP" "$SIGNATURE" || fail "The signature is not good."
grep -q "releases/download/$TAG/$NAME-$VERSION.zip" "$OUT/appcast.xml" || fail "The feed points somewhere else."
if LC_ALL=C grep -rqa "$HOME" "$check/$TITLE.app"; then fail "The app carries paths of this computer."; fi
echo "Ready in $OUT"

if [[ "${1:-}" == --publish ]]; then
  gh release create "$TAG" "$ZIP" "$OUT/appcast.xml" --repo "$REPO" --title "$TITLE $VERSION" --notes "$NOTES"
fi
