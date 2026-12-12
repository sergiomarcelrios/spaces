#!/bin/zsh
# Phase 10 visual: Settings → Time (totals, apps, history, excluded Spaces, export) and the menu bar Time submenu,
# from a temporary database with a few hours of sample history (real history untouched).
source "${0:a:h}/../Integration/lib.sh"
T=${TMPDIR:-/tmp}; T=${T%/}; DB=$T/p10v-time.sqlite; rm -f $DB $DB-wal $DB-shm
ORIG=$(ctl spaces records); L=$(ctl spaces list)
names=(Mail Research Code Personal)
i=1; for u in $(jq -r '.[]|select(.fullscreen|not)|.uuid' <<<$L | head -4); do ctl space rename $u ${names[$i]} >/dev/null; i=$((i+1)); done
ctl time db $DB >/dev/null
inj() { ctl time inject "$@" >/dev/null; }
inj -9000 enter 1 com.apple.Safari;   inj -7800 enter 1 com.apple.TextEdit
inj -6000 enter 3 com.apple.Terminal; inj -4800 idle
inj -4200 enter 3 com.apple.Terminal; inj -3000 enter 2 com.apple.Safari
inj -2400 enter 4 com.apple.finder;   inj -1500 enter 3 com.apple.TextEdit
inj -300 exit
ctl time sample >/dev/null
[[ $(ctl time report today | jq '.spaces|length') -ge 4 ]] && ok "sample history loaded" || bad "history not loaded"
ctl ui settings Time >/dev/null; sleep 0.5
OW=$(ctl ui settings Time | jq -r '"\(.frame.w|floor) \(.frame.h|floor)"')
ctl ui settings resize 820 1250 >/dev/null; sleep 1
F=$(ctl ui settings Time | jq -c .frame); sleep 0.8
capture settings-time $(cocoa2cap <<<$F)
ctl ui settings resize ${=OW} >/dev/null; ctl ui settings close >/dev/null; sleep 0.4
# menu bar: open the dropdown, type-select "Time", → opens the submenu
SI=$(probe extras Spaces | jq -c '.[0].frame')
quiet; ctl menubar open >/dev/null; sleep 0.8
probe type "Time" >/dev/null; sleep 0.3; probe key 124 >/dev/null; sleep 0.6
capture menu-time $(jq -r '"\((.x-20)|floor) 0 540 740"' <<<$SI)   # just the Spaces menu + submenu
probe key 53 >/dev/null; probe key 53 >/dev/null; sleep 0.3
ctl time db default >/dev/null; rm -f $DB $DB-wal $DB-shm
for u in $(jq -r '.[]|select(.fullscreen|not)|.uuid' <<<$L | head -4); do ctl space rename $u "$(jq -r --arg u $u '.[]|select(.uuid==$u).name' <<<$ORIG)" >/dev/null; done
summary
