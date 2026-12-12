#!/bin/zsh
# Phase 6 — Grid: overlay, Place/Edit modes, pick-window-by-name, layouts model + built-ins, layout editor, save-from-grid.
# Driven with real clicks/drags/keys. Only the test's own TextEdit documents (and the probe's step window) are ever
# moved: `windows test-only` restricts listing/arranging to them.
source "${0:a:h}/lib.sh"
no_tour
MAIN=$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0).uuid')
MSPACE=$(ctl spaces list | jq -r --arg d $MAIN '.[]|select(.display==$d and .current).uuid')
ORIG_LAYOUT=$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout // "none"')
ctl settings set pickWindows false >/dev/null; ctl settings set gridPadding 6 >/dev/null
LEARNED_BAK=${TMPDIR:-/tmp}/p6-learned.json; ctl arrange learned > $LEARNED_BAK 2>/dev/null || echo '{}' > $LEARNED_BAK
ctl arrange forget >/dev/null 2>&1
ctl layout reset-builtins >/dev/null
ctl layout assign none $MSPACE >/dev/null

# ---------- layouts model + built-ins
LL=$(ctl layout list)
eq "built-in layouts" "$(jq -c '[.[]|select(.builtIn)|.name]' <<<$LL)" '["Two columns","Two rows","Four quarters","Three columns","Six","Nine"]'
eq "built-in cell counts" "$(jq -c '[.[]|select(.builtIn)|.cells]' <<<$LL)" '[2,2,4,3,6,9]'
eq "layouts persisted to layouts.json" "$(jq '.data|length >= 4' "$HOME/Library/Application Support/Spaces/layouts.json")" "true"
NEW=$(ctl layout create "Phase6 Test" four-quarters | jq -r .id)
ctl layout set-app $NEW 2 com.apple.TextEdit >/dev/null
eq "app assigned to a cell" "$(ctl layout show $NEW main | jq -r '.cells[1].app')" "com.apple.TextEdit"
restart_app
eq "custom layout survives restart" "$(ctl layout show $NEW main | jq -r '"\(.name) \(.cells|length) \(.cells[1].app)"')" "Phase6 Test 4 com.apple.TextEdit"
ctl layout assign $NEW $MSPACE >/dev/null
eq "Space uses a layout" "$(ctl layout list | jq -r --arg i $NEW --arg u $MSPACE '.[]|select(.id==$i).spaces|index($u) != null')" "true"
eq "grid opens with the Space's layout" "$(ctl grid open main | jq -r .layout.name)" "Phase6 Test"
ctl grid close >/dev/null; ctl layout assign none $MSPACE >/dev/null

# ---------- test windows (TextEdit A, B)
FA=${TMPDIR:-/tmp}/grid6-a.txt; FB=${TMPDIR:-/tmp}/grid6-b.txt; echo A > $FA; echo B > $FB
open -F -a TextEdit $FA; sleep 1.5; open -F -a TextEdit $FB; sleep 1.5
wid_of() { probe cgwindows | jq "[.[]|select(.owner==\"TextEdit\" and .layer==0 and (.name|contains(\"$1\")))][0].id"; }
WA=$(wid_of grid6-a); WB=$(wid_of grid6-b)
# TextEdit opens on the active display; bring both onto the main display
ctl window set-frame $WA 300 300 600 400 >/dev/null; ctl window set-frame $WB 400 400 600 400 >/dev/null; sleep 0.3
[[ $WA != null && $WB != null ]] && ok "test windows $WA $WB" || bad "test windows missing"
ctl windows test-only $WA,$WB >/dev/null
eq "windows list sees only the test windows" "$(ctl windows list main | jq -c '[.[].wid]|sort')" "$(jq -nc --argjson a $WA --argjson b $WB '[$a,$b]|sort')"

# grid-only click: never click when the grid is closed (the click would land on the user's windows)
gclick() { [[ $(ctl grid state | jq .open) == true ]] || { print -- "    ! grid closed — click skipped"; return 1; }; click "$@"; }
click() { probe mdown $1 $2 ${3:+flags=$3} >/dev/null; probe mup $1 $2 ${3:+flags=$3} >/dev/null; sleep 0.25; }
G() { ctl grid state; }
btn() { G | jq -r ".buttons[\"$1\"]|\"\((.x+.w/2)|floor) \((.y+.h/2)|floor)\""; }
cellxy() { G | jq -r ".cells[$(($1-1))].rect|\"\((.x+.w/2)|floor) \((.y+.h/2+${2:-0})|floor)\""; }
inside() { # inside <wid> <cell#> → true if the window lies within the cell (±2)
  local f=$(ctl window frame $1) r=$(G | jq -c ".cells[$(($2-1))].rect")
  jq -n --argjson g "$f" --argjson r "$r" '$g.x>=$r.x-2 and $g.y>=$r.y-2 and $g.x+$g.w<=$r.x+$r.w+2 and $g.y+$g.h<=$r.y+$r.h+2 and $g.w>=$r.w*0.9'
}

