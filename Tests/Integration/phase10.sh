#!/bin/zsh
# Phase 10 — Time tracking: follows Space + frontmost app, idle, pause/resume, sleep/lock, excluded Spaces,
# crash recovery, totals, CSV export, menu. Runs against a temporary database (the real history is untouched);
# ground truth for the log is read straight from the SQLite file.
source "${0:a:h}/lib.sh"
L=$(ctl spaces list)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
[[ -n $D && $D != null ]] || { bad "need a display with ≥2 Spaces"; summary; exit 1; }
AI=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L); BI=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].index' <<<$L)
AU=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].uuid' <<<$L); BU=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].uuid' <<<$L)
CUR=$(jq -r --arg d $D '.[]|select(.display==$d and .current).index' <<<$L)
ORIG=$(ctl spaces records); THR0=$(jq -r ".data.idleThresholdMinutes // 5" "$HOME/Library/Application Support/Spaces/settings.json")
T=${TMPDIR:-/tmp}; T=${T%/}; DB=$T/p10-time.sqlite; rm -f $DB $DB-wal $DB-shm
CSV=$T/p10-time.csv; rm -f $CSV
S() { ctl time state; }
kinds() { sqlite3 $DB "select kind from events order by ts, id" | tr '\n' ' ' | sed 's/ $//'; }
lastrow() { sqlite3 -separator ' ' $DB "select kind, space, bundle from events order by ts desc, id desc limit 1"; }
rep() { ctl time report all; }
secs() { rep | jq -r --arg u $1 '[.spaces[]|select(.space==$u).seconds][0] // 0|floor'; }

# a test window on display D, focused, so tracking follows D's Space
ctl space goto $AI >/dev/null; sleep 0.8
FA=${TMPDIR:-/tmp}/p10-doc.txt; echo "p10" > $FA; open -F -a TextEdit $FA; sleep 1.5
TW=$(probe cgwindows | jq -r '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("p10-doc")))][0].id')
SCR=$(ctl window screens | jq -c --arg d $D '.[]|select(.uuid==$d).frame')
ctl window set-frame $TW $(jq -r '"\((.x+80)|floor) \((.y+80)|floor) 500 360"' <<<$SCR) >/dev/null
osascript -e 'tell application "TextEdit" to activate' >/dev/null; sleep 0.6

# ---------- starts on a fresh database, tracking this Space + app
ctl time db $DB >/dev/null; sleep 0.3
eq "fresh database in use" "$(S | jq -r .db)" "$DB"
eq "tracking the focused window's Space + frontmost app" "$(S | jq -r '"\(.tracking) \(.current.space) \(.current.bundle)"')" "true $AU com.apple.TextEdit"
eq "…logged as enter in time.sqlite" "$(lastrow)" "enter $AU com.apple.TextEdit"

# ---------- follows Space switches
# A 3 s, B 2 s; the clock is checked as a delta so a retry (user interference) stays valid
spaces_run() {
  osascript -e 'tell application "TextEdit" to activate' >/dev/null; sleep 0.5
  local a0=$(secs $AU) b0=$(secs $BU)
  sleep 3; ctl space goto $BI >/dev/null; sleep 1
  local sw="$(S | jq -r .current.space) $(lastrow | cut -d' ' -f1-2)"
  sleep 1.2; ctl space goto $AI >/dev/null; sleep 0.8
  local da=$(( $(secs $AU) - a0 )) db=$(( $(secs $BU) - b0 ))
  print "$sw $(( da >= 3 && da <= 5 )) $(( db >= 2 && db <= 3 ))"
}
eqr "switching Space → enter on the new Space; time counted on A (≈4 s) and B (≈2 s)" "$BU enter $BU 1 1" spaces_run

# ---------- follows the frontmost app
act() { osascript -e "tell application \"$1\" to activate" >/dev/null; sleep 1; S | jq -r .current.bundle; }
eqr "app switch → enter with the new app" "com.apple.finder" act Finder
eqr "…and back" "com.apple.TextEdit" act TextEdit
eq "per-app totals include both apps" "$(rep | jq -c '[.apps[].bundle]|map(select(.=="com.apple.TextEdit" or .=="com.apple.finder"))|sort')" '["com.apple.TextEdit","com.apple.finder"]'

# ---------- idle (sampled every 10 s; threshold from settings) excludes the idle time
ctl settings set idleThresholdMinutes 1 >/dev/null
eq "idle threshold follows the setting" "$(S | jq .threshold)" "60"
T0=$(date +%s); ctl time idle-override 75 >/dev/null; ctl time sample >/dev/null
eq "75 s without input ≥ 60 s → idle, clock stopped" "$(S | jq -r '"\(.idle) \(.tracking) \(.current)"')" "true false null"
eq "…state says idle" "$(S | jq -r .status)" "Idle"
IDLE_TS=$(sqlite3 $DB "select cast(ts as int) from events where kind='idle' order by id desc limit 1")
LAST_ENTER=$(sqlite3 $DB "select cast(ts as int) from events where kind='enter' order by id desc limit 1")
eq "idle logged at when input stopped (never before the last event)" "$(( IDLE_TS >= LAST_ENTER && IDLE_TS <= T0 ))" "1"
TOT=$(rep | jq '.total|floor'); sleep 2
eq "nothing counted while idle" "$(rep | jq '.total|floor')" "$TOT"
ctl time idle-override 2 >/dev/null; ctl time sample >/dev/null
eq "input again → active + enter" "$(S | jq -r .tracking) $(kinds | awk '{print $(NF-1), $NF}')" "true active enter"
ctl time idle-override off >/dev/null
ctl settings set idleThresholdMinutes $THR0 >/dev/null

