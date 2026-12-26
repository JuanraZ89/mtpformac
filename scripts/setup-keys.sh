#!/usr/bin/env bash
# Once per project, by whoever publishes: makes the signing certificate and the update key in ~/.config/mtpformac-release.
# Keep a copy somewhere safe. Without the update key, the copies already installed can never be updated again.
set -euo pipefail
cd "$(dirname "$0")/.."
KEYS="${RELEASE_KEYS:-$HOME/.config/mtpformac-release}"; NAME="MTP for Mac Open Source"
[[ -e "$KEYS" ]] && { echo "$KEYS already exists: nothing done." >&2; exit 1; }
umask 077
mkdir -p "$KEYS"

cat > "$KEYS/key.swift" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: false, encoding: .utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
swift "$KEYS/key.swift" "$KEYS/sparkle_private_key" > Resources/sparkle_public_key.txt
chmod 644 Resources/sparkle_public_key.txt
rm "$KEYS/key.swift"

openssl rand -hex 24 > "$KEYS/keychain_password"
PASSWORD="$(cat "$KEYS/keychain_password")"
cat > "$KEYS/certificate.conf" <<CONF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CONF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$KEYS/certificate.conf" -keyout "$KEYS/certificate_key.pem" -out "$KEYS/certificate.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$KEYS/certificate_key.pem" -in "$KEYS/certificate.pem" -out "$KEYS/certificate.p12" -passout "file:$KEYS/keychain_password"
# A keychain of its own: nothing is added to the login one, and codesign never has to ask.
security create-keychain -p "$PASSWORD" "$KEYS/signing.keychain-db"
security set-keychain-settings "$KEYS/signing.keychain-db"
security import "$KEYS/certificate.p12" -k "$KEYS/signing.keychain-db" -P "$PASSWORD" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYS/signing.keychain-db" > /dev/null
rm "$KEYS/certificate_key.pem" "$KEYS/certificate.conf"
chmod 600 "$KEYS"/*
echo "Made $KEYS. The public key is in Resources/sparkle_public_key.txt: commit it."