# ---------- open / close / toolbar
ctl grid close >/dev/null
open_key() { quiet; probe key 5 ctrl+alt >/dev/null; sleep 0.5; G | jq .open; }
eqr "⌃⌥G opens the grid" "true" open_key
eq "grid opens on the display under the pointer" "$(G | jq -r .display)" "$(probe mouse >/dev/null; ctl window screens | jq -r --argjson p "$(probe mouse)" --argjson H $PRIMARY_H '.[]|select(.frame.x<=$p.x and $p.x<.frame.x+.frame.w and .frame.y<=($H-$p.y) and ($H-$p.y)<.frame.y+.frame.h).uuid')"
probe key 53 >/dev/null; sleep 0.3
eq "Esc closes the grid" "$(G | jq .open)" "false"
ctl grid open main >/dev/null; ctl grid select two-columns >/dev/null
eq "toolbar has all controls" "$(G | jq -c '.buttons|keys')" '["arrange","close","layouts","mode-edit","mode-place","pick","save"]'
eq "starts in Place mode" "$(G | jq -r .mode)" "place"

# layout picker menu
quiet; gclick ${=$(btn layouts)}
eq "layouts menu lists every layout" "$(G | jq '.menu|length')" "$(ctl layout list | jq length)"
XY=$(G | jq -r '.menu[]|select(.name=="Four quarters").rect|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"'); gclick ${=XY}
eq "picking a layout from the menu" "$(G | jq -r '"\(.layout.name) \(.cells|length) \(.menu|length)"')" "Four quarters 4 0"

# ---------- Edit mode (real clicks)
quiet; gclick ${=$(btn mode-edit)}
eq "Edit button → Edit mode" "$(G | jq -r .mode)" "edit"
ctl grid select two-columns >/dev/null; ctl grid mode edit >/dev/null
H2=$(G | jq '.cells[1].rect.h|floor')
quiet; gclick ${=$(cellxy 2 150)}
eq "click a tall cell → split into rows" "$(G | jq -r '"\(.cells|length) \(.last.axis)"')" "3 rows"
near "…new halves" "$(G | jq '.cells[1].rect.h|floor')" $(( (H2 - 6) / 2 )) 4
W1=$(G | jq '.cells[0].rect.w|floor')
quiet; gclick ${=$(cellxy 1 150)} shift
eq "⇧-click splits the other way" "$(G | jq -r '"\(.cells|length) \(.last.axis)"')" "4 columns"
near "…cell 1 is half as wide" "$(G | jq '.cells[0].rect.w|floor')" $(( W1 / 2 )) 6
# divider drag: the root divider between left and right halves
D=$(G | jq -c '[.dividers[]|select(.path==[] and .axis=="columns")]|max_by(.rect.x).rect'); DX=$(jq '(.x+.w/2)|floor' <<<$D); DY=$(jq '(.y+.h/2+300)|floor' <<<$D)
RX0=$(G | jq '.cells[2].rect.x|floor')
quiet; probe mdown $DX $DY >/dev/null; probe mdrag $((DX+300)) $DY 8 >/dev/null; probe mup $((DX+300)) $DY >/dev/null; sleep 0.25
near "dragging a divider resizes live" "$(G | jq '.cells[2].rect.x|floor')" $((RX0+300)) 8
eq "last action was a divider drag" "$(G | jq -r .last.action)" "divider"
XY=$(G | jq -r '.cells[3].close|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"')
quiet; gclick ${=XY}
eq "× removes a cell" "$(G | jq -r '"\(.cells|length) \(.last.action)"')" "3 remove"
eq "edited grid is marked modified" "$(G | jq .modified)" "true"
cmd_tap() { quiet; probe modifier cmd down >/dev/null; probe modifier cmd up >/dev/null; sleep 0.25; G | jq -r .mode; }
eqr "⌘ toggles Edit → Place" "place" cmd_tap
eqr "⌘ toggles Place → Edit" "edit" cmd_tap
ctl grid mode place >/dev/null

