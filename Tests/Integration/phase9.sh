#!/bin/zsh
# Phase 9 — Automations (groups, On Enter / On Exit / On Click, 4 action types, order/enable, debounce, menu ▶,
# editor sheets) + Workspace (arrange-on-enter launches missing apps, waits, places; Workspaces table).
# Only groups/layouts/windows this test creates are touched; an app it launches is quit normally at the end.
source "${0:a:h}/lib.sh"
L=$(ctl spaces list)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
[[ -n $D && $D != null ]] || { bad "need a display with ≥2 Spaces"; summary; exit 1; }
AI=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L); BI=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].index' <<<$L)
AU=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].uuid' <<<$L); BU=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].uuid' <<<$L)
CUR=$(jq -r --arg d $D '.[]|select(.display==$d and .current).index' <<<$L)
ORIG=$(ctl spaces records); ORIG_G=$(ctl auto list | jq -c '[.[].id]')
LOG=${TMPDIR:-/tmp}/p9-log.txt; rm -f $LOG
mine() { ctl auto list | jq -c --argjson o "$ORIG_G" '[.[]|select(.id as $i|$o|index($i)|not)]'; }
G() { ctl auto list | jq -c --arg g $1 '.[]|select(.id==$g)'; }
logged() { [[ -f $LOG ]] && cat $LOG | tr '\n' '|' || print -n ""; }
ctl space goto $AI >/dev/null; sleep 0.8
ctl space rename $AU "Auto Alpha" >/dev/null; ctl space rename $BU "Auto Beta" >/dev/null

# ---------- model + CLI: groups, actions, order, enable, persistence
GC=$(ctl auto add-group $AU click "Morning setup" | tr -d '"')
ctl auto set-group $GC details "start the day" >/dev/null
A1=$(ctl auto add-action $GC runScript "echo one >> $LOG" | tr -d '"')
A2=$(ctl auto add-action $GC runScript "echo two >> $LOG" | tr -d '"')
A3=$(ctl auto add-action $GC runScript "echo three >> $LOG" | tr -d '"')
eq "group with 3 ordered actions" "$(G $GC | jq -c '[.name,.details,.trigger,(.actions|map(.id))]')" "[\"Morning setup\",\"start the day\",\"click\",[\"$A1\",\"$A2\",\"$A3\"]]"
eq "move action up" "$(ctl auto move-action $GC $A3 up | jq .moved) $(G $GC | jq -c '.actions|map(.id)')" "true [\"$A1\",\"$A3\",\"$A2\"]"
eq "can't move the first action up" "$(ctl auto move-action $GC $A1 up | jq .moved)" "false"
ctl auto set-action $GC $A2 enabled false >/dev/null
sleep 1.2
eq "automations.json holds the group" "$(jq -c --arg g $GC '[.data[]|select(.id==$g)|.actions|length]' "$HOME/Library/Application Support/Spaces/automations.json")" "[3]"

# ---------- On Click: menu bar ▶ next to the Space, runs in order, skips disabled
MENU=$(ctl menubar menu)
eq "menu bar: ▶ item in the Space's submenu" "$(jq -r '..|objects|to_entries[]|.value|arrays|.[]|strings|select(startswith("▶"))' <<<$MENU | sort -u | tr '\n' ',')" "▶ Morning setup,"
ctl menubar invoke space-$AU "▶ Morning setup" >/dev/null
waitfor 3 zsh -c "[[ -f $LOG && \$(wc -l < $LOG) -ge 2 ]]"; sleep 0.3
eq "▶ runs the enabled actions in order" "$(logged)" "one|three|"
eq "run is logged ok" "$(ctl auto runs 1 | jq -r '.[0]|"\(.trigger) \(.ok) \(.actions|length)"')" "click true 2"
rm -f $LOG
GC2=$(ctl auto add-group $AU click "Second" | tr -d '"'); ctl auto add-action $GC2 runScript "echo second >> $LOG" >/dev/null
eq "two click groups → ▶ Run All" "$(ctl menubar menu | jq -r '..|strings|select(startswith("▶"))' | sort -u | tr '\n' ',')" "▶ Morning setup,▶ Run All,▶ Second,"
ctl auto set-group $GC enabled false >/dev/null
eq "disabled group leaves the menu" "$(ctl menubar menu | jq -r '..|strings|select(startswith("▶"))' | sort -u | tr '\n' ',')" "▶ Second,"
ctl auto delete-group $GC2 >/dev/null; ctl auto set-group $GC enabled true >/dev/null

