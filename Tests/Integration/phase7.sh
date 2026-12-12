#!/bin/zsh
# Phase 7 — Smart arrange (rules, learning, press-again cycle), swap buttons, Arrange current window,
# per-Space layouts, Quick Switcher Windows tab. Only the test's own windows are moved (`windows test-only`);
# the user's learned placements are saved and restored.
source "${0:a:h}/lib.sh"
no_tour
MAIN=$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0).uuid')
MSPACE=$(ctl spaces list | jq -r --arg d $MAIN '.[]|select(.display==$d and .current).uuid')
ORIG_LAYOUT=$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout // "none"')
LEARNED_BAK=${TMPDIR:-/tmp}/p7-learned.json; ctl arrange learned > $LEARNED_BAK
ctl arrange forget >/dev/null
ctl settings set pickWindows false >/dev/null; ctl settings set gridPadding 6 >/dev/null
G() { ctl grid state; }
SW() { ctl swap state; }
click() { probe mdown $1 $2 >/dev/null; probe mup $1 $2 >/dev/null; sleep 0.3; }

# ---------- test windows: TextEdit A, B + probe step window S (another app)
FA=${TMPDIR:-/tmp}/p7-a.txt; FB=${TMPDIR:-/tmp}/p7-b.txt; echo A > $FA; echo B > $FB
open -F -a TextEdit $FA; sleep 1.5; open -F -a TextEdit $FB; sleep 1.5
FL=${TMPDIR:-/tmp}/p7-step.flag; touch $FL; open -n -g -a "$HOME/Applications/SpacesProbe.app" --args stepwin $FL; sleep 2
wid_of() { probe cgwindows | jq "[.[]|select(.layer==0 and (.name|contains(\"$1\")))][0].id"; }
WA=$(wid_of p7-a); WB=$(wid_of p7-b); WS=$(wid_of "Probe Step Window")
[[ $WA != null && $WB != null && $WS != null ]] && ok "test windows A=$WA B=$WB S=$WS" || bad "test windows missing"
ctl windows test-only $WA,$WB,$WS >/dev/null
scatter() { ctl window set-frame $WA 200 200 600 400 >/dev/null; ctl window set-frame $WB 300 300 600 400 >/dev/null; ctl window set-frame $WS 400 400 600 400 >/dev/null; sleep 0.3; }
scatter

# ---------- layout: big left half (1) + top-right (2) + bottom-right (3), used by this Space
LAYOUTS0=$(ctl layout list | jq -c '[.[].id]')
ctl grid open main >/dev/null; ctl grid select two-columns >/dev/null; ctl grid split 2 >/dev/null
P7=$(ctl grid save "P7 Test" | jq -r .id)
ctl grid close >/dev/null
eq "Space uses the test layout" "$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout')" "$P7"
CELLS=$(ctl layout show $P7 main); cid() { jq -r ".cells[$(($1-1))].id" <<<$CELLS; }
inside() { local f=$(ctl window frame $1) r=$(jq -c ".cells[$(($2-1))].rect" <<<$CELLS)
  jq -n --argjson g "$f" --argjson r "$r" '$g.x>=$r.x-2 and $g.y>=$r.y-2 and $g.x+$g.w<=$r.x+$r.w+2 and $g.y+$g.h<=$r.y+$r.h+2 and $g.w>=$r.w*0.9'; }
cellof() { for n in 1 2 3; do [[ $(inside $1 $n) == true ]] && { print $n; return; }; done; print 0; }

# ---------- rules: frontmost gets the biggest cell; everything gets a cell
FRONT=$(ctl windows list main | jq '.[0].wid')
R=$(ctl arrange now main)
eq "Smart arrange places all 3 windows" "$(jq '.placement|length' <<<$R)" "3"
eq "frontmost window gets the biggest cell" "$(jq ".placement[\"$FRONT\"]" <<<$R)" "1"
eq "…and is really there" "$(cellof $FRONT)" "1"
eq "every window inside its own cell" "$(for w in $WA $WB $WS; do cellof $w; done | sort | tr -d '\n')" "123"

