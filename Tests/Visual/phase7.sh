#!/bin/zsh
# Phase 7 visual: swap buttons after Smart arrange, Quick Switcher Windows tab + Smart arrange page, Space page layout picker.
source "${0:a:h}/../Integration/lib.sh"
MAIN=$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0).uuid')
MSPACE=$(ctl spaces list | jq -r --arg d $MAIN '.[]|select(.display==$d and .current).uuid')
ORIG=$(ctl spaces list | jq -r --arg u $MSPACE '.[]|select(.uuid==$u).layout // "none"')
read X Y W H <<<"$(ctl window screens | jq -r --arg d $MAIN '.[]|select(.uuid==$d)|.frame|"\(.x|floor) \(.y|floor) \(.w|floor) \(.h|floor)"')"
FA=${TMPDIR:-/tmp}/p7v-a.txt; FB=${TMPDIR:-/tmp}/p7v-b.txt; FC=${TMPDIR:-/tmp}/p7v-c.txt
for f in $FA $FB $FC; do echo "${f:t}" > $f; open -F -a TextEdit $f; sleep 1.2; done
ids=$(probe cgwindows | jq -c '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("p7v-")))|.id]|join(",")' -r)
ctl windows test-only $ids >/dev/null
# TextEdit opens on the active display; bring the test windows onto the main display
i=0; for w in ${(s:,:)ids}; do ctl window set-frame $w $((300 + i*80)) $((300 + i*60)) 600 400 >/dev/null; i=$((i+1)); done; sleep 0.3
ctl layout assign four-quarters $MSPACE >/dev/null
ctl arrange now main four-quarters >/dev/null; sleep 0.6
[[ $(ctl swap state | jq '.buttons|length') -ge 2 ]] && ok "swap buttons on shared edges" || bad "no swap buttons"
capture swap-buttons $X $Y $W $H
ctl swap hide >/dev/null
# Quick Switcher Windows tab + page
MSCR=$(probe screens | jq -r --arg d $MAIN '.[]|select(.uuid==$d).frame')
probe move $(jq -r '.x + .w/2' <<<$MSCR) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$MSCR) >/dev/null
quiet; probe key 29 cmd >/dev/null; sleep 0.4; probe key 19 cmd >/dev/null; sleep 0.4
capture qs-windows-tab $(ctl switcher state | jq -c .frame | cocoa2cap)
probe key 36 >/dev/null; sleep 0.5
eq "Smart arrange page open" "$(ctl switcher state | jq -r .page)" "action:smart-arrange"
capture qs-smart-arrange-page $(ctl switcher state | jq -c .frame | cocoa2cap)
probe key 53 >/dev/null; probe key 53 >/dev/null; sleep 0.3
# Space page (Settings → Spaces) — layout picker + arrange-on-enter
ctl ui settings Spaces $MSPACE >/dev/null; sleep 1
capture settings-space-layout $(ctl ui settings Spaces $MSPACE | jq -c .frame | cocoa2cap)
ctl ui settings close >/dev/null
ctl windows test-only off >/dev/null
ctl layout assign $ORIG $MSPACE >/dev/null 2>&1 || ctl layout assign none $MSPACE >/dev/null
for f in $FA $FB $FC; do close_doc $f; done
summary