# ---------- On Enter / On Exit with Space env, debounce ignores swipe-through
GE=$(ctl auto add-group $AU enter "Enter A" | tr -d '"'); ctl auto add-action $GE runScript 'echo "$SPACES_TRIGGER:$SPACES_SPACE_NAME:$SPACES_GROUP" >> '$LOG >/dev/null
GX=$(ctl auto add-group $AU exit "Exit A" | tr -d '"');   ctl auto add-action $GX runScript 'echo "$SPACES_TRIGGER:$SPACES_SPACE_NAME" >> '$LOG >/dev/null
rm -f $LOG
ctl space goto $BI >/dev/null; waitfor 3 zsh -c "[[ -f $LOG ]]"; sleep 0.4
eq "leaving A runs On Exit (with Space name)" "$(logged)" "exit:Auto Alpha|"
rm -f $LOG
ctl space goto $AI >/dev/null; waitfor 3 zsh -c "[[ -f $LOG ]]"; sleep 0.4
eq "entering A runs On Enter" "$(logged)" "enter:Auto Alpha:Enter A|"
ctl auto debounce 1.5 >/dev/null; rm -f $LOG
ctl space goto $BI >/dev/null; sleep 0.5; ctl space goto $AI >/dev/null; sleep 2.2
eq "swiping through B and back within the debounce runs nothing" "$(logged)$(ctl auto state | jq -r --arg d $D '.settled[$d]')" "$AU"
ctl auto debounce default >/dev/null
ctl auto set-group $GE enabled false >/dev/null; rm -f $LOG
ctl space goto $BI >/dev/null; sleep 0.8; ctl space goto $AI >/dev/null; sleep 1.2
eq "disabled On Enter group doesn't run (On Exit still does)" "$(logged)" "exit:Auto Alpha|"
ctl auto delete-group $GX >/dev/null

# ---------- action types: Open Folder, Run Shortcut (missing → error, no crash), timeout, Launch App
FOLD=${TMPDIR:-/tmp}/p9folder; mkdir -p $FOLD
GT=$(ctl auto add-group $AU click "Types" | tr -d '"')
ctl auto add-action $GT openFolder $FOLD >/dev/null
ctl auto add-action $GT runShortcut "zz no such shortcut p9" >/dev/null
AS=$(ctl auto add-action $GT runScript "sleep 10" | tr -d '"'); ctl auto set-action $GT $AS timeout 1 >/dev/null
ctl auto add-action $GT openFolder "/no/such/folder/p9" >/dev/null
ctl auto run $GT >/dev/null
waitfor 15 zsh -c "[[ \$($CTL auto runs 1 | jq -r '.[0].group') == $GT ]]"
R=$(ctl auto runs 1 | jq -c '.[0].actions|map(.status)')
eq "statuses: folder ok, missing shortcut error, script timeout, missing folder error" "$R" '["ok","error","timeout","error"]'
waitfor 3 zsh -c "[[ \$(osascript -e 'tell application \"Finder\" to count (every Finder window whose name is \"p9folder\")') -ge 1 ]]" \
  && ok "Open Folder shows it in Finder" || bad "no Finder window for p9folder"
osascript -e 'tell application "Finder" to close (every Finder window whose name is "p9folder")' >/dev/null 2>&1
eq "shortcut list works (array)" "$(ctl auto shortcuts | jq -r type)" "array"
ctl auto delete-group $GT >/dev/null

# test app: one that isn't running now (quit normally at the end — only if this test launched it)
TAPP=""; for b in com.apple.calculator com.apple.Chess; do
  [[ -z $(osascript -e "tell application \"System Events\" to get bundle identifier of every process whose bundle identifier is \"$b\"" 2>/dev/null) ]] && { TAPP=$b; break; }
done
if [[ -n $TAPP ]]; then
  GL=$(ctl auto add-group $AU click "Launch" | tr -d '"'); ctl auto add-action $GL launchApp $TAPP >/dev/null
  ctl auto run $GL >/dev/null
  waitfor 10 zsh -c "[[ \$($CTL auto runs 1 | jq -r '.[0].group') == $GL ]]"
  eq "Launch App launches it" "$(ctl auto runs 1 | jq -r '.[0].actions[0].status') $(osascript -e "tell application \"System Events\" to count (every process whose bundle identifier is \"$TAPP\")")" "ok 1"
  ctl auto delete-group $GL >/dev/null
  osascript -e "quit app id \"$TAPP\"" >/dev/null 2>&1
  waitfor 5 zsh -c "[[ \$(osascript -e 'tell application \"System Events\" to count (every process whose bundle identifier is \"$TAPP\")') == 0 ]]"
else bad "no idle test app (Calculator/Chess both running)"; fi