# ---------- save as layout (button) → new layout used by this Space
quiet; gclick ${=$(btn save)}
SAVED=$(G | jq -r .last.layout)
eq "Save as layout creates a layout" "$(ctl layout show $SAVED main | jq '.cells|length')" "3"
eq "…the Space now uses it" "$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout')" "$SAVED"
eq "…grid shows it, unmodified" "$(G | jq -r '"\(.source) \(.modified)"')" "$SAVED false"

# ---------- Place mode: drag a window onto a cell
ctl grid select two-columns >/dev/null
# park a window somewhere its title bar is reachable (other apps' floating windows may cover parts of the screen)
park() { # park <wid> → prints "gx gy" of a free title-bar grip
  local w=$1 x y
  for x y in 1700 760 300 760 1700 200 300 200 900 900; do
    ctl window set-frame $w $x $y 700 420 >/dev/null; sleep 0.15
    [[ $(ctl movebar hit $((x+350)) $((y+12)) | jq .wid) == $w ]] && { print -- "$((x+350)) $((y+12))"; return; }
  done
  print -- "0 0"
}
DCF=${TMPDIR:-/tmp}/grid6-dragcell
dragto() { # dragto <wid> <x> <y> [flags-on-drop] [key-during-drag]
  read GX GY <<<"$(park $1)"
  probe mdown $GX $GY >/dev/null; probe mdrag $((GX+30)) $((GY+30)) 5 >/dev/null
  [[ -n $5 ]] && { probe key $5 >/dev/null; sleep 0.2; }
  probe mdrag $2 $3 10 >/dev/null; sleep 0.15
  G | jq -r .dragCell > $DCF
  probe mup $2 $3 ${4:+flags=$4} >/dev/null; sleep 0.5
}
drop2() { quiet; dragto $WA ${=$(cellxy 2 120)}; inside $WA 2; }
eqr "drag a window onto cell 2 → it fills cell 2" "true" drop2
eq "cell was highlighted while dragging" "$(cat $DCF)" "$(G | jq -r '.cells[1].id')"
eq "drop reported" "$(G | jq -r '"\(.last.via) \(.last.cell)"')" "drag 2"
num1() { quiet; dragto $WA ${=$(cellxy 2 120)} "" 18; inside $WA 1; }
eqr "press 1 while dragging → cell 1 (even when dropped over 2)" "true" num1
eq "number key reported" "$(G | jq -r .last.via)" "drag"
plain() { quiet; read GX GY <<<"$(park $WA)"; probe mdown $GX $GY >/dev/null; probe mup $GX $GY >/dev/null; sleep 0.3; ctl window frame $WA | jq -r '.w|floor'; }
eqr "a click without a drag doesn't place" "700" plain

# ⇧ on drop onto an occupied cell = swap
swap() {
  quiet; ctl window place $WB 2 >/dev/null; sleep 0.2; ctl window place $WA 1 >/dev/null; sleep 0.2
  # drag A from cell 1 (grip inside the cell's title-bar area)
  local f=$(ctl window frame $WA); local GX=$(jq '(.x+.w/2)|floor' <<<$f) GY=$(jq '(.y+12)|floor' <<<$f)
  read TX TY <<<"$(cellxy 2 120)"
  probe mdown $GX $GY >/dev/null; probe mdrag $((GX+30)) $((GY+30)) 5 >/dev/null; probe mdrag $TX $TY 10 >/dev/null; sleep 0.15
  probe mup $TX $TY flags=shift >/dev/null; sleep 0.6
  print -- "$(inside $WA 2) $(inside $WB 1)"
}
eqr "⇧ on drop swaps with the cell's window" "true true" swap
eq "swap reported" "$(G | jq -r '.last.swapped')" "$WB"