# ---------- press again = next arrangement (deterministic cycle)
P0=$(jq -c .placement <<<$R)
R1=$(ctl arrange now main); R2=$(ctl arrange now main); R3=$(ctl arrange now main)
eq "press again → cycle 1, 2, then back to 0" "$(jq .cycle <<<$R1)$(jq .cycle <<<$R2)$(jq .cycle <<<$R3)" "120"
[[ $(jq -c .placement <<<$R1) != $P0 ]] && ok "second press gives a different arrangement" || bad "cycle didn't change placement"
eq "third press returns to the first arrangement" "$(jq -c .placement <<<$R3)" "$P0"
eq "…windows follow on screen" "$(cellof $FRONT)" "1"
ctl window set-frame $WB 500 500 500 300 >/dev/null; sleep 0.2
eq "moving a window starts over (cycle 0)" "$(ctl arrange now main | jq .cycle)" "0"

# ---------- assigned app always gets its cell, even when cycling
SB=$(ctl windows list main | jq -r --argjson s $WS '.[]|select(.wid==$s).bundleID')
ctl layout set-app $P7 3 $SB >/dev/null; CELLS=$(ctl layout show $P7 main)
scatter
R=$(ctl arrange now main)
eq "assigned app goes to its cell" "$(jq ".placement[\"$WS\"]" <<<$R) $(jq -c .fixed <<<$R)" "3 [$WS]"
cyc() { ctl arrange now main | jq ".placement[\"$WS\"]"; }
eq "…and stays there on every press" "$(cyc)$(cyc)$(cyc)" "333"
ctl layout set-app $P7 3 none >/dev/null; CELLS=$(ctl layout show $P7 main)

# ---------- learning from the user's own grid placements (picker), then used by Smart arrange
ctl settings set pickWindows true >/dev/null
ctl grid open main >/dev/null; ctl grid select $P7 >/dev/null
XY=$(G | jq -r '.cells[1].circle|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"'); quiet; click ${=XY}
probe type "Probe Step" >/dev/null; sleep 0.3; probe key 36 >/dev/null; sleep 0.5
eq "picker placement → cell 2" "$(cellof $WS)" "2"
eq "Smart arrange learned it (app → cell)" "$(ctl arrange learned | jq --arg b $SB --arg k "$P7/$(cid 2)" '.[$b][$k]')" "1"
probe key 53 >/dev/null; sleep 0.2; ctl grid close >/dev/null; ctl settings set pickWindows false >/dev/null
ctl arrange learn $SB $P7 $(cid 2) 3 >/dev/null
osascript -e 'tell application "TextEdit" to activate' >/dev/null; sleep 0.4      # S is not frontmost
scatter
R=$(ctl arrange now main)
eq "learned preference beats recency" "$(jq ".placement[\"$WS\"]" <<<$R) $(cellof $WS)" "2 2"
restart_app; ctl windows test-only $WA,$WB,$WS >/dev/null
eq "learned placements survive restart" "$(ctl arrange learned | jq --arg b $SB --arg k "$P7/$(cid 2)" '.[$b][$k]')" "3"

# ---------- swap buttons
for try in 1 2; do   # (re-arrange once if something moved the test windows meanwhile)
  scatter; R=$(ctl arrange now main); sleep 0.4
  [[ $(jq '.placement|length' <<<$R) == 3 ]] && break; print -- "    ↻ re-arrange (placed $(jq -c .placement <<<$R))"
