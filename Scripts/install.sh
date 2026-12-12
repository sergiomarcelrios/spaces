#!/bin/zsh
# Kill running app, replace /Applications/Spaces.app, relaunch, wait for the control socket.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC="$PWD/build/Spaces.app"
DST="/Applications/Spaces.app"
[[ -d "$SRC" ]] || { echo "no build at $SRC — run Scripts/build.sh"; exit 1; }

if pgrep -x Spaces >/dev/null; then
  "$DST/Contents/MacOS/spacesctl" app quit >/dev/null 2>&1 || true
  for i in {1..30}; do pgrep -x Spaces >/dev/null || break; sleep 0.1; done
  pkill -x Spaces 2>/dev/null || true
  sleep 0.3
fi
rm -rf "$DST"
cp -R "$SRC" "$DST"
# LaunchServices can ignore an open right after a quit; retry a few times.
for k in 1 2 3 4; do
  open "$DST"
  for i in {1..30}; do
    "$DST/Contents/MacOS/spacesctl" ping >/dev/null 2>&1 && { echo "installed + running: $DST"; exit 0; }
    sleep 0.2
  done
done
echo "installed, but app did not answer ping within 10s"; exit 1