# ---------- pick window by name (number circle)
quiet; gclick ${=$(btn pick)}
eq "Pick windows switch on" "$(G | jq .pickWindows)" "true"
ctl window place $WB 1 >/dev/null
XY=$(G | jq -r '.cells[1].circle|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"')
quiet; gclick ${=XY}
eq "number circle opens the window picker" "$(G | jq -r '.picker.cell')" "$(G | jq -r '.cells[1].id')"
eq "picker lists this Space's windows" "$(G | jq '.picker.items|length')" "2"
probe type grid6-b >/dev/null; sleep 0.3
eq "typing filters" "$(G | jq -r '"\(.picker.query) \(.picker.items|length) \(.picker.items[0].wid)"')" "grid6-b 1 $WB"
probe key 36 >/dev/null; sleep 0.5
eq "Return places it in that cell" "$(inside $WB 2) $(G | jq -r '"\(.last.via) \(.last.cell)"')" "true picker 2"
XY=$(G | jq -r '.cells[0].circle|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"'); quiet; gclick ${=XY}
probe key 53 >/dev/null; sleep 0.3
eq "Esc closes only the picker" "$(G | jq -r '"\(.open) \(.picker.cell // "none")"')" "true none"
quiet; gclick ${=$(btn pick)}
eq "Pick windows switch off" "$(G | jq .pickWindows)" "false"
XY=$(G | jq -r '.cells[0].circle|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"')
gclick ${=XY}
eq "with Pick off, circles don't open the picker" "$(G | jq -r '.picker.cell // "none"')" "none"

# ---------- Smart arrange button / ⌘↩ (placement engine; learning comes in phase 7)
ctl window set-frame $WA 300 300 600 400 >/dev/null; ctl window set-frame $WB 400 400 600 400 >/dev/null
quiet; gclick ${=$(btn arrange)}; sleep 0.6
cellno() { for n in 1 2; do [[ $(inside $1 $n) == true ]] && { print $n; return; }; done; print 0; }
eq "Smart arrange places every window into its own cell" "$(print -l $(cellno $WA) $(cellno $WB) | sort | tr -d '\n')" "12"
ctl window set-frame $WA 300 300 600 400 >/dev/null; ctl window set-frame $WB 400 400 600 400 >/dev/null
probe key 36 cmd >/dev/null; sleep 0.8
eq "⌘↩ = Smart arrange" "$(G | jq -r .last.action) $(print -l $(cellno $WA) $(cellno $WB) | sort | tr -d '\n')" "arrange 12"

# ---------- layout apply, assigned apps, "Use what's on screen"
ctl layout set-app $NEW 3 com.apple.TextEdit >/dev/null; ctl layout set-app $NEW 2 none >/dev/null
ctl layout apply $NEW main >/dev/null; sleep 0.4
ctl grid select $NEW >/dev/null
eq "assigned app takes its cell first" "$(inside $WA 3)" "true"
ctl layout set-app $NEW 3 none >/dev/null
eq "Use what's on screen fills cells from windows" "$(ctl layout fill-from-screen $NEW main | jq -c 'map(select(.=="com.apple.TextEdit"))|length')" "2"

# ---------- step-resizing app (like Terminal) fits inside its cell
FL=${TMPDIR:-/tmp}/grid6-step.flag; touch $FL; open -n -g -a "$HOME/Applications/SpacesProbe.app" --args stepwin $FL; sleep 2
WS=$(probe cgwindows | jq '[.[]|select(.name=="Probe Step Window")][0].id')
ctl windows test-only $WA,$WB,$WS >/dev/null
ctl grid select four-quarters >/dev/null
for n in 1 2 3 4; do ctl window place $WS $n >/dev/null; eq "step-resizing window fits inside cell $n" "$(inside $WS $n)" "true"; done
ctl grid select three-columns >/dev/null; ctl window place $WS 2 >/dev/null
eq "…and a narrow column" "$(inside $WS 2)" "true"
rm -f $FL

# ---------- close button; other features stand down while the grid is open
eq "move-to-Space bar disabled while the grid is open" "$(grep -c 'GridController.shared.isOpen' $ROOT/Sources/Spaces/Windows/MoveToSpaceBar.swift)" "1"
quiet; gclick ${=$(btn close)}
eq "close button closes the grid" "$(G | jq .open)" "false"

# ---------- cleanup
ctl windows test-only off >/dev/null
ctl layout delete $NEW >/dev/null; ctl layout delete $SAVED >/dev/null
ctl layout assign $ORIG_LAYOUT $MSPACE >/dev/null 2>&1 || ctl layout assign none $MSPACE >/dev/null
eq "test layouts removed" "$(ctl layout list | jq --arg a $NEW --arg b $SAVED '[.[]|select(.id==$a or .id==$b)]|length')" "0"
close_doc $FA; close_doc $FB; rm -f $DCF
ctl swap hide >/dev/null 2>&1; ctl arrange forget >/dev/null 2>&1
jq -r 'to_entries[]|.key as $b|.value|to_entries[]|"\($b) \(.key) \(.value)"' $LEARNED_BAK | while read b k n; do ctl arrange learn $b ${k%%/*} ${k#*/} $n >/dev/null; done
rm -f $LEARNED_BAK
summary
