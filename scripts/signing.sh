# Sourced by bundle.sh and release.sh. The certificate and the update key live outside the repository, in $RELEASE_KEYS.
# Both were made when the app was called Airlock, and keep that name.
# Every version has to be signed with the same two: installed copies refuse an update signed with another key, and macOS
# forgets the permissions of an app whose certificate changes. scripts/setup-keys.sh makes them, once.
RELEASE_KEYS="${RELEASE_KEYS:-$HOME/.config/airlock-release}"
UPDATE_KEY="$RELEASE_KEYS/sparkle_private_key"
SIGNING_KEYCHAIN="$RELEASE_KEYS/signing.keychain-db"
SIGNING_NAME="Airlock Open Source"
[[ -s "$UPDATE_KEY" && -s "$SIGNING_KEYCHAIN" && -s "$RELEASE_KEYS/keychain_password" ]] || { echo "No release keys in $RELEASE_KEYS (scripts/setup-keys.sh)" >&2; exit 1; }
security unlock-keychain -p "$(cat "$RELEASE_KEYS/keychain_password")" "$SIGNING_KEYCHAIN"
# codesign only finds what is in the search list: the keychain is in it while each thing is signed, and no longer.
sign() {
  local list=() line result=0
  while IFS= read -r line; do line="${line#"${line%%[![:space:]]*}"}"; list+=("${line//\"/}"); done < <(security list-keychains -d user)
  security list-keychains -d user -s "${list[@]}" "$SIGNING_KEYCHAIN"
  codesign --force --options runtime --timestamp=none --keychain "$SIGNING_KEYCHAIN" --sign "$SIGNING_NAME" "$@" || result=$?
  security list-keychains -d user -s "${list[@]}"
  return $result
}
