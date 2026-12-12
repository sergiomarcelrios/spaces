#!/bin/zsh
# Builds the ground-truth probe as a signed background app (~/Applications/SpacesProbe.app) so it holds its own
# TCC grants (Accessibility + Screen Recording) independent of Terminal and of Spaces.app.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product spacesprobe 2>&1 | grep -E "error" && exit 1
BIN=$(swift build -c release --show-bin-path)
APP="$HOME/Applications/SpacesProbe.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/spacesprobe" "$APP/Contents/MacOS/spacesprobe"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>spacesprobe</string>
<key>CFBundleIdentifier</key><string>io.github.sergiomarcelrios.spaces.probe</string>
<key>CFBundleName</key><string>SpacesProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PL
codesign --force -s "Spaces Dev" --identifier io.github.sergiomarcelrios.spaces.probe "$APP" 2>&1 | grep -v "replacing existing" || true
echo "probe: $APP"
