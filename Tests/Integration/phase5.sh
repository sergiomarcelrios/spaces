#!/bin/zsh
# Phase 5 — windows engine: AX move/resize, Rectangle-parity snap shortcuts with cycling, repeat last, next/previous
# display, real hotkey press, drag tiling (modifier-drag → zone preview → snap on release), conflict detection.
source "${0:a:h}/lib.sh"
setv() { ctl settings set $1 "$2" >/dev/null; }
setv dragTilingEnabled true; setv dragTilingModifier '"ctrl"'; setv moveToSpaceModifier '"shift"'

# Main display visible frame (AX coords)
read VX VY VW VH <<<"$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0)|.visible|"\(.x|floor) \(.y|floor) \(.w|floor) \(.h|floor)"')"
F=${TMPDIR:-/tmp}/snap5-test.txt; echo "phase 5" > $F; open -F -a TextEdit $F; sleep 2
W=$(probe cgwindows | jq '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("snap5-test")))][0].id')
[[ -n $W && $W != null ]] && ok "test window $W" || bad "no TextEdit test window"
home() { ctl window set-frame $W $((VX+300)) $((VY+200)) 900 600 >/dev/null; sleep 0.15; }
fr() { ctl window frame $W | jq -r "$1|floor"; }
snap() { ctl window snap $1 $W >/dev/null; sleep 0.1; }

# ---------- AX move/resize
home
eq "set-frame position" "$(ctl window frame $W | jq -r '"\(.x|floor) \(.y|floor)"')" "$((VX+300)) $((VY+200))"
eq "set-frame size" "$(ctl window frame $W | jq -r '"\(.w|floor) \(.h|floor)"')" "900 600"

# ---------- halves cycle ½ → ⅔ → ⅓ → ½
home; snap leftHalf
near "left ½ width" "$(fr .w)" $((VW/2)) 2; eq "left ½ x" "$(fr .x)" "$VX"; near "left ½ height" "$(fr .h)" $VH 2
snap leftHalf; near "left again → ⅔" "$(fr .w)" $((VW*2/3)) 2
snap leftHalf; near "left again → ⅓" "$(fr .w)" $((VW/3)) 2
snap leftHalf; near "left again → back to ½" "$(fr .w)" $((VW/2)) 2
home; snap rightHalf; near "right ½ right edge" "$(( $(fr .x) + $(fr .w) ))" $((VX+VW)) 2
snap rightHalf; near "right → ⅔ keeps right edge" "$(( $(fr .x) + $(fr .w) ))" $((VX+VW)) 2; near "right ⅔ width" "$(fr .w)" $((VW*2/3)) 2
home; snap topHalf; eq "top ½ y" "$(fr .y)" "$VY"; near "top ½ height" "$(fr .h)" $((VH/2)) 2; near "top ½ width" "$(fr .w)" $VW 2
home; snap bottomHalf; near "bottom ½ bottom edge" "$(( $(fr .y) + $(fr .h) ))" $((VY+VH)) 3

# ---------- quarters
home; snap topLeft;     eq "top-left origin" "$(fr .x) $(fr .y)" "$VX $VY"; near "quarter width" "$(fr .w)" $((VW/2)) 2
home; snap topRight;    near "top-right x" "$(fr .x)" $((VX+VW/2)) 2
home; snap bottomLeft;  near "bottom-left y" "$(fr .y)" $((VY+VH/2)) 3
home; snap bottomRight; near "bottom-right x" "$(fr .x)" $((VX+VW/2)) 2; near "bottom-right bottom edge" "$(( $(fr .y) + $(fr .h) ))" $((VY+VH)) 3

# ---------- thirds walk, center cycles half → full, maximize
home; snap firstThird; eq "first third x" "$(fr .x)" "$VX"; near "third width" "$(fr .w)" $((VW/3)) 2
snap firstThird; near "first third again → center column" "$(fr .x)" $((VX+VW/3)) 2
snap firstThird; near "again → last column" "$(fr .x)" $((VX+VW*2/3)) 2
home; snap centerThird; near "center third x" "$(fr .x)" $((VX+VW/3)) 2
home; snap lastThird; near "last third x" "$(fr .x)" $((VX+VW*2/3)) 2
home; snap center; near "center → half width" "$(fr .w)" $((VW/2)) 2; near "center → centered" "$(fr .x)" $((VX+VW/4)) 2
snap center; near "center again → full width" "$(fr .w)" $VW 2
home; snap maximize; eq "maximize fills visible frame" "$(ctl window frame $W | jq -r '"\(.x|floor) \(.y|floor)"')" "$VX $VY"
near "maximize width" "$(fr .w)" $VW 2; near "maximize height" "$(fr .h)" $VH 2

# ---------- repeat last + cycle resets after a manual move
home; snap leftHalf; ctl window snap repeatLast $W >/dev/null; sleep 0.1
near "repeat last → next step of left (⅔)" "$(fr .w)" $((VW*2/3)) 2
ctl window set-frame $W $((VX+400)) $((VY+300)) 700 500 >/dev/null; sleep 0.1; snap leftHalf
near "cycle restarts after the window was moved" "$(fr .w)" $((VW/2)) 2

