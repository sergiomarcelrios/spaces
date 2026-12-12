#!/bin/zsh
# Phase 8 — Notes & checklists: ⌃⌥N, typing, close/reopen, drag + remembered position, ⌘⇧W dock, Quick Switcher
# ⌘T / ⌘H, checklist editing, notes stay on their Space, move to Space / display, restore after restart.
# Only notes this test creates are touched.
source "${0:a:h}/lib.sh"
L=$(ctl spaces list)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
[[ -n $D && $D != null ]] || { bad "need a display with ≥2 Spaces"; summary; exit 1; }
AI=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L); BI=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].index' <<<$L)
AU=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].uuid' <<<$L); BU=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].uuid' <<<$L)
CUR=$(jq -r --arg d $D '.[]|select(.display==$d and .current).index' <<<$L)
MAIN=$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0).uuid')
ORIG=$(ctl spaces records); ORIG_IDS=$(ctl notes list | jq -c '[.[].id]')
ctl settings set notesHidden false >/dev/null
mine() { ctl notes list | jq -c --argjson o "$ORIG_IDS" '[.[]|select(.id as $i|$o|index($i)|not)]'; }
N() { ctl notes show $1; }
onscr() { probe cgwindows | jq -r --arg n "Spaces Note $1" '[.[]|select(.name==$n)][0].onscreen // false'; }
cg() { N $1 | jq -r --argjson H $PRIMARY_H '.panel as $p|$p.frame|"\(.x|floor) \(($H-.y-.h+$p.titlebar)|floor) \(.w|floor) \(.h|floor)"'; }   # panel frame (CG), y = content top   # panel frame, CG coords
click() { probe mdown $1 $2 >/dev/null; probe mup $1 $2 >/dev/null; sleep 0.3; }
# pointer on display D (⌃⌥N / ⌘0 act on the display under the pointer)
SCR=$(probe screens | jq -r --arg d $D '.[]|select(.uuid==$d).frame')
probe move $(jq -r '.x + .w/2' <<<$SCR) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$SCR) >/dev/null
ctl space goto $AI >/dev/null; sleep 0.8
ctl space rename $AU "Notes Alpha" >/dev/null
[[ $(ctl notes list $AU | jq length) == 0 ]] || bad "Space A already has notes (test assumes none)"

# ---------- ⌃⌥N creates + focuses; typing goes into it
quiet; probe key 45 ctrl+alt >/dev/null; sleep 0.8
T1=$(mine | jq -r '.[0].id')
eq "⌃⌥N creates a note on this Space" "$(N $T1 | jq -r '"\(.kind) \(.space)"')" "text $AU"
eq "…its panel is key and on screen" "$(N $T1 | jq -r '"\(.panel.key) \(.panel.onActiveSpace)"') $(onscr $T1)" "true true true"
probe type "Buy milk" >/dev/null; sleep 0.4
eq "typing goes into the note" "$(N $T1 | jq -r .text)" "Buy milk"
eq "title = first line" "$(N $T1 | jq -r .title)" "Buy milk"
quiet; probe key 45 ctrl+alt >/dev/null; sleep 0.5
eq "⌃⌥N again doesn't create a second note" "$(mine | jq length) $(ctl notes state | jq -r .key)" "1 $T1"

# ---------- × closes, ⌃⌥N reopens
read X Y W H <<<"$(cg $T1)"
quiet; click $(( X + W - 15 )) $(( Y + 14 ))
eq "× closes the note (kept)" "$(N $T1 | jq -r '"\(.closed) \(.panel|length)"')" "true 0"
quiet; probe key 45 ctrl+alt >/dev/null; sleep 0.6
eq "⌃⌥N reopens closed notes" "$(N $T1 | jq -r '"\(.closed) \(.panel.visible) \(.text)"')" "false true Buy milk"

# ---------- drag by the header; position remembered
read X Y W H <<<"$(cg $T1)"; Y=$((Y + 2))   # grip: the header
F0=$(N $T1 | jq -c .frame)
quiet; probe mdown $((X+60)) $((Y+12)) >/dev/null; probe mdrag $((X-140)) $((Y+162)) 10 >/dev/null; probe mup $((X-140)) $((Y+162)) >/dev/null; sleep 0.5
near "drag moves the note (x)" "$(N $T1 | jq '.frame.x|floor')" $(( $(jq '.x|floor' <<<$F0) - 200 )) 3
near "…(y)" "$(N $T1 | jq '.frame.y|floor')" $(( $(jq '.y|floor' <<<$F0) - 150 )) 3
eq "saved frame = panel frame" "$(N $T1 | jq -c '[.frame.x,.frame.y]|map(floor)')" "$(N $T1 | jq -c '[.panel.frame.x,.panel.frame.y]|map(floor)')"

# ---------- ⌘⇧W dock / undock
ctl notes focus $T1 >/dev/null; sleep 0.3
FB=$(N $T1 | jq -c .frame)
quiet; probe key 13 cmd+shift >/dev/null; sleep 0.6
S=$(N $T1); VF=$(ctl window screens | jq -c --arg d $D '.[]|select(.uuid==$d).visible')
eq "⌘⇧W docks the note" "$(jq -r '"\(.docked) \(.panel.shadow) \(.frame.w|floor)"' <<<$S)" "true false 230"
EDGE=$(jq -r .edge <<<$S)
if [[ $EDGE == right ]]; then near "…flush against the right edge" "$(jq '(.frame.x+.frame.w)|floor' <<<$S)" "$(jq '(.x+.w)|floor' <<<$VF)" 1
else near "…flush against the left edge" "$(jq '.frame.x|floor' <<<$S)" "$(jq '.x|floor' <<<$VF)" 1; fi
quiet; probe key 13 cmd+shift >/dev/null; sleep 0.6
eq "⌘⇧W again undocks to where it was" "$(N $T1 | jq -c '[.docked,.frame.x,.frame.y,.frame.w,.frame.h]|map(if type=="number" then floor else . end)')" "$(jq -c '[false,.x,.y,.w,.h]|map(if type=="number" then floor else . end)' <<<$FB)"

