#!/bin/zsh
# Phase 12 — Hardening: wake / screen-wake / display-change recovery, event-tap watchdog, stress (memory flat),
# relaunch without errors, crash-free, short soak, final install (signature, login item, permissions).
# Real sleep and real display hot-plug can't be done unattended: the same system notifications are posted
# (`health simulate`), and the 48 h soak records the real ones as they happen.
source "${0:a:h}/lib.sh"
no_tour
H() { ctl health; }
T=${TMPDIR:-/tmp}; T=${T%/}; DB=$T/p12-time.sqlite; rm -f $DB $DB-wal $DB-shm
L0=$(ctl spaces list | jq -c '[.[]|{uuid,name,display,index}]')
cur_ok() {   # app's current Space per display == CGS ground truth
  local app=$(ctl spaces list | jq -c '[.[]|select(.current)|.id]|sort') cgs=$(probe current | jq -c '[.[].id]|sort')
  [[ $app == $cgs ]] && print true || print "app $app cgs $cgs"
}

# ---------- baseline
eq "memory (phys_footprint) under 150 MB" "$(H | jq '.memoryMB < 150')" "true"
eq "health reports footprint and rss" "$(H | jq '.memoryMetric == "phys_footprint" and .footprintMB > 0 and .rssMB > 0')" "true"
eq "event tap running" "$(H | jq -r .eventTap)" "true"
eq "no Spaces crash reports this week" "$(H | jq -c .crashReports)" "[]"
ctl time db $DB >/dev/null

# ---------- wake
N0=$(H | jq '.recoveries|length')
ctl health simulate wake >/dev/null; sleep 0.6
eq "wake → recovery ran" "$(H | jq -r '.recoveries[-1].reason') $(( $(H | jq '.recoveries|length') > N0 ))" "wake 1"
eq "…Spaces unchanged (ids, names, order)" "$(ctl spaces list | jq -c '[.[]|{uuid,name,display,index}]')" "$L0"
eq "…current Space matches CGS" "$(cur_ok)" "true"
eq "…time tracking going" "$(ctl time state | jq -r .tracking)" "true"
ctl grid open main >/dev/null; sleep 0.3; ctl health simulate wake >/dev/null; sleep 0.5
eq "an open grid is closed on wake" "$(ctl grid state | jq -r .open)" "false"
ctl health simulate screens-wake >/dev/null; sleep 0.5
eq "screens wake → recovery" "$(H | jq -r '.recoveries[-1].reason')" "screens-wake"

# ---------- display change (debounced)
for i in 1 2 3; do ctl health simulate displays >/dev/null; sleep 0.1; done; sleep 1.4
eq "3 display changes → one recovery" "$(H | jq -c '[.recoveries[-2:][]|.reason]')" '["screens-wake","displays"]'
eq "…displays and Spaces intact" "$(H | jq -r '"\(.displays) \(.spaces)"') $(ctl spaces list | jq -c '[.[]|{uuid,name,display,index}]')" "$(ctl window screens | jq length) $(jq length <<<$L0) $L0"
eq "…current Space matches CGS" "$(cur_ok)" "true"
eq "…menu bar item still shows the Space" "$(ctl menubar | jq -r '"\(.visible) \(.title != "")"')" "true true"

# ---------- event tap watchdog
ctl eventtap disable >/dev/null
waitfor 8 zsh -c "$CTL health | jq -e .eventTap >/dev/null"
eq "disabled event tap comes back by itself" "$(H | jq -r .eventTap)" "true"
ctl grid open main >/dev/null; sleep 0.4; quiet; probe key 53 >/dev/null; sleep 0.4
eq "…and handles keys again (Esc closes the grid)" "$(ctl grid state | jq -r .open)" "false"

