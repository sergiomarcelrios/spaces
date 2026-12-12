#!/bin/zsh
# Creates (once) a self-signed code-signing identity "Spaces Dev" in the login keychain.
# A stable identity keeps TCC (Accessibility) grants valid across rebuilds.
set -euo pipefail
NAME="Spaces Dev"
KC="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KC" >/dev/null 2>&1; then
  echo "cert: '$NAME' already present"
  exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cfg" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$TMP/cfg" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" >/dev/null 2>&1
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/id.p12" -passout pass:spaces >/dev/null 2>&1
# -A: any app may use the key without a prompt (personal dev identity).
security import "$TMP/id.p12" -k "$KC" -P spaces -A -T /usr/bin/codesign >/dev/null
echo "cert: created '$NAME'"
