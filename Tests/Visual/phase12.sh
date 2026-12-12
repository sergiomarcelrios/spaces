#!/bin/zsh
# Phase 12 visual: after wake + display-change recovery the menu bar item and its dropdown still render correctly.
source "${0:a:h}/../Integration/lib.sh"
ctl health simulate wake >/dev/null; ctl health simulate displays >/dev/null; sleep 1.5
F=$(probe extras Spaces | jq -r '.[0].frame | "\(.x-60|floor) 0 \(.w+120|floor) 34"')
capture menubar-after-recovery ${=F}
SI=$(probe extras Spaces | jq -c '.[0].frame')
quiet; ctl menubar open >/dev/null; sleep 0.8
capture menu-after-recovery $(jq -r '"\((.x-20)|floor) 0 540 520"' <<<$SI)
probe key 53 >/dev/null; sleep 0.3
[[ $(ctl health | jq -r '.recoveries[-1].reason') == displays ]] && ok "recovery logged" || bad "recovery missing"
summary