done
S=$(SW)
eq "swap buttons appear after arranging" "$(jq .showing <<<$S)" "true"
eq "one per shared edge (1|2, 1|3, 2/3)" "$(jq -c '[.buttons[]|"\(.a)\(.b)\(.axis[0:1])"]|sort' <<<$S)" '["12c","13c","23r"]'
eq "button panels on screen" "$(probe cgwindows | jq '[.[]|select(.name=="Spaces Swap")]|length')" "3"
B=$(jq -c '.buttons[]|select(.a==2 and .b==3)' <<<$S); W2=$(jq .wa <<<$B); W3=$(jq .wb <<<$B)
XY=$(jq -r '.rect|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"' <<<$B)
quiet; click ${=XY}; sleep 0.4
eq "clicking a swap button swaps the two windows" "$(cellof $W2)$(cellof $W3)" "32"
eq "…buttons stay for another swap" "$(SW | jq .showing)" "true"
quiet; click ${=XY}; sleep 0.4
eq "…and swap back" "$(cellof $W2)$(cellof $W3)" "23"
# click elsewhere (inside a test window's own content) dismisses them
F=$(ctl window frame $(ctl windows list main | jq -r --argjson s $WS '[.[]|select(.wid!=$s)][0].wid'))
quiet; click $(jq '(.x+.w/2)|floor' <<<$F) $(jq '(.y+.h/2)|floor' <<<$F); sleep 0.5
eq "click elsewhere hides the buttons" "$(SW | jq -r '"\(.showing) \(.last.reason)"')" "false click-elsewhere"
fade() { ctl arrange now main >/dev/null; sleep 7; SW | jq -r '"\(.showing) \(.last.reason)"'; }
eqr "buttons fade after a few seconds" "false timeout" fade
eq "…panels gone" "$(probe cgwindows | jq '[.[]|select(.name=="Spaces Swap")]|length')" "0"

# ---------- Arrange current window (CLI + ⌃⌥⇧A)
ctl arrange forget >/dev/null
ctl window place $WB 1 $P7 main >/dev/null; ctl window place $WS 2 $P7 main >/dev/null
ctl window set-frame $WA 700 500 500 300 >/dev/null
osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to set index of (first window whose name contains "p7-a") to 1' >/dev/null; sleep 0.5
R=$(ctl arrange current)
eq "current window → best free cell" "$(jq -r '"\(.wid) \(.cell)"' <<<$R) $(cellof $WA)" "$WA 3 3"
ctl arrange learn com.apple.TextEdit $P7 $(cid 1) 5 >/dev/null
ctl window set-frame $WA 700 500 500 300 >/dev/null; sleep 0.2
quiet; probe key 0 ctrl+alt+shift >/dev/null; sleep 0.6
eq "⌃⌥⇧A → learned cell" "$(ctl arrange last | jq -r .action) $(cellof $WA)" "arrange-current 1"
scatter; quiet; probe key 0 ctrl+alt >/dev/null; sleep 0.8
eq "⌃⌥A = Smart arrange" "$(ctl arrange last | jq -r '"\(.action) \(.placement|length)"')" "arrange 3"
ctl swap hide >/dev/null

# ---------- Quick Switcher Windows tab
QS() { ctl switcher state; }
MSCR=$(probe screens | jq -r --arg d $MAIN '.[]|select(.uuid==$d).frame')
probe move $(jq -r '.x + .w/2' <<<$MSCR) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$MSCR) >/dev/null
park_ptr() { probe move $(jq -r '.x + .w/2' <<<$MSCR) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$MSCR) >/dev/null; }
openwin() { park_ptr; quiet; probe key 29 cmd >/dev/null; sleep 0.4; probe key 19 cmd >/dev/null; sleep 0.3; }
openwin
eq "⌘2 Windows tab lists the three actions" "$(QS | jq -c .rows)" '["action:Smart arrange","action:Manually arrange","action:Arrange current window"]'
probe key 36 >/dev/null; sleep 0.3
S=$(QS)
eq "Smart arrange opens its page" "$(jq -r .page <<<$S)" "action:smart-arrange"
eq "page: Arrange now, Save as layout, this Space's layout, all layouts, edit" \
  "$(jq -c '[.pageItems[0], .pageItems[1], .pageItems[2], (.pageItems|last)]' <<<$S)" \
  '["Arrange now","Save as layout","This Space/P7 Test ✓","Layouts/Edit / create layouts…"]'
