#!/bin/zsh
# Phase 2 — Switching: switcher methods vs CGS, latency <150 ms, Quick Switcher keyboard spec with real
# key events, jump back (hotkey + double-tap opener), per-Space hotkeys, Last Space row, multi-display placement.
source "${0:a:h}/lib.sh"
K() { probe key "$@" >/dev/null; sleep 0.25; }          # real key event
T() { probe type "$@" >/dev/null; sleep 0.25; }
QS() { ctl switcher state; }
cur_id() { probe current | jq -r --arg d $1 '.[]|select(.display==$d).id'; }

L=$(ctl spaces list)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
[[ -n $D && $D != null ]] || { bad "need a display with ≥2 Spaces"; summary; exit 1; }
A=$(jq -r --arg d $D '[.[]|select(.display==$d)][0]' <<<$L); B=$(jq -r --arg d $D '[.[]|select(.display==$d)][1]' <<<$L)
AI=$(jq -r .index <<<$A); BI=$(jq -r .index <<<$B); AID=$(jq -r .id <<<$A); BID=$(jq -r .id <<<$B)
AU=$(jq -r .uuid <<<$A); BU=$(jq -r .uuid <<<$B)
ORIG=$(ctl spaces records)
ctl space rename $AU "QS Alpha" >/dev/null; ctl space rename $BU "QS Beta" >/dev/null
ctl space goto $AI >/dev/null

# --- switch methods & latency (CGS ground truth)
TOT=0
for i in 1 2; do
  for t in $BI $AI; do
    r=$(ctl space goto $t gesture); ms=$(jq .ms <<<$r); TOT=$(python3 -c "print($TOT+$ms)")
  done
done
AVG=$(python3 -c "print(round($TOT/4,1))")
python3 -c "import sys; sys.exit(0 if $AVG < 150 else 1)" && ok "gesture switch avg ${AVG} ms < 150 ms" || bad "switch too slow" "$AVG ms"
eq "CGS confirms gesture landed on A" "$(cur_id $D)" "$AID"
WAS=$(ctl switch desktop-shortcuts)
ctl switch desktop-shortcuts on >/dev/null
r=$(ctl space goto $BI hotkey) && eq "⌃N hotkey fallback reaches B (CGS)" "$(cur_id $D)" "$BID" || bad "hotkey fallback"
[[ $WAS == true ]] || ctl switch desktop-shortcuts off >/dev/null
r=$(ctl space goto $AI arrows) && eq "⌃←/→ fallback reaches A (CGS)" "$(cur_id $D)" "$AID" || bad "arrows fallback"

# --- put cursor on display D so the switcher opens there
SCR=$(probe screens | jq -r --arg d $D '.[]|select(.uuid==$d).frame')
PH=$PRIMARY_H
MX=$(jq -r '.x + .w/2' <<<$SCR); MY=$(jq -r --argjson H $PH '$H - (.y + .h/2)' <<<$SCR)
probe move $MX $MY >/dev/null
FRONT=$(probe frontmost)

# ⌘0 opens on cursor display, key window, previous app remembered
K 29 cmd
S=$(QS)
eq "⌘0 opens Quick Switcher" "$(jq .visible <<<$S)" "true"
eq "switcher is key window" "$(jq .isKey <<<$S)" "true"
eq "opens on cursor display" "$(jq -r .screen <<<$S)" "$D"
eq "remembers previous app" "$(jq -r .previousApp <<<$S)" "$(tr -d '"' <<<$FRONT)"
# Last Space row pinned at top (we came from B)
eq "Last Space row pinned" "$(jq -r '.rows[0]' <<<$S)" "last:QS Beta"
# ↑↓
K 125; eq "↓ moves selection" "$(QS | jq .selection)" "1"
K 126; eq "↑ moves selection" "$(QS | jq .selection)" "0"
# fuzzy type + Return = jump
T "qsbet"
eq "fuzzy search ranks QS Beta first" "$(QS | jq -r '.rows[0]')" "QS Beta"
K 36
waitfor 1 zsh -c "[[ \$($PROBE current | jq -r --arg d $D '.[]|select(.display==\$d).id') == $BID ]]" \
  && ok "type+Return jumps (CGS)" || bad "type+Return jump"
eq "switcher closed after jump" "$(QS | jq .visible)" "false"