# ---------- Quick Switcher ⌘T: new checklist for the selected Space; typing items
quiet; probe key 29 cmd >/dev/null; sleep 0.4; probe type "notes alpha" >/dev/null; sleep 0.3
eq "switcher selects Space A" "$(ctl switcher state | jq -r '.rows[0]')" "Notes Alpha"
probe key 17 cmd >/dev/null; sleep 0.8
T2=$(mine | jq -r --arg a $T1 '[.[]|select(.id!=$a)][0].id')
eq "⌘T creates a checklist on the selected Space" "$(N $T2 | jq -r '"\(.kind) \(.space) \(.panel.key)"')" "checklist $AU true"
probe type "eggs" >/dev/null; probe key 36 >/dev/null; sleep 0.3; probe type "bread" >/dev/null; sleep 0.4
eq "type + Return adds items" "$(N $T2 | jq -c '[.items[].text]')" '["eggs","bread"]'
read X Y W H <<<"$(cg $T2)"
quiet; click $(( X + 17 )) $(( Y + 28 + 6 + 10 ))
eq "clicking a checkbox checks the item" "$(N $T2 | jq -c '[.items[].done]')" '[true,false]'
ctl notes check $T2 2 >/dev/null
eq "progress shows in the title bar" "$(N $T2 | jq -c '[.items[].done]')" '[true,true]'

# ---------- notes stay on their Space
ctl space goto $BI >/dev/null; sleep 1
eq "other Space: notes not on screen" "$(onscr $T1) $(onscr $T2)" "false false"
ctl space goto $AI >/dev/null; sleep 1
eq "back on their Space: on screen again" "$(onscr $T1) $(onscr $T2)" "true true"

# ---------- move to Space / display
ctl notes move $T2 $BI >/dev/null; sleep 0.5
eq "move to Space B: gone from A" "$(N $T2 | jq -r .space) $(onscr $T2)" "$BU false"
ctl space goto $BI >/dev/null; sleep 1
eq "…shows up on B" "$(onscr $T2)" "true"
ctl space goto $AI >/dev/null; sleep 0.8
ctl notes move-display $T1 $MAIN >/dev/null; sleep 0.6
MS=$(ctl spaces list | jq -r --arg d $MAIN '.[]|select(.display==$d and .current).uuid')
MVF=$(ctl window screens | jq -c --arg d $MAIN --argjson H $PRIMARY_H '.[]|select(.uuid==$d).visible|.y=($H-.y-.h)')
eq "move to display: onto that display's Space" "$(N $T1 | jq -r .space) $(onscr $T1)" "$MS true"
eq "…frame inside that display" "$(jq -n --argjson f "$(N $T1 | jq .frame)" --argjson v "$MVF" '$f.x>=$v.x and $f.x+$f.w<=$v.x+$v.w and $f.y>=$v.y and $f.y+$f.h<=$v.y+$v.h')" "true"

# ---------- ⌘H in the Quick Switcher hides / shows all notes
quiet; probe key 29 cmd >/dev/null; sleep 0.4; probe key 4 cmd >/dev/null; sleep 0.4
eq "⌘H hides all notes" "$(ctl notes state | jq -r '"\(.hidden) \(.panels|length)"') $(onscr $T1)" "true 0 false"
probe key 4 cmd >/dev/null; sleep 0.5; probe key 53 >/dev/null; sleep 0.2
eq "⌘H again shows them" "$(ctl notes state | jq .hidden) $(onscr $T1)" "false true"

# ---------- restored after restart, onto the right Space
ctl notes dock $T1 >/dev/null; sleep 0.4
F1=$(N $T1 | jq -c '.frame|map_values(floor)')
restart_app; sleep 1
eq "after restart: text, docked state and frame kept" "$(N $T1 | jq -c '[.text,.docked,(.frame|map_values(floor))]')" "$(jq -c '["Buy milk",true,.]' <<<$F1)"
eq "…panel restored on its Space" "$(onscr $T1)" "true"
eq "…checklist items kept" "$(N $T2 | jq -c '[.items[]|[.text,.done]]')" '[["eggs",true],["bread",true]]'
eq "…note on a non-visible Space has no window yet" "$(N $T2 | jq '.panel|length')" "0"
ctl space goto $BI >/dev/null; sleep 1
eq "…and appears when you go there" "$(onscr $T2)" "true"
eq "notes.json holds them" "$(jq --arg a $T1 --arg b $T2 '[.data[]|select(.id==$a or .id==$b)]|length' "$HOME/Library/Application Support/Spaces/notes.json")" "2"

# ---------- convert, delete
ctl notes convert $T2 text >/dev/null
eq "checklist → text keeps the items" "$(N $T2 | jq -r .text)" "$(printf -- '- [x] eggs\n- [x] bread')"
for id in $(mine | jq -r '.[].id'); do ctl notes delete $id >/dev/null; done; sleep 0.8
eq "notes deleted, windows gone" "$(mine | jq length) $(onscr $T2)" "0 false" || probe cgwindows | jq -c --arg n "Spaces Note $T2" '[.[]|select(.name==$n)]' 

# ---------- cleanup
ctl space rename $AU "$(jq -r --arg u $AU '.[]|select(.uuid==$u).name' <<<$ORIG)" >/dev/null
ctl settings set notesHidden false >/dev/null
ctl space goto $CUR >/dev/null
summary
