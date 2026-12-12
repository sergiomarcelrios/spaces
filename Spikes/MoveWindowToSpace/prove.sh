#!/bin/zsh
# Spike: move a window to another Space without SIP (macOS 27.0.1).
# Findings (2026-11-09), verified with SLSCopySpacesForWindows:
#  - Own windows (Spaces.app): SLSMoveWindowsToManagedSpace ✔, Add+RemoveWindowsFromSpaces ✔, compat-ID ✘.
#  - Other apps' windows (TextEdit): sls ✘, addremove ✘, compat ✘ (silently ignored by WindowServer).
#  - Fallback drag-with-switch ✔: synthetic mouse-down on the title bar + small drag, swipe-switch Space while held,
#    release → window lands on the target Space (~1.4 s incl. switch). SpaceMover remembers the working method.
C=/Applications/Spaces.app/Contents/MacOS/spacesctl; P=Tests/probe.sh
f=$(mktemp -t movetest).txt; echo spike > $f; open -F -a TextEdit $f; sleep 2
W=$($P cgwindows | jq -r --arg n ${f:t} '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains($n)))][0].id')
T=${1:-2}
for m in sls addremove compat drag; do echo "$m: $($C window move-to-space $W $T $m | jq -c '{ok,spaces,ms}')"; done
true  # (never quit the user's TextEdit)
