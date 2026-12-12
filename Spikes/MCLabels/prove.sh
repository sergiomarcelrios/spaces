#!/bin/zsh
# Spike: Mission Control labels on macOS 27.0.1 (run from repo root; needs SpacesProbe + Spaces.app).
# Findings (2026-11-09):
#  - MC UI is owned by the WindowManager process (not Dock). Per display: AXGroup id=mc.display (frame = display,
#    top-left coords) → AXGroup "Spaces Bar" id=mc.spaces → AXList id=mc.spaces.list → AXButton per Space (CGS order),
#    plus AXButton id=mc.spaces.add. Groups exist only while MC is visible → cheap open/close detection (5 Hz).
#  - Button AXPosition = CENTER of the thumbnail, AXSize = real size. Collapsed bar: y=-33 (thumb off-screen), native
#    title pill at y+53=20. Hover-expanded: y=102, native title at y+53=155. Same offset in both states.
#  - NSPanel at CGShieldingWindowLevel()+1 with [.canJoinAllSpaces,.stationary] renders above MC on every display.
# Result: labels detected in ~4 ms after MC open, exact overlay on 3 displays, collapsed + expanded. PASS.
P=Tests/probe.sh; C=/Applications/Spaces.app/Contents/MacOS/spacesctl
open -a "Mission Control"; sleep 1.5
$P ax-tree WindowManager 14 | jq -c '.. | objects | select(.id?=="mc.spaces.list") | [.children[] | {title, frame}]'
$C mc state | jq -c '{open, detectMs, n: (.labels|length)}'
$P key 53 >/dev/null
