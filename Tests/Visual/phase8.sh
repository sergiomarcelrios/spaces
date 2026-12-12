#!/bin/zsh
# Phase 8 visual: text note, checklist (progress + strikethrough), docked note, Space page Notes section.
source "${0:a:h}/../Integration/lib.sh"
no_tour
MAIN=$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0).uuid')
MS=$(ctl spaces list | jq -r --arg d $MAIN '.[]|select(.display==$d and .current).uuid')
ctl settings set notesHidden false >/dev/null
cap() { # cap <name> <note id> — the note's panel plus a margin
  local f=$(ctl notes show $2 | jq -r --argjson H $PRIMARY_H '.panel.frame|"\((.x-16)|floor) \(($H-.y-.h-16)|floor) \((.w+32)|floor) \((.h+32)|floor)"')
  capture $1 ${=f}
}
T=$(ctl notes new text $MS "Plan for Monday" | tr -d '"')
ctl notes set-text $T "Plan for Monday
- review grid PR
- call Ana re: layouts" >/dev/null
C=$(ctl notes new checklist $MS "Buy milk" | tr -d '"')
ctl notes add-item $C "Eggs" >/dev/null; ctl notes add-item $C "Coffee beans" >/dev/null; ctl notes check $C 1 true >/dev/null
DK=$(ctl notes new text $MS "Docked: standup at 10" | tr -d '"')
sleep 0.6
ctl notes frame $T 1500 900 300 220 >/dev/null; ctl notes frame $C 1850 900 280 220 >/dev/null; ctl notes frame $DK 1700 500 280 160 >/dev/null; sleep 0.3
ctl notes dock $DK >/dev/null; sleep 0.6
[[ $(ctl notes show $DK | jq .docked) == true ]] && ok "docked note" || bad "dock failed"
cap note-text $T
cap note-checklist $C
cap note-docked $DK
ctl ui settings Spaces $MS >/dev/null; sleep 0.5
OW=$(ctl ui settings Spaces $MS | jq -r '"\(.frame.w|floor) \(.frame.h|floor)"')
ctl ui settings resize 820 1120 >/dev/null; sleep 0.8
F=$(ctl ui settings Spaces $MS | jq -c .frame)
capture settings-space-notes $(jq -c '.y=.y|.' <<<$F | cocoa2cap)
ctl ui settings resize ${=OW} >/dev/null; ctl ui settings close >/dev/null
for id in $T $C $DK; do ctl notes delete $id >/dev/null; done
summary
