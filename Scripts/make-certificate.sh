#!/bin/bash
# Creates a local code signing certificate, so macOS remembers the app's permissions between
# builds. It stays in your login keychain and is only good for apps you build on this Mac.
# To undo it, delete "SiliconSpeech Dev" in Keychain Access.
set -euo pipefail
name="SiliconSpeech Dev"
if security find-certificate -c "$name" >/dev/null 2>&1; then
  echo "\"$name\" already exists."
  exit 0
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
password=$(/usr/bin/openssl rand -hex 16)
cat > "$work/request.conf" <<CONF
[req]
distinguished_name = subject
x509_extensions = extensions
prompt = no
[subject]
CN = $name
[extensions]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/request.conf" \
  -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/certificate.pem" -name "$name" \
  -out "$work/identity.p12" -passout "pass:$password"
# Only codesign may use the key without asking.
security import "$work/identity.p12" -k "$(security login-keychain | tr -d ' "')" -P "$password" -T /usr/bin/codesign >/dev/null
echo "Created \"$name\". If macOS asks whether codesign may use it, choose Always Allow."