# ---------- stress: memory stays flat, app stays responsive
# warm-up first (first use of each panel allocates once: ~+40 MB after a fresh launch), then measure growth
for i in {1..5}; do ctl switcher open >/dev/null; ctl switcher close >/dev/null; ctl grid open main >/dev/null; ctl grid close >/dev/null; done
ctl mc toggle >/dev/null; sleep 2; ctl mc toggle >/dev/null; sleep 1.5
R0=$(H | jq '.memoryMB|floor')
for i in {1..25}; do ctl switcher open >/dev/null; ctl switcher close >/dev/null; ctl grid open main >/dev/null; ctl grid close >/dev/null; done
for i in {1..10}; do n=$(ctl notes new text current "p12 $i" | tr -d '"[:space:]'); ctl notes delete $n >/dev/null; done
L=$(ctl spaces list); D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
AI=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L); BI=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].index' <<<$L)
CUR=$(jq -r --arg d $D '.[]|select(.display==$d and .current).index' <<<$L)
for i in {1..8}; do ctl space goto $BI >/dev/null; ctl space goto $AI >/dev/null; done
ctl space goto $CUR >/dev/null; sleep 1
R1=$(H | jq '.memoryMB|floor')
eq "100+ UI cycles: memory grows < 15 MB ($R0 → $R1 MB)" "$(( R1 - R0 < 15 ))" "1"
eq "…still responsive" "$(ctl ping)" "pong"
eq "…current Space matches CGS" "$(cur_ok)" "true"
# Settings: closing releases the window and its SwiftUI tree (it used to stay alive hidden). The freed memory stays in
# malloc (fragmentation), so the footprint plateaus rather than dropping: assert no growth across reopen cycles.
for t in general spaces windows shortcuts time workspaces advanced about; do ctl ui settings $t >/dev/null; sleep 0.6; done
ctl ui settings close >/dev/null; sleep 2; S1=$(H | jq '.memoryMB|floor')
for r in 1 2 3; do for t in general spaces windows time; do ctl ui settings $t >/dev/null; sleep 0.5; done; ctl ui settings close >/dev/null; sleep 1; done
sleep 1; S2=$(H | jq '.memoryMB|floor')
eq "Settings reopened 3×: footprint doesn't accumulate ($S1 → $S2 MB)" "$(( S2 - S1 < 8 ))" "1"
eq "…footprint well under the bar after all Settings tabs ($S2 MB < 120)" "$(( S2 < 120 ))" "1"
eq "…no hidden Settings window left" "$(ctl ui settings state | jq -r .visible)" "false"
eq "…no leftover notes" "$(ctl notes list | jq '[.[]|select(.text|startswith("p12 "))]|length')" "0"
ctl time db default >/dev/null; rm -f $DB $DB-wal $DB-shm

# ---------- relaunch: clean start, same state
MARK=$(wc -l < ~/Library/Logs/Spaces/spaces.log)
restart_app
eq "after relaunch: Spaces identical" "$(ctl spaces list | jq -c '[.[]|{uuid,name,display,index}]')" "$L0"
eq "…clean log (no ERROR lines)" "$(tail -n +$((MARK+1)) ~/Library/Logs/Spaces/spaces.log | grep -c '\[ERROR\]')" "0"
eq "…event tap, permissions" "$(H | jq -r '"\(.eventTap) \(.accessibility)"')" "true true"

# ---------- crash-free + probe hardening
PC0=$(ls ~/Library/Logs/DiagnosticReports | grep -c spacesprobe)
probe mdown null 5 >/dev/null 2>&1; probe modifier nope down >/dev/null 2>&1; sleep 1
eq "probe rejects bad arguments without crashing" "$(ls ~/Library/Logs/DiagnosticReports | grep -c spacesprobe)" "$PC0"
eq "zero Spaces crash reports" "$(H | jq '.crashReports|length')" "0"


# ---------- menu entries
eq "menu: Quick Switcher, Open Grid, Smart Arrange, Settings, Check for Updates, Quit" "$(ctl menubar menu | jq -c '[.[]|strings|select(. != "---")]|map(select(test("^(Quick Switcher|Open Grid|Smart Arrange|Settings…|Check for Updates…|Quit Spaces)$")))')" '["Quick Switcher","Open Grid","Smart Arrange","Settings…","Check for Updates…","Quit Spaces"]'
park_main() { local m=$(ctl window screens | jq -c '.[]|select(.frame.x==0 and .frame.y==0).frame'); probe move $(jq -r '.x + .w/2' <<<$m) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$m) >/dev/null; }
park_main; ctl menubar invoke "Open Grid" >/dev/null; sleep 0.5
eq "menu Open Grid opens the grid" "$(ctl grid state | jq -r .open)" "true"
ctl grid close >/dev/null

# ---------- final install
eq "installed app is signed by Spaces Dev" "$(codesign -dv --verbose=2 /Applications/Spaces.app 2>&1 | grep -c 'Authority=Spaces Dev')" "1"
eq "signature valid" "$(codesign --verify --deep /Applications/Spaces.app 2>&1 && echo ok)" "ok"
eq "launch at login enabled" "$(ctl login-item)" "enabled"
eq "Accessibility granted to /Applications/Spaces.app" "$(ctl app info | jq -r '"\(.accessibility) \(.bundlePath)"')" "true /Applications/Spaces.app"
summary
