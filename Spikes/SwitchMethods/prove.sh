#!/bin/zsh
# Spike proof (phase 2): each Space-switch method reaches the target per CGS ground truth, with timing.
# Needs a display with ≥2 Spaces. Result on macOS 27.0.1 (2026-11-09):
#   gesture 55–80 ms (vendored ISS IOHID-augmented Dock swipe), hotkey ⌃N ~320 ms (needs desktop shortcuts on;
#   N = global desktop number in raw CGS display order), arrows ⌃←/→ ~1.1 s.
cd "$(dirname "$0")/../.."
C=/Applications/Spaces.app/Contents/MacOS/spacesctl
PAIR=($($C spaces list | jq -r 'group_by(.display) | map(select(length>1)) | .[0] | .[0:2] | .[].index'))
(( ${#PAIR} == 2 )) || { echo "need a display with 2 spaces"; exit 1; }
WAS=$($C switch desktop-shortcuts)
[[ $WAS == true ]] || $C switch desktop-shortcuts on >/dev/null
for m in gesture hotkey arrows; do
  for t in ${PAIR[2]} ${PAIR[1]}; do
    r=$($C space goto $t $m) || { echo "$m → $t FAILED"; continue; }
    gt=$(Tests/probe.sh current | jq -c '[.[].id]')
    echo "$m → space $t: $(jq -r .ms <<<$r | cut -d. -f1) ms (CGS current ids $gt)"
  done
done
[[ $WAS == true ]] || $C switch desktop-shortcuts off >/dev/null