# ---------- next / previous display (keeps relative placement; snapped windows re-snap)
NS=$(ctl window screens | jq length)
if (( NS > 1 )); then
  home; snap leftHalf
  R=$(ctl window display next $W); sleep 0.2
  [[ $(jq -r .from <<<$R) != $(jq -r .to <<<$R) ]] && ok "next display changes display" || bad "next display" "$R"
  TO=$(jq -r .to <<<$R)
  INSIDE=$(ctl window screens | jq --arg u $TO --argjson f "$(ctl window frame $W)" '.[]|select(.uuid==$u).visible as $v|($f.x>=$v.x-2 and $f.y>=$v.y-2 and $f.x+$f.w<=$v.x+$v.w+2 and $f.y+$f.h<=$v.y+$v.h+2)')
  eq "window inside the next display's visible frame" "$INSIDE" "true"
  VWT=$(ctl window screens | jq --arg u $TO '.[]|select(.uuid==$u).visible.w|floor')
  near "snapped half re-snapped on the new display" "$(fr .w)" $((VWT/2)) 2
  ctl window display prev $W >/dev/null; sleep 0.2
  eq "previous display returns to main" "$(fr .x)" "$VX"
  near "…still a left half there" "$(fr .w)" $((VW/2)) 2
else ok "single display — display moves skipped"; fi

# ---------- shortcuts registered + real key press
REG=$(ctl hotkey list | jq '.registered|keys|map(select(test("Half|top|bottom|Third|center|maximize|repeatLast|Display")))|length')
eq "16 snap shortcuts registered" "$REG" "16"
# A combo no other window manager uses, so the press is unambiguous; real arrow keys carry the fn flag.
ctl hotkey set leftHalf ctrl+alt+shift+left >/dev/null
key_snap() { open -F -a TextEdit $F; sleep 0.6; home; probe key 123 ctrl+alt+shift+fn >/dev/null; sleep 0.5; ctl window last | jq -r '"\(.action) \(.wid)"'; }
eqr "real key press snaps the focused window" "leftHalf $W" key_snap
ctl hotkey set leftHalf ctrl+alt+left >/dev/null
eq "default snap shortcut restored" "$(ctl hotkey list | jq -r '.named.leftHalf')" "⌃⌥←"
home; ctl hotkey trigger app.maximize >/dev/null; sleep 0.3
near "maximize via hotkey handler" "$(fr .w)" $VW 2

# ---------- drag tiling: ⌃ held while dragging the title bar → preview of the zone → release snaps
PREVF=${TMPDIR:-/tmp}/snap5-preview.json
grip() { ctl window frame $W | jq -r '"\((.x+.w/2)|floor) \((.y+12)|floor)"'; }
# drag <fx> <fy> <flags|none> — drag the window's title bar to a fraction of the main display, report zone, release
drag() {
  home; read GX GY <<<"$(grip)"
  local tx=$(( VX + VW * $1 / 100 )) ty=$(( VY + VH * $2 / 100 )) fl=${3:+flags=$3}
  [[ $3 == none ]] && fl=""
  probe mdown $GX $GY >/dev/null; probe mdrag $((GX+40)) $((GY+40)) 6 $fl >/dev/null; probe mdrag $tx $ty 10 $fl >/dev/null; sleep 0.2
  ZONE=$(ctl tiling state | jq -r .zone); ctl tiling state | jq -c .preview > $PREVF
  probe mup $tx $ty $fl >/dev/null; sleep 0.35
  print -- "$ZONE"
}
z_left()   { drag 8 50 ctrl; }
eqr "⌃-drag to the left band → left-half zone" "leftHalf" z_left
near "preview shows the left half" "$(jq '.w|floor' $PREVF)" $((VW/2)) 2
near "release → window is the left half" "$(fr .w)" $((VW/2)) 2; eq "…at the left edge" "$(fr .x)" "$VX"
eq "result reported as drag" "$(ctl tiling state | jq -r .last.via)" "drag"
z_tr()     { drag 92 8 ctrl; }
eqr "⌃-drag to the top-right corner → quarter" "topRight" z_tr
near "release → top-right quarter" "$(fr .x)" $((VX+VW/2)) 2
z_top()    { drag 50 6 ctrl; }
eqr "⌃-drag to the top band → maximize" "maximize" z_top
near "release → maximized" "$(fr .w)" $VW 2
z_bot()    { drag 50 93 ctrl; }
eqr "⌃-drag to the bottom middle → center third" "centerThird" z_bot
near "release → center third" "$(fr .x)" $((VX+VW/3)) 2
z_mid()    { drag 50 50 ctrl; }
eqr "⌃-drag in the middle → center" "center" z_mid
z_plain()  { drag 8 50 none; print -- "$(fr .w)"; }
R=$(quiet; z_plain); eq "plain drag shows no zone" "${R%%$'\n'*}" ""
[[ $(fr .w) == 900 ]] && ok "plain drag keeps the window size" || bad "plain drag resized the window" "$(fr .w)"
setv dragTilingModifier '"alt"'
z_alt()    { drag 92 50 alt; }
eqr "modifier is configurable (⌥) → right half" "rightHalf" z_alt
z_ctl_off() { drag 92 50 ctrl; }
eqr "old modifier no longer tiles" "" z_ctl_off
setv dragTilingModifier '"ctrl"'; setv dragTilingEnabled false
z_off()    { drag 8 50 ctrl; }
eqr "drag tiling off → no zone" "" z_off
setv dragTilingEnabled true

# ---------- other window managers
if pgrep -x Magnet >/dev/null; then
  eq "Magnet detected as a shortcut conflict" "$(ctl window conflicts | jq -r 'index("Magnet") != null')" "true"
else eq "no conflicting window manager" "$(ctl window conflicts | jq length)" "0"; fi

close_doc $F; rm -f $PREVF
summary