# ---------- pause / resume (menu + CLI), persisted
ctl menubar invoke time-tracking "Pause Tracking" >/dev/null; sleep 0.3
eq "menu Pause Tracking → paused, logged" "$(S | jq -r '"\(.paused) \(.tracking)"') $(lastrow | cut -d' ' -f1)" "true false pause"
sleep 1.2; eq "…saved in settings" "$(jq .data.timeTrackingPaused "$HOME/Library/Application Support/Spaces/settings.json")" "true"
eq "menu shows paused + Resume" "$(ctl menubar menu | jq -r '.[]|objects|keys[0]|select(startswith("Time"))|test("paused")') $(ctl menubar menu | jq -r '[..|strings|select(.=="Resume Tracking")]|length')" "true 1"
TOT=$(rep | jq '.total|floor'); sleep 2
eq "nothing counted while paused" "$(rep | jq '.total|floor')" "$TOT"
ctl time resume >/dev/null
eq "resume → tracking again" "$(S | jq -r .tracking) $(kinds | awk '{print $(NF-1), $NF}')" "true resume enter"

# ---------- sleep / lock
ctl time simulate sleep >/dev/null
eq "sleep stops the clock" "$(S | jq -r '"\(.tracking) \(.status)"') $(lastrow | cut -d' ' -f1)" "false Asleep sleep"
ctl time simulate wake >/dev/null
eq "wake resumes" "$(S | jq -r .tracking) $(kinds | awk '{print $(NF-1), $NF}')" "true wake enter"
ctl time simulate lock >/dev/null; eq "screen lock stops the clock" "$(S | jq -r .tracking)" "false"
ctl time simulate unlock >/dev/null; eq "unlock resumes" "$(S | jq -r .tracking)" "true"

# ---------- excluded Space
ctl space set $AI timeExcluded true >/dev/null; sleep 0.4
eq "excluded Space isn't tracked" "$(S | jq -r '"\(.current) \(.status)"') $(lastrow | cut -d' ' -f1)" "null Not tracking (excluded Space) exit"
ctl space goto $BI >/dev/null; sleep 1
eq "…other Spaces still are" "$(S | jq -r .current.space)" "$BU"
ctl space goto $AI >/dev/null; sleep 0.8
eq "…back on it: not tracked" "$(S | jq -r .current)" "null"
ctl space set $AI timeExcluded false >/dev/null; sleep 0.4
eq "un-excluded → tracked again" "$(S | jq -r .current.space)" "$AU"

# ---------- crash recovery: an open session is closed at the last heartbeat
LE=$(sqlite3 $DB "select ts from events order by ts desc, id desc limit 1")
HB=$(python3 -c "print($LE + 2)"); ctl time heartbeat $HB >/dev/null
eq "recovery closes the open session" "$(ctl time recover | jq -r 'join(" ")')" "enter exit"
near "…at the heartbeat" "$(sqlite3 $DB "select ts from events order by id desc limit 1")" "$HB" 0.001
ctl time sample >/dev/null   # tracking picks up again

# ---------- CSV export
sleep 1.2
R=$(ctl time export $CSV all)
eq "CSV header" "$(head -1 $CSV)" "date,start,end,duration,space,app"
eq "one row per session (≥1 s)" "$(jq .rows <<<$R)" "$(ctl time sessions all | jq '[.[]|select(.seconds>=1)]|length')"
ROW=$(grep ",TextEdit$" $CSV | head -1)
eq "row format: date,HH:MM:SS,HH:MM:SS,H:MM:SS,space,app" "$(print -r -- $ROW | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2},[0-9]{2}:[0-9]{2}:[0-9]{2},[0-9]{2}:[0-9]{2}:[0-9]{2},[0-9]+:[0-9]{2}:[0-9]{2},[^,]+,TextEdit$')" "1"
CSVSUM=$(awk -F, 'NR>1{split($4,t,":"); s+=t[1]*3600+t[2]*60+t[3]} END{print s}' $CSV)
near "CSV durations add up to the report total" "$CSVSUM" "$(rep | jq '[.spaces[].seconds]|add|floor')" 3
eq "today = all on a fresh db" "$(ctl time report today | jq '.total|floor')" "$(rep | jq '.total|floor')"
eq "menu: Time Today shows today's total" "$(ctl menubar menu | jq -r '.[]|objects|keys[0]|select(startswith("Time Today:"))|length > 0')" "true"
eq "menu lists Spaces with durations" "$(ctl menubar menu | jq -r '[.[]|objects|to_entries[]|select(.key|startswith("Time Today"))|.value[]|strings|select(contains("\t"))]|length > 0')" "true"

# ---------- cleanup: back to the real database
ctl time db default >/dev/null
eq "real database restored" "$(S | jq -r .db)" "$HOME/Library/Application Support/Spaces/time.sqlite"
for u in $AU $BU; do ctl space set $(jq -r --arg u $u '.[]|select(.uuid==$u).index' <<<$L) timeExcluded "$(jq -r --arg u $u '.[]|select(.uuid==$u).timeExcluded' <<<$ORIG)" >/dev/null; done
close_doc $FA; rm -f $DB $DB-wal $DB-shm $CSV
ctl space goto $CUR >/dev/null
summary