eq "all layouts listed, current one checked" "$(jq '[.pageItems[]|select(startswith("All layouts/"))]|length' <<<$S) $(jq -r '[.pageItems[]|select(startswith("All layouts/") and endswith("✓"))][0]' <<<$S)" "$(ctl layout list | jq length) All layouts/P7 Test ✓"
scatter
probe key 36 >/dev/null; sleep 1
eq "Arrange now (Return) arranges the Space" "$(QS | jq .visible) $(ctl arrange last | jq -r '"\(.action) \(.layout) \(.placement|length)"')" "false arrange $P7 3"
# pick another layout: ↓ to "All layouts/Two columns"
openwin; probe key 36 >/dev/null; sleep 0.3
IDX=$(QS | jq '.pageItems|index("All layouts/Two columns")')
for i in {1..$IDX}; do probe key 125 >/dev/null; done; sleep 0.2
eq "↓ moves through the page" "$(QS | jq .pageSelection)" "$IDX"
probe key 36 >/dev/null; sleep 1
eq "picking a layout → this Space uses it" "$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout')" "two-columns"
eq "…and arranges into it (3 windows, 2 cells → 1 stacked)" "$(ctl arrange last | jq -r '"\(.layout) \(.stacked|length)"')" "two-columns 1"
ctl swap hide >/dev/null; ctl arrange use $P7 main >/dev/null; sleep 0.5; ctl swap hide >/dev/null
# Save as layout
openwin; probe key 36 >/dev/null; sleep 0.3; probe key 125 >/dev/null; probe key 36 >/dev/null; sleep 0.6
SAVED=$(ctl arrange last | jq -r .layout)
eq "Save as layout: new layout from what's on screen, used by this Space" \
  "$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout') $(ctl layout show $SAVED main | jq -c '[.cells[].app]|map(select(.!=""))|length')" "$SAVED 3"
ctl layout delete $SAVED >/dev/null; ctl layout assign $P7 $MSPACE >/dev/null
# Manually arrange → grid
openwin; probe key 125 >/dev/null; probe key 36 >/dev/null; sleep 0.6
eq "Manually arrange opens the grid" "$(G | jq -r '"\(.open) \(.display)"')" "true $MAIN"
ctl grid close >/dev/null
# Arrange current window
ctl window set-frame $WA 700 500 500 300 >/dev/null
cur_run() {
  osascript -e 'tell application "TextEdit" to activate' -e 'tell application "TextEdit" to set index of (first window whose name contains "p7-a") to 1' >/dev/null; sleep 0.4
  openwin; probe key 125 >/dev/null; probe key 125 >/dev/null; probe key 36 >/dev/null; sleep 0.8
  ctl arrange last | jq -r '"\(.action) \(.wid)"'
}
eqr "Arrange current window (after focus returns)" "arrange-current $WA" cur_run
# Edit / create layouts
openwin; probe key 36 >/dev/null; sleep 0.3; probe key 126 >/dev/null; probe key 36 >/dev/null; sleep 1
eq "Edit / create layouts opens Settings → Windows" "$(ctl ui settings state | jq -r '"\(.visible) \(.tab)"')" "true Windows"
ctl ui settings close >/dev/null
# Esc on a page goes back, not closed
openwin; probe key 36 >/dev/null; sleep 0.2; probe key 53 >/dev/null; sleep 0.2
eq "Esc on the page → back to the list" "$(QS | jq -r '"\(.visible) \(.page)"')" "true "
probe key 53 >/dev/null; sleep 0.2

# ---------- per-Space layout (CLI side of the Space page picker)
I=$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).index')
ctl space set $I layout four-quarters >/dev/null
eq "Space page layout picker sets the Space's layout" "$(ctl grid open main | jq -r .layout.name)" "Four quarters"
ctl grid close >/dev/null

# ---------- cleanup
ctl swap hide >/dev/null; ctl windows test-only off >/dev/null
ctl layout delete $P7 >/dev/null
for l in $(ctl layout list | jq -r --argjson o "$LAYOUTS0" '.[]|select(.id as $i|$o|index($i)|not)|.id'); do ctl layout delete $l >/dev/null; done
ctl layout assign $ORIG_LAYOUT $MSPACE >/dev/null 2>&1 || ctl layout assign none $MSPACE >/dev/null
ctl arrange forget >/dev/null
jq -r 'to_entries[]|.key as $b|.value|to_entries[]|"\($b) \(.key) \(.value)"' $LEARNED_BAK | while read b k n; do
  ctl arrange learn $b ${k%%/*} ${k#*/} $n >/dev/null; done
eq "the user's learned placements restored" "$(ctl arrange learned | jq -S -c .)" "$(jq -S -c . $LEARNED_BAK)"
rm -f $FL $LEARNED_BAK; close_doc $FA; close_doc $FB
summary
