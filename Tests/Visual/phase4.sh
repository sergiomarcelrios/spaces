#!/bin/zsh
# Phase 4 visual: hover strip, move-to-Space bar during a drag, Settings → Windows.
source "${0:a:h}/../Integration/lib.sh"
D=$(ctl spaces list | jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display')
read X Y W H <<<"$(probe screens | jq -r --arg d $D --argjson PH $PRIMARY_H '.[]|select(.uuid==$d)|.frame|"\(.x|floor) \(($PH-.y-.h)|floor) \(.w|floor) \(.h|floor)"')"
probe move $((X+W/2)) $((Y+H/2)) >/dev/null; probe move $((X+W/2)) $Y >/dev/null; sleep 0.5
capture hover-strip $(ctl strip state | jq -c .frame | cocoa2cap)
probe move $((X+W/2)) $((Y+H/2)) >/dev/null
F=${TMPDIR:-/tmp}/mvbar-vis.txt; echo visual > $F; open -F -a TextEdit $F; sleep 2
B=$(probe cgwindows | jq -c '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("mvbar-vis")))][0].bounds'); GX=$(jq '(.X+.Width/2)|floor' <<<$B); GY=$(jq '(.Y+12)|floor' <<<$B)
quiet; probe mdown $GX $GY >/dev/null; probe mdrag $((GX+30)) $((GY+60)) >/dev/null; probe modifier shift down >/dev/null; sleep 0.3
XY=$(ctl movebar state | jq -r '[.chips[]|select(.current|not)][0]|"\(.x) \(.y)"'); probe mdrag ${=XY} 10 >/dev/null; sleep 0.3
S=$(ctl movebar state)
[[ $(jq .active <<<$S) == true && -n $(jq -r .hovered <<<$S) ]] && ok "move bar active with a hovered Space" || bad "move bar not active for capture"
read BX BY BW BH <<<"$(jq -c .frame <<<$S | cocoa2cap)"
capture move-bar $((BX-20)) $BY $((BW+40)) $((BH+140))
probe key 53 >/dev/null; probe modifier shift up >/dev/null; probe mup ${=XY} >/dev/null
close_doc $F
ctl ui settings Windows >/dev/null; sleep 1
capture settings-windows $(ctl ui settings Windows | jq -c .frame | cocoa2cap)
ctl ui settings close >/dev/null
summary
