#!/bin/zsh
# Phase 6 visual: grid Place mode, Edit mode (split + dividers + ×), window picker, layouts menu, Settings layout editor.
source "${0:a:h}/../Integration/lib.sh"
no_tour
read X Y W H <<<"$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0)|.frame|"\(.x|floor) \(.y|floor) \(.w|floor) \(.h|floor)"')"
F=${TMPDIR:-/tmp}/grid6-vis.txt; echo "grid visual" > $F; open -F -a TextEdit $F; sleep 1.5
WV=$(probe cgwindows | jq '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("grid6-vis")))][0].id')
ctl windows test-only $WV >/dev/null
ctl settings set pickWindows true >/dev/null
ctl grid open main >/dev/null; ctl grid select four-quarters >/dev/null; ctl window place $WV 1 >/dev/null; sleep 0.4
capture grid-place $X $Y $W $H
ctl grid mode edit >/dev/null; ctl grid select two-columns >/dev/null; ctl grid split 2 >/dev/null; sleep 0.4
capture grid-edit $X $Y $W $H
ctl grid mode place >/dev/null; ctl grid select four-quarters >/dev/null
XY=$(ctl grid state | jq -r '.cells[1].circle|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"'); quiet; probe mdown ${=XY} >/dev/null; probe mup ${=XY} >/dev/null; sleep 0.3
probe type grid6 >/dev/null; sleep 0.3
P=$(ctl grid state | jq -c .picker.rect)
[[ $(ctl grid state | jq '.picker.items|length') -ge 1 ]] && ok "picker shows the matching window" || bad "picker empty"
capture grid-picker $(( $(jq '.x|floor' <<<$P) - 40 )) $(( $(jq '.y|floor' <<<$P) - 80 )) $(( $(jq '.w|floor' <<<$P) + 80 )) $(( $(jq '.h|floor' <<<$P) + 120 ))
probe key 53 >/dev/null; sleep 0.2
B=$(ctl grid state | jq -r '.buttons.layouts|"\((.x+.w/2)|floor) \((.y+.h/2)|floor)"'); quiet; probe mdown ${=B} >/dev/null; probe mup ${=B} >/dev/null; sleep 0.3
T=$(ctl grid state | jq -c .toolbar)
capture grid-toolbar-menu $(jq '.x|floor' <<<$T) $(jq '.y|floor' <<<$T) $(jq '.w|floor' <<<$T) 260
ctl grid close >/dev/null
ctl settings set pickWindows false >/dev/null; ctl windows test-only off >/dev/null
close_doc $F
ctl layout editor four-quarters >/dev/null
ctl ui settings Windows >/dev/null; sleep 1
capture settings-layouts $(ctl ui settings Windows | jq -c .frame | cocoa2cap)
ctl ui settings close >/dev/null
summary