# digits 1–9 jump by number
K 29 cmd; K $(python3 -c "print({1:18,2:19,3:20,4:21,5:23,6:22,7:26,8:28,9:25}[$AI])")
waitfor 1 zsh -c "[[ \$($PROBE current | jq -r --arg d $D '.[]|select(.display==\$d).id') == $AID ]]" \
  && ok "digit $AI jumps (CGS)" || bad "digit jump"

# ⌘Return Space page, Esc back, Esc closes & restores focus
K 29 cmd; K 125
K 36 cmd; eq "⌘↩ opens Space page" "$(QS | jq -r .page | cut -d: -f1)" "space"
K 53; eq "Esc leaves page" "$(QS | jq -r .page)" ""
K 53; eq "Esc closes" "$(QS | jq .visible)" "false"
sleep 0.3; eq "Esc returns focus to previous app" "$(probe frontmost)" "$FRONT"

# tabs: ⌘2 / ⌘1 (clear search), ⌘→ / ⌘← (keep search)
K 29 cmd; T "zz"
K 19 cmd; S=$(QS); eq "⌘2 Windows tab" "$(jq -r .tab <<<$S)" "windows"; eq "⌘2 clears search" "$(jq -r .query <<<$S)" ""
K 18 cmd; eq "⌘1 Spaces tab" "$(QS | jq -r .tab)" "spaces"
T "qs"
K 124 cmd; S=$(QS); eq "⌘→ switches tab" "$(jq -r .tab <<<$S)" "windows"; eq "⌘→ keeps search" "$(jq -r .query <<<$S)" "qs"
K 123 cmd; S=$(QS); eq "⌘← switches back" "$(jq -r .tab <<<$S)" "spaces"; eq "⌘← keeps search" "$(jq -r .query <<<$S)" "qs"
# ⌘H toggles notes, ⌘T new checklist (handlers; notes content verified in phase 8)
NOTES0=$(ctl notes list | jq -c '[.[].id]'); HID0=$(ctl notes state | jq .hidden)
K 4 cmd; eq "⌘H dispatches toggle-notes" "$(QS | jq -r .lastAction)" "toggle-notes"
K 4 cmd; eq "⌘H twice restores notes visibility" "$(ctl notes state | jq .hidden)" "$HID0"
K 17 cmd; eq "⌘T dispatches new-checklist" "$(QS | jq -r .lastAction)" "new-checklist"
ctl switcher close >/dev/null
for id in $(ctl notes list | jq -r --argjson o "$NOTES0" '.[]|select(.id as $i|$o|index($i)|not)|.id'); do ctl notes delete $id >/dev/null; done

# Opener pressed twice = jump back
ctl space goto $BI >/dev/null; ctl space goto $AI >/dev/null
probe key 29 cmd >/dev/null; sleep 0.05; probe key 29 cmd >/dev/null
waitfor 1.5 zsh -c "[[ \$($PROBE current | jq -r --arg d $D '.[]|select(.display==\$d).id') == $BID ]]" \
  && ok "double ⌘0 jumps back (CGS)" || bad "double-tap jump back" "$(ctl switcher state | jq -r .lastAction)"

# Jump-back global shortcut (⌃⌥B default)
K 11 ctrl+alt
waitfor 1.5 zsh -c "[[ \$($PROBE current | jq -r --arg d $D '.[]|select(.display==\$d).id') == $AID ]]" \
  && ok "jump-back hotkey ⌃⌥B (CGS)" || bad "jump-back hotkey"
r=$(ctl space back) && eq "space back CLI (CGS)" "$(cur_id $D)" "$BID" || bad "space back"

# Per-Space hotkey
ctl space hotkey $AU ctrl+alt+cmd+9 >/dev/null
K 25 ctrl+alt+cmd
waitfor 1.5 zsh -c "[[ \$($PROBE current | jq -r --arg d $D '.[]|select(.display==\$d).id') == $AID ]]" \
  && ok "per-Space hotkey ⌃⌥⌘9 (CGS)" || bad "per-Space hotkey"
ctl space hotkey $AU none >/dev/null

# restore names
for u in $AU $BU; do ctl space rename $u "$(jq -r --arg u $u '.[]|select(.uuid==$u).name' <<<$ORIG)" >/dev/null; done
summary
