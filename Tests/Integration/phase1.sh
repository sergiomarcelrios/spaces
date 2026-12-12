#!/bin/zsh
# Phase 1 — Spaces core: CGS enumeration matches ground truth, names/colors/icons persist across restart,
# re-keying by (display, index) works, menu bar shows current Space, mru-spaces off.
source "${0:a:h}/lib.sh"
SUPPORT="$HOME/Library/Application Support/Spaces"

GT=$(probe spaces)
ST=$(ctl state dump)
eq "display count matches CGS" "$(jq '.spaces.displays|length' <<<$ST)" "$(jq 'length' <<<$GT)"
eq "space ids match CGS" "$(jq -c '[.spaces.displays[].spaces[].id]|sort' <<<$ST)" "$(jq -c '[.[].spaces[].id]|sort' <<<$GT)"
eq "current space per display matches CGS" "$(jq -c '[.spaces.displays[].currentID]|sort' <<<$ST)" "$(jq -c '[.[].currentID]|sort' <<<$GT)"
eq "real uuids carried through" "$(jq -c '[.spaces.displays[].spaces[].uuid|select(startswith("main-")|not)]|sort' <<<$ST)" \
   "$(jq -c '[.[].spaces[].uuid|select(.!="")]|sort' <<<$GT)"
NDISP=$(jq '.spaces.displays|length' <<<$ST)
(( NDISP >= 2 )) && ok "multi-display ($NDISP displays)" || bad "need ≥2 displays for acceptance"

# Pick one space on two different displays
S1=$(jq -r '.spaces.displays[0].spaces[0].index' <<<$ST)
S2=$(jq -r '.spaces.displays[1].spaces[0].index' <<<$ST)
ORIG=$(ctl spaces records)
ctl space rename $S1 "Test Mail" >/dev/null; ctl space color $S1 "#FF3B30" >/dev/null; ctl space icon $S1 "📧" >/dev/null
ctl space rename $S2 "Test Code" >/dev/null; ctl space color $S2 "#34C759" >/dev/null; ctl space icon $S2 "sf:terminal" >/dev/null
eq "rename display A" "$(ctl spaces list | jq -r ".[]|select(.index==$S1).name")" "Test Mail"
eq "rename display B" "$(ctl spaces list | jq -r ".[]|select(.index==$S2).name")" "Test Code"

# Menu bar shows the current space of the active display
CUR=$(ctl space current | jq -r .name)
check "menu bar title contains current space name" zsh -c "$CTL menubar | jq -e --arg n '$CUR' '.title|contains(\$n)'"
check "status item AX title updated" zsh -c "$PROBE extras Spaces | jq -e --arg n '$CUR' '.[0].title|contains(\$n)'"

# Persist across restart
ctl spaces flush >/dev/null
check "spaces.json written" grep -q "Test Mail" "$SUPPORT/spaces.json"
restart_app
L=$(ctl spaces list); [[ -n $DEBUG ]] && jq -c "[.[]|{index,name,uuid:.uuid[0:8]}]" <<<$L
eq "name A survives restart" "$(jq -r ".[]|select(.index==$S1).name" <<<$L)" "Test Mail"
eq "color A survives restart" "$(jq -r ".[]|select(.index==$S1).color" <<<$L)" "#FF3B30"
eq "icon A survives restart" "$(jq -r ".[]|select(.index==$S1).icon" <<<$L)" "📧"
eq "name B survives restart" "$(jq -r ".[]|select(.index==$S2).name" <<<$L)" "Test Code"
eq "icon B survives restart" "$(jq -r ".[]|select(.index==$S2).icon" <<<$L)" "sf:terminal"

# Re-key: simulate macOS reassigning uuids (restart) — corrupt stored uuid of S2, keep its (display,index)
U2=$(jq -r ".[]|select(.index==$S2).uuid" <<<$L)
stop_app
python3 - "$SUPPORT/spaces.json" "$U2" <<'PY'
import json,sys; p,u=sys.argv[1],sys.argv[2]; d=json.load(open(p))
for r in d["data"]:
    if r["uuid"]==u: r["uuid"]="STALE-"+u
json.dump(d,open(p,"w"))
PY
start_app
eq "re-keyed by display+index after uuid change" "$(ctl spaces list | jq -r ".[]|select(.index==$S2).name")" "Test Code"
check "log records re-key" grep -q "re-keyed.*STALE-" "$HOME/Library/Logs/Spaces/spaces.log"

eq "mru-spaces is off" "$(ctl system mru-spaces | jq -r .enabled)" "false"

# Restore user's original names/colors/icons
for u in $(jq -r '.[].uuid' <<<$ORIG); do
  n=$(jq -r --arg u $u '.[]|select(.uuid==$u).name' <<<$ORIG); c=$(jq -r --arg u $u '.[]|select(.uuid==$u).colorHex' <<<$ORIG)
  i=$(jq -r --arg u $u '.[]|select(.uuid==$u).icon' <<<$ORIG)
  ctl space rename $u "$n" >/dev/null 2>&1; [[ -n $c ]] && ctl space color $u "$c" >/dev/null 2>&1; ctl space icon $u "${i:-none}" >/dev/null 2>&1
done
ctl spaces flush >/dev/null
summary
