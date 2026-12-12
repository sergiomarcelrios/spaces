#!/bin/zsh
# Phase 3 — Spikes: Mission Control labels on every thumbnail on all displays; cross-Space window move (or fallback).
source "${0:a:h}/lib.sh"
L=$(ctl spaces list); NSP=$(jq length <<<$L); ND=$(jq '[.[].display]|unique|length' <<<$L)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
DS=$(probe screens | jq -r --arg d $D '.[]|select(.uuid==$d).frame')
MX=$(jq -r '.x + .w/2' <<<$DS); MY=$(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$DS)
U=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].uuid' <<<$L); ORIG=$(ctl spaces records)
ctl space rename $U "MC Probe" >/dev/null
probe move $MX $MY >/dev/null

# --- labels (collapsed bar)
open -a "Mission Control"
waitfor 3 zsh -c "[[ \$($CTL mc state | jq .open) == true ]]" && ok "MC open detected" || bad "MC open not detected"
sleep 0.8; S=$(ctl mc state)
eq "one label per Space (all $ND displays)" "$(jq '[.labels[]|select(.visible)]|length' <<<$S)" "$NSP"
eq "labels on every display" "$(jq '[.labels[].display]|unique|length' <<<$S)" "$ND"
OFF=$(jq --argjson H $PRIMARY_H '[.labels[] | ((.frame.x + .frame.w/2) - .slot.x | fabs) + (($H - .frame.y - .frame.h/2) - (.slot.y + 53) | fabs)] | max' <<<$S)
python3 -c "import sys; sys.exit(0 if $OFF <= 4 else 1)" && ok "each label centered on its thumbnail title (max off ${OFF}px)" || bad "label offset" "$OFF"
eq "label shows Space name" "$(jq -r --arg d $D '[.labels[]|select(.display==$d)][1].name' <<<$S)" "MC Probe"
CUR=$(probe current | jq -c '[.[]|{display, index}]|sort_by(.display)')
LC=$(jq -c '[.labels[]|select(.current)|{display, index:(.index+1)}]|sort_by(.display)' <<<$S)
eq "current Space marked on each display" "$LC" "$CUR"
# --- hover-expanded bar: labels follow the thumbnails
probe move $MX 6 >/dev/null; sleep 1.2; S2=$(ctl mc state)
DY=$(jq --arg d $D '[.labels[]|select(.display==$d)][0].slot.y' <<<$S2)
python3 -c "import sys; sys.exit(0 if $DY > 50 else 1)" && ok "Spaces bar expanded on hover (slot y=$DY)" || bad "bar did not expand" "$DY"
OFF2=$(jq --argjson H $PRIMARY_H '[.labels[] | ((.frame.x + .frame.w/2) - .slot.x | fabs) + (($H - .frame.y - .frame.h/2) - (.slot.y + 53) | fabs)] | max' <<<$S2)
python3 -c "import sys; sys.exit(0 if $OFF2 <= 3 else 1)" && ok "labels track expanded thumbnails (max off ${OFF2}px)" || bad "expanded offset" "$OFF2"
probe key 53 >/dev/null; probe move $MX $MY >/dev/null
waitfor 1 zsh -c "[[ \$($CTL mc state | jq .open) == false ]]" && ok "labels hidden when MC closes" || bad "labels stuck"
waitfor 1 zsh -c "[[ \$($PROBE cgwindows | jq '[.[]|select(.owner==\"Spaces\" and .name==\"Spaces MC Label\" and .onscreen==true)]|length') == 0 ]]" \
  && ok "no label panels on screen after close" || bad "label panels still on screen"
ctl space rename $U "$(jq -r --arg u $U '.[]|select(.uuid==$u).name' <<<$ORIG)" >/dev/null

# --- disabled setting → no labels
ctl settings set missionControlLabels false >/dev/null; open -a "Mission Control"; sleep 1.2
eq "labels off when disabled" "$(ctl mc state | jq .open)" "false"
probe key 53 >/dev/null; ctl settings set missionControlLabels true >/dev/null; sleep 0.5

# --- move window to Space
A=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L); B=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].index' <<<$L)
AID=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].id' <<<$L); BID=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].id' <<<$L)
ctl space goto $A >/dev/null
ctl ui settings General >/dev/null; sleep 0.8
W=$(probe cgwindows | jq -r '[.[]|select(.owner=="Spaces" and .layer==0 and .onscreen==true)][0].id')
R=$(ctl window move-to-space $W $B sls); eq "own window: SLS move (CGS)" "$(jq -c .spaces <<<$R)" "[$BID]"
R=$(ctl window move-to-space $W $A); eq "own window: move back (CGS)" "$(jq -c .spaces <<<$R)" "[$AID]"
ctl ui settings close >/dev/null
F=${TMPDIR:-/tmp}/movetest-$$.txt; echo test > $F; open -F -a TextEdit $F; sleep 2
W=$(probe cgwindows | jq -r --arg n ${F:t} '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains($n)))][0].id')
[[ -n $W && $W != null ]] && ok "foreign test window $W" || bad "no TextEdit window"
R=$(ctl window move-to-space $W $B)
eq "foreign window moved to B (CGS)" "$(jq -c .spaces <<<$R)" "[$BID]"
ok "foreign move method: $(jq -r .method <<<$R) in $(jq .ms <<<$R) ms; tried $(jq -c .tried <<<$R)"
eq "user is on B with the window" "$(probe current | jq -r --arg d $D '.[]|select(.display==$d).id')" "$BID"
close_doc $F
ctl space goto $A >/dev/null
summary