# ---------- Workspace: arrange when I enter → launch missing app, wait for its window, place everything
SCR=$(ctl window screens | jq -c --arg d $D '.[]|select(.uuid==$d).frame')
FA=${TMPDIR:-/tmp}/p9-ws.txt; echo "p9 workspace" > $FA; open -F -a TextEdit $FA; sleep 1.5
TW=$(probe cgwindows | jq -r '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("p9-ws")))][0].id')
ctl window set-frame $TW $(jq -r '"\((.x+100)|floor) \((.y+100)|floor) 500 400"' <<<$SCR) >/dev/null; sleep 0.4
for l in $(ctl layout list | jq -r '.[]|select(.name|startswith("P9 Test"))|.id'); do ctl layout delete $l >/dev/null; done
P9=$(ctl layout create "P9 Test" two-columns | jq -r .id)
ctl layout set-app $P9 1 $TAPP >/dev/null; ctl layout assign $P9 $AU >/dev/null
ctl windows test-only $TW $TAPP >/dev/null
ctl space set $AI arrangeOnEnter true >/dev/null
CELLS=$(ctl layout show $P9 $D)
ctl space goto $BI >/dev/null; sleep 1; ctl space goto $AI >/dev/null
waitfor 9 zsh -c "[[ \$($CTL workspace last | jq -r .state) == arranged ]]"
WL=$(ctl workspace last)
eq "entering the Space launches the missing assigned app" "$(jq -c '[.launched,.layout,.state]' <<<$WL)" "[[\"$TAPP\"],\"$P9\",\"arranged\"]"
ok "…waited $(jq -r .waited <<<$WL) s for its window (≤5)"
TNAME=$(osascript -e "name of application id \"$TAPP\"")
waitfor 5 zsh -c "$PROBE cgwindows | jq -e --arg o '$TNAME' '[.[]|select(.owner==\$o and .layer==0 and .onscreen)]|length>0' >/dev/null"
AW=$(probe cgwindows | jq -r --arg o "$(osascript -e "name of application id \"$TAPP\"")" '[.[]|select(.owner==$o and .layer==0 and .onscreen)][0].id')
AF=$(ctl window frame $AW)
TF=$(ctl window frame $TW)
C1=$(jq -c '.cells[0].rect' <<<$CELLS); C2=$(jq -c '.cells[1].rect' <<<$CELLS)
# fixed-size apps (Calculator) get centered in their cell
eq "assigned app placed in its cell (inside cell 1)" "$(jq -n --argjson f "$AF" --argjson c "$C1" '$f.x>=$c.x-1 and $f.y>=$c.y-1 and $f.x+$f.w<=$c.x+$c.w+1 and $f.y+$f.h<=$c.y+$c.h+1')" "true"
eq "other window fills the other cell" "$(jq -c '[.x,.y,.w]|map(floor)' <<<$TF)" "$(jq -c '[.x,.y,.w]|map(floor)' <<<$C2)"
TBL=$(ctl workspace table | jq -c --arg u $AU '.[]|select(.space==$u)')
eq "Workspaces table row: layout, apps, automations, arrange" "$(jq -c '[.layout,(.apps|length),.automations,.arrangeOnEnter]' <<<$TBL)" '["P9 Test",1,"1 Enter, 1 Click",true]'
ctl space set $AI arrangeOnEnter false >/dev/null
ctl space goto $BI >/dev/null; sleep 1; ctl space goto $AI >/dev/null; sleep 1.2
eq "toggle off → no arrange on enter" "$(ctl workspace last | jq -r .started)" "$(jq -r .started <<<$WL)"
ctl windows test-only off >/dev/null
osascript -e "quit app id \"$TAPP\"" >/dev/null 2>&1; close_doc $FA

# ---------- editor sheets (Settings → Spaces → Auto Alpha): Add Group / Add Action save with Return
ctl ui settings Spaces $AU >/dev/null; sleep 0.8
N0=$(mine | jq length)
quiet; ctl ui automation new-group $AU >/dev/null; sleep 0.6
eq "Add Group sheet open" "$(ctl ui automation state | jq -r .group.new)" "true"
probe type "Focus block" >/dev/null; sleep 0.2; probe key 36 >/dev/null; sleep 0.5
GN=$(mine | jq -r --arg n "Focus block" '.[]|select(.name==$n).id')
eq "typing a name + Return adds the group (On Enter default)" "$(G $GN | jq -r '"\(.name) \(.trigger)"') $(ctl ui automation state | jq .group)" "Focus block enter null"
quiet; ctl ui automation new-action $GN >/dev/null; sleep 0.6
probe type "com.apple.TextEdit" >/dev/null; sleep 0.2; probe key 36 >/dev/null; sleep 0.5
eq "Add Action sheet: app + Return adds a Launch App action" "$(G $GN | jq -c '.actions|map([.kind,.value])')" '[["launchApp","com.apple.TextEdit"]]'
ctl ui automation close >/dev/null; ctl ui settings close >/dev/null

# ---------- restart: groups kept
restart_app; sleep 1
eq "after restart: groups kept" "$(mine | jq -c 'map(.name)|sort')" '["Enter A","Focus block","Morning setup"]'

# ---------- cleanup
for id in $(mine | jq -r '.[].id'); do ctl auto delete-group $id >/dev/null; done
ctl layout assign none $AU >/dev/null; ctl layout delete $P9 >/dev/null
for u in $AU $BU; do ctl space rename $u "$(jq -r --arg u $u '.[]|select(.uuid==$u).name' <<<$ORIG)" >/dev/null; done
L0=$(jq -r --arg u $AU '.[]|select(.uuid==$u).layoutID // empty' <<<$ORIG); [[ -n $L0 ]] && ctl layout assign $L0 $AU >/dev/null
rm -rf $FOLD $LOG
ctl space goto $CUR >/dev/null
eq "cleanup: no test groups left" "$(mine | jq length)" "0"
summary
