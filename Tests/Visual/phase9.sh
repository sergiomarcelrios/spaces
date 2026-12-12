#!/bin/zsh
# Phase 9 visual: Space page Automations section, group + action editor sheets, Settings → Workspaces table.
source "${0:a:h}/../Integration/lib.sh"
MAIN=$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0).uuid')
MS=$(ctl spaces list | jq -r --arg d $MAIN '.[]|select(.display==$d and .current).uuid')
ORIG_G=$(ctl auto list | jq -c '[.[].id]')
G1=$(ctl auto add-group $MS enter "Deep work" | tr -d '"'); ctl auto set-group $G1 details "Editor + docs, Slack off" >/dev/null
ctl auto add-action $G1 launchApp com.apple.TextEdit >/dev/null
ctl auto add-action $G1 openFolder ~/Projects >/dev/null
A=$(ctl auto add-action $G1 runShortcut "Focus: Do Not Disturb" | tr -d '"'); ctl auto set-action $G1 $A enabled false >/dev/null
G2=$(ctl auto add-group $MS exit "Wrap up" | tr -d '"'); ctl auto add-action $G2 runScript 'echo "left $SPACES_SPACE_NAME" >> ~/spaces.log' >/dev/null
G3=$(ctl auto add-group $MS click "Morning setup" | tr -d '"'); ctl auto add-action $G3 runScript "true" >/dev/null
ctl auto run $G3 >/dev/null; sleep 0.5
LO=$(jq -r --arg u $MS '.[]|select(.uuid==$u).layoutID // "none"' <<<"$(ctl spaces records)")
for l in $(ctl layout list | jq -r '.[]|select(.name=="Code")|.id'); do ctl layout delete $l >/dev/null; done
PV=$(ctl layout create "Code" two-columns | jq -r .id); ctl layout set-app $PV 1 com.apple.TextEdit >/dev/null; ctl layout set-app $PV 2 com.apple.Terminal >/dev/null
ctl layout assign $PV $MS >/dev/null
ctl ui settings Spaces $MS >/dev/null; sleep 0.5
OW=$(ctl ui settings Spaces $MS | jq -r '"\(.frame.w|floor) \(.frame.h|floor)"')
ctl ui settings resize 820 1300 >/dev/null; sleep 0.8
ctl ui settings scroll bottom >/dev/null; sleep 0.5
F=$(ctl ui settings Spaces $MS | jq -c .frame)
capture settings-space-automations $(cocoa2cap <<<$F)
ctl ui settings resize 820 760 >/dev/null; sleep 0.5
F=$(ctl ui settings Spaces $MS | jq -c .frame)
ctl ui automation edit-group $G1 >/dev/null; sleep 0.8
eq "group editor open" "$(ctl ui automation state | jq -r .group.name)" "Deep work"
capture automation-group-editor $(cocoa2cap <<<$F)
ctl ui automation close >/dev/null; sleep 0.5
ctl ui automation edit-action $G2 $(ctl auto list | jq -r --arg g $G2 '.[]|select(.id==$g).actions[0].id') >/dev/null; sleep 0.8
eq "action editor open" "$(ctl ui automation state | jq -r .action.kind)" "runScript"
capture automation-action-editor $(cocoa2cap <<<$F)
ctl ui automation close >/dev/null; sleep 0.4
ctl ui settings Workspaces >/dev/null; sleep 0.8
F=$(ctl ui settings Workspaces | jq -c .frame)
sleep 0.8
eq "Workspaces page open" "$(ctl ui settings state | jq -r .tab)" "Workspaces"
capture settings-workspaces $(cocoa2cap <<<$F)
ctl ui settings resize ${=OW} >/dev/null; ctl ui settings close >/dev/null
for id in $(ctl auto list | jq -r --argjson o "$ORIG_G" '.[]|select(.id as $i|$o|index($i)|not)|.id'); do ctl auto delete-group $id >/dev/null; done
ctl layout assign $LO $MS >/dev/null; ctl layout delete $PV >/dev/null
summary
