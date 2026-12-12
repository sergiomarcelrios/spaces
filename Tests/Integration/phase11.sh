#!/bin/zsh
# Phase 11 — onboarding flow (auto-show, every step, jump-back "try it", tour hand-off), grid spotlight tour
# (first run, keys, clicks, skip), grid appearance presets/custom, Advanced switching (method choice + test).
# Restores onboardingDone / gridTourDone / grid appearance / switchMethod to the user's values.
source "${0:a:h}/lib.sh"
SJ="$HOME/Library/Application Support/Spaces/settings.json"
SET0=$(jq -c '.data|{onboardingDone,gridTourDone,switchMethod,gridLineWidth,gridColorHex,gridShowNumbers,gridPadding,gridPreset}' "$SJ")
O() { ctl ui onboarding "$@"; }
TS() { ctl grid tour "$@"; }
L=$(ctl spaces list)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
AI=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L); BI=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].index' <<<$L)
AU=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].uuid' <<<$L)
CUR=$(jq -r --arg d $D '.[]|select(.display==$d and .current).index' <<<$L)
MSCR=$(ctl window screens | jq -c '.[]|select(.frame.x==0 and .frame.y==0).frame')
park() { probe move $(jq -r '.x + .w/2' <<<$MSCR) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$MSCR) >/dev/null; }
mid() { jq -r "$1 | \"\\((.x + .w/2)|floor) \\((.y + .h/2)|floor)\"" ; }
click() { probe mdown $1 $2 >/dev/null; probe mup $1 $2 >/dev/null; sleep 0.3; }

# ---------- onboarding opens by itself on a first launch
ctl settings set onboardingDone false >/dev/null
restart_app
waitfor 8 zsh -c "$CTL ui onboarding | jq -e .visible >/dev/null"
eq "first launch → welcome window" "$(O | jq -r '"\(.visible) \(.step)"')" "true welcome"
eq "steps in order" "$(for i in 1 2 3 4 5 6; do O next | jq -r .step; done | tr '\n' ' ')" "accessibility mru quickSwitcher jumpBack gridTour done "
O show accessibility >/dev/null
eq "Accessibility step shows live status (granted → not blocking)" "$(O | jq -r '"\(.accessibility) \(.blocking)"')" "true false"
O next >/dev/null
eq "mru-spaces step reads the Dock setting (off → not blocking)" "$(O | jq -r .mruOn) $(ctl system mru-spaces | jq -r .enabled)" "false false"

# ---------- jump back: try it from the onboarding page
O show jumpBack >/dev/null
eq "jump-back step waits for a try" "$(O | jq -r .jumpBackTried)" "false"
ctl space goto $AI >/dev/null; sleep 0.6; ctl space goto $BI >/dev/null; sleep 0.8
quiet; probe key 11 ctrl+alt >/dev/null; sleep 1.2      # default Jump back ⌃⌥B
eq "pressing the shortcut jumps back and the page notices" "$(O | jq -r .jumpBackTried) $(ctl spaces list | jq -r --arg d $D '.[]|select(.display==$d and .current).uuid')" "true $AU"

# ---------- grid tour from onboarding (Return = "Take the tour")
O show gridTour >/dev/null; sleep 0.5; park
quiet; probe key 36 >/dev/null; sleep 1
eq "Take the tour → onboarding on its last page, grid open with the tour" "$(O | jq -r .step) $(ctl grid state | jq -r .open) $(TS | jq -r '"\(.active) \(.id)"')" "done true true cells"
HOLE=$(TS | jq -c .hole); C1=$(ctl grid state | jq -c '.cells[0].rect')
eq "spotlight surrounds cell 1" "$(jq -n --argjson h $HOLE --argjson c "$C1" '($h.x <= $c.x and $h.y <= $c.y and ($h.x+$h.w) >= ($c.x+$c.w) and ($h.y+$h.h) >= ($c.y+$c.h))')" "true"
probe key 36 >/dev/null; sleep 0.3
eq "Return → next step" "$(TS | jq -r .id)" "numbers"
probe key 124 >/dev/null; sleep 0.3
eq "→ → next step" "$(TS | jq -r .id)" "mode"
click $(TS | jq -c .back | mid .); eq "click Back" "$(TS | jq -r .id)" "numbers"
click $(TS | jq -c .next | mid .); eq "click Next" "$(TS | jq -r .id)" "mode"
CARD=$(TS | jq -c .card); TB=$(ctl grid state | jq -c .toolbar)
eq "card sits clear of the spotlight" "$(jq -n --argjson c $CARD --argjson h "$(TS | jq -c .hole)" '($c.y >= $h.y + $h.h) or ($c.y + $c.h <= $h.y)')" "true"
click $(jq -c '{x: (.x+.w/2), y: (.y+.h+40), w: 0, h: 0}' <<<$TB | mid .)   # a click elsewhere is swallowed
eq "clicks outside the card do nothing" "$(TS | jq -r '"\(.active) \(.id)"') $(ctl grid state | jq -r '"\(.open) \(.mode)"')" "true mode true place"
probe key 36 >/dev/null; probe key 36 >/dev/null; sleep 0.3
eq "last step = layouts" "$(TS | jq -r '"\(.id) \(.step+1)/\(.count)"')" "layouts 5/5"
probe key 36 >/dev/null; sleep 0.3
eq "Done → tour over, remembered, grid stays" "$(TS | jq -r '"\(.active) \(.done)"') $(ctl grid state | jq -r .open)" "false true true"
probe key 53 >/dev/null; sleep 0.3
eq "Esc then closes the grid as usual" "$(ctl grid state | jq -r .open)" "false"
O show >/dev/null; sleep 0.3; quiet; probe key 36 >/dev/null; sleep 0.6
eq "Finish → onboarding done, window closed" "$(O | jq -r '"\(.visible) \(.done)"') $(jq .data.onboardingDone "$SJ")" "false true true"

