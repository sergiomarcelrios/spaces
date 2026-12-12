#!/bin/zsh
# Release build → build/Spaces.app, signed with the stable "Spaces Dev" identity.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
"$ROOT/Scripts/cert.sh" >/dev/null

for prod in Spaces spacesctl; do
  if ! OUT=$(swift build -c release --product $prod 2>&1); then
    print -- "$OUT" | grep -E "error:" | grep -v "Build failed\|nonzero exit" | sort -u | head -20
    echo "build failed ($prod)"; exit 1
  fi
done
BIN=$(swift build -c release --show-bin-path)
[[ -x "$BIN/Spaces" && -x "$BIN/spacesctl" ]] || { echo "build failed"; exit 1; }

APP="$ROOT/build/Spaces.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Spaces" "$BIN/spacesctl" "$APP/Contents/MacOS/"
BUILD_NO=$(date +%Y%m%d%H%M%S)
sed "s/__BUILD__/$BUILD_NO/" Resources/Info.plist > "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# SwiftPM resource bundles (e.g. KeyboardShortcuts localizations)
for b in "$BIN"/*.bundle(N); do cp -R "$b" "$APP/Contents/Resources/"; done

codesign --force --deep --options=0 -s "Spaces Dev" --identifier io.github.sergiomarcelrios.spaces "$APP" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$APP" && echo "built + signed: $APP ($BUILD_NO)"