# ---------- grid tour on the first grid open; Esc / Skip end it
ctl grid tour reset >/dev/null; park
ctl grid open main >/dev/null; sleep 0.5
eq "first grid open shows the tour" "$(TS | jq -r '"\(.active) \(.step)"')" "true 0"
probe key 53 >/dev/null; sleep 0.3
eq "Esc ends the tour, grid stays" "$(TS | jq -r '"\(.active) \(.done)"') $(ctl grid state | jq -r .open)" "false true true"
ctl grid close >/dev/null; ctl grid open main >/dev/null; sleep 0.4
eq "…and it doesn't come back" "$(TS | jq -r .active)" "false"
TS start >/dev/null; sleep 0.3
click $(TS | jq -c .skip | mid .)
eq "Skip tour button" "$(TS | jq -r .active) $(ctl grid state | jq -r .open)" "false true"
TS start >/dev/null; ctl grid close >/dev/null
eq "closing the grid ends the tour" "$(TS | jq -r .active)" "false"

# ---------- grid appearance
eq "presets" "$(ctl grid appearance | jq -c .presets)" '["default","subtle","bold","minimal","contrast"]'
eq "preset Bold applies width + colour" "$(ctl grid appearance preset bold | jq -r '"\(.preset) \(.lineWidth) \(.color)"')" "bold 4 #FF9F0A"
eq "editing a value → Custom" "$(ctl grid appearance lineWidth 6 | jq -r '"\(.preset) \(.lineWidth)"')" "custom 6"
eq "values are clamped" "$(ctl grid appearance padding 99 | jq -r .padding)" "24"
ctl grid appearance preset minimal >/dev/null; sleep 1.2
eq "saved to settings.json" "$(jq -r '.data|"\(.gridPreset) \(.gridShowNumbers) \(.gridLineWidth)"' "$SJ")" "minimal false 1"
ctl grid open main >/dev/null; sleep 0.4
eq "grid uses the new padding (minimal = 4: frame inset 4 + gap)" "$(ctl grid state | jq -r '(.cells[0].rect.x - .frame.x)|floor')" "4"
ctl grid close >/dev/null

# ---------- Advanced: switching method
R=$(ctl switch test $D)
eq "method test covers all three methods" "$(jq -c 'keys' <<<$R)" '["arrows","gesture","hotkey"]'
eq "…Dock swipe works" "$(jq '.gesture > 0' <<<$R)" "true"
eq "…and returns to the starting Space" "$(ctl spaces list | jq -r --arg d $D '.[]|select(.display==$d and .current).uuid')" "$AU"
for m in gesture arrows; do
  ctl settings set switchMethod '"'$m'"' >/dev/null
  ctl space goto $BI >/dev/null; sleep 0.4
  eq "chosen method $m is used" "$(ctl switch info | jq -r '"\(.configured) \(.last.method)"')" "$m $m"
  ctl space goto $AI >/dev/null; sleep 0.4
done
ctl settings set switchMethod '"auto"' >/dev/null
ctl ui settings Advanced >/dev/null; sleep 0.6
eq "Advanced page opens" "$(ctl ui settings state | jq -r .tab)" "Advanced"
ctl ui settings close >/dev/null

# ---------- restore the user's values
for k in onboardingDone gridTourDone switchMethod gridLineWidth gridColorHex gridShowNumbers gridPadding gridPreset; do
  ctl settings set $k "$(jq -c ".$k" <<<$SET0)" >/dev/null
done
eq "user settings restored" "$(sleep 1.2; jq -c '.data|{onboardingDone,gridTourDone,switchMethod,gridLineWidth,gridColorHex,gridShowNumbers,gridPadding,gridPreset}' "$SJ")" "$SET0"
ctl space goto $CUR >/dev/null
summary
