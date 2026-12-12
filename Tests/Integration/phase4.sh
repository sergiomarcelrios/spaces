#!/bin/zsh
# Phase 4 — MC labels integrated, hover strip, move-window-to-Space bar. Driven with real pointer/key events; each
# pointer scenario waits for the user to be idle and is retried once (eqr) if a real input interfered.
source "${0:a:h}/lib.sh"
L=$(ctl spaces list)
D=$(jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display' <<<$L)
AI=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].index' <<<$L)
AID=$(jq -r --arg d $D '[.[]|select(.display==$d)][0].id' <<<$L); BID=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].id' <<<$L)
BU=$(jq -r --arg d $D '[.[]|select(.display==$d)][1].uuid' <<<$L)
SCR=$(probe screens)
dfr() { jq -r --arg d $1 --argjson H $PRIMARY_H '.[]|select(.uuid==$d)|.frame|"\(.x|floor) \(($H-.y-.h)|floor) \(.w|floor) \(.h|floor)"' <<<$SCR; }
read DX DY DW DH <<<"$(dfr $D)"; MIDX=$((DX + DW/2)); MIDY=$((DY + DH/2))
curid() { probe current | jq -r --arg d $1 '.[]|select(.display==$d).id'; }
setv() { ctl settings set $1 "$2" >/dev/null; }
setv hoverStripEnabled true; setv moveToSpaceModifier '"shift"'; setv moveToSpaceClickToPin false
eq "event tap running" "$(ctl eventtap state | jq .running)" "true"

# ---------- MC labels follow live renames
ORIG=$(ctl spaces records)
mc_rename() {
  probe move $MIDX $MIDY >/dev/null; open -a "Mission Control"; sleep 1.2
  ctl space rename $BU "Live Rename" >/dev/null; sleep 0.4
  ctl mc state | jq -r --arg d $D '[.labels[]|select(.display==$d)][1].name'
  probe key 53 >/dev/null; sleep 0.6
}
eqr "MC label updates on rename while open" "Live Rename" mc_rename
ctl space rename $BU "$(jq -r --arg u $BU '.[]|select(.uuid==$u).name' <<<$ORIG)" >/dev/null

# ---------- hover strip
strip_below() { probe move $MIDX $MIDY >/dev/null; sleep 0.2; probe move $MIDX $((DY + 6)) >/dev/null; sleep 0.3; ctl strip state | jq .visible; }
eqr "no strip a few px below the edge" "false" strip_below
strip_dwell() { # → "<visible before dwell> <visible after> <screen> <chips>"
  local x y w h; read x y w h <<<"$(dfr $1)"
  probe move $((x + w/2)) $((y + h/2)) >/dev/null; sleep 0.15
  probe move $((x + w/2)) $y >/dev/null
  local v0=$(ctl strip state | jq .visible); sleep 0.35
  echo "$v0 $(ctl strip state | jq -r '"\(.visible) \(.screen) \(.chips|length)"')"
}
for d in $(jq -r '.[].uuid' <<<$SCR); do
  eqr "strip after 150 ms top-edge dwell, all Spaces (${d:0:8})" "false true $d $(jq length <<<$L)" strip_dwell $d
done
strip_leave() { strip_dwell $D >/dev/null; probe move $MIDX $MIDY >/dev/null; sleep 0.3; ctl strip state | jq .visible; }
eqr "strip hides when pointer leaves" "false" strip_leave
strip_click() {
  ctl space goto $AI >/dev/null; strip_dwell $D >/dev/null
  local xy=$(ctl strip state | jq -r --arg u $BU '.chips[]|select(.uuid==$u)|"\(.x) \(.y)"')
  probe move ${=xy} >/dev/null; probe mdown ${=xy} >/dev/null; probe mup ${=xy} >/dev/null; sleep 0.6
  echo "$(curid $D) $(ctl strip state | jq .visible) $(ctl switch info | jq -r '.last.method // .lastSwitch.method // ""')"
}
R=$(quiet; strip_click); [[ $R == "$BID false"* ]] || { quiet; R=$(strip_click); }
eq "strip chip click switches (CGS) and closes" "${R% *}" "$BID false"
setv hoverStripEnabled false
eqr "strip off when disabled" "false false $D 0" strip_dwell $D
setv hoverStripEnabled true
probe move $MIDX $MIDY >/dev/null

# ---------- move window to Space
ctl space goto $AI >/dev/null
F=${TMPDIR:-/tmp}/mvbar-$$.txt; echo phase4 > $F; open -F -a TextEdit $F; sleep 2
W=$(probe cgwindows | jq -r --arg n ${F:t} '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains($n)))][0].id')
[[ -n $W && $W != null ]] && ok "test window $W" || bad "no TextEdit window"
grip() { probe cgwindows | jq -r --argjson w $W '.[]|select(.id==$w)|.bounds|"\((.X + .Width/2)|floor) \((.Y + 12)|floor)"'; }
chip() { ctl movebar state | jq -r --arg u $1 '.chips[]|select(.uuid==$u)|"\(.x) \(.y)"'; }
start_drag() { local g=($(grip)); probe mdown $g[1] $g[2] >/dev/null; probe mdrag $((g[1]+30)) $((g[2]+30)) >/dev/null; }
end_drag() { local g=($(grip)); probe mup $g[1] $g[2] >/dev/null; sleep 0.2; }
tapmod() { probe modifier ${1:-shift} down >/dev/null; sleep 0.05; probe modifier ${1:-shift} up >/dev/null; sleep 0.2; }
reset_win() { # window + user back on A, no drag in progress
  probe mup $MIDX $MIDY >/dev/null 2>&1; for m in shift alt; do probe modifier $m up >/dev/null; done
  ctl space goto $AI >/dev/null
  [[ $(ctl window spaces $W | jq -c .spaces) == "[$AID]" ]] || ctl window move-to-space $W $AI >/dev/null
  sleep 0.3
}
winsp() { ctl window spaces $W | jq -c .spaces; }

mod_alone() { reset_win; probe modifier shift down >/dev/null; sleep 0.2; local a=$(ctl movebar state | jq .active); probe modifier shift up >/dev/null; echo $a; }
eqr "modifier without a drag does nothing" "false" mod_alone

hold_mode() { # drag, hold ⇧, hover B, release ⇧
  reset_win; start_drag; probe modifier shift down >/dev/null; sleep 0.3
  local S=$(ctl movebar state); local xy=$(chip $BU)
  probe mdrag ${=xy} 12 >/dev/null; sleep 0.15; local hov=$(ctl movebar state | jq -r .hovered)
  probe modifier shift up >/dev/null; sleep 1.2; probe mup ${=xy} >/dev/null; sleep 0.3
  echo "$(jq -r '"\(.active) \(.chips|length)"' <<<$S) $([[ $hov == $BU ]] && echo hover) $(curid $D) $(winsp) $(ctl movebar state | jq -r '"\(.last.via) \(.last.method) \(.last.result)"')"
}
eqr "hold ⇧ while dragging → bar (all Spaces), hover, release → on B with window (CGS)" \
    "true $(jq length <<<$L) hover $BID [$BID] release carry ok" hold_mode

esc_cancel() { reset_win; start_drag; probe modifier shift down >/dev/null; sleep 0.3; probe key 53 >/dev/null; sleep 0.2
  local r=$(ctl movebar state | jq -r '"\(.active) \(.last.reason)"'); probe modifier shift up >/dev/null; end_drag; echo "$r $(curid $D) $(winsp)"; }
eqr "Esc cancels (stays on A)" "false esc $AID [$AID]" esc_cancel

off_bar() { reset_win; start_drag; probe modifier shift down >/dev/null; sleep 0.2; probe modifier shift up >/dev/null; sleep 0.2
  local r=$(ctl movebar state | jq -r '"\(.active) \(.last.action) \(.last.reason)"'); end_drag; echo $r; }
eqr "release with no Space hovered cancels" "false cancel no-target" off_bar

setv moveToSpaceClickToPin true
pin_tap() { reset_win; start_drag; tapmod; local p=$(ctl movebar state | jq -r '"\(.active) \(.pinned)"'); local xy=$(chip $BU)
  probe mdrag ${=xy} 12 >/dev/null; sleep 0.15; tapmod; sleep 1; probe mup ${=xy} >/dev/null; sleep 0.3
  echo "$p $(curid $D) $(winsp) $(ctl movebar state | jq -r .last.via)"; }
eqr "pin: tap keeps bar, tap again → on B with window (CGS)" "true true $BID [$BID] tap" pin_tap
pin_drop() { reset_win; start_drag; tapmod; local xy=$(chip $BU); probe mdrag ${=xy} 12 >/dev/null; sleep 0.15; probe mup ${=xy} >/dev/null
  waitfor 6 zsh -c "[[ \$($CTL movebar state | jq -r .last.result) != pending ]]"; echo "$(winsp) $(ctl movebar state | jq -r '"\(.last.via) \(.last.result)"')"; }
eqr "pin: drop on a Space moves the window (CGS)" "[$BID] drop ok" pin_drop
setv moveToSpaceClickToPin false

setv moveToSpaceModifier '"alt"'
alt_mod() { reset_win; start_drag; probe modifier shift down >/dev/null; sleep 0.2; local s=$(ctl movebar state | jq .active)
  probe modifier shift up >/dev/null; probe modifier alt down >/dev/null; sleep 0.2; local a=$(ctl movebar state | jq .active)
  probe key 53 >/dev/null; probe modifier alt up >/dev/null; end_drag; echo "$s $a"; }
eqr "modifier is configurable (⇧ ignored, ⌥ opens)" "false true" alt_mod
setv moveToSpaceModifier '"shift"'

O=$(ctl spaces list | jq -r --arg d $D '[.[]|select(.display!=$d and .current)][0]'); OU=$(jq -r .uuid <<<$O); OID=$(jq -r .id <<<$O)
cross() { reset_win; start_drag; probe modifier shift down >/dev/null; sleep 0.3; local xy=$(chip $OU)
  probe mdrag ${=xy} 12 >/dev/null; sleep 0.15; probe modifier shift up >/dev/null; sleep 1.5; end_drag; sleep 0.3
  echo "$(winsp) $(ctl movebar state | jq -r .last.result)"; }
eqr "cross-display: window lands on the other display's Space (CGS)" "[$OID] ok" cross

close_doc $F
ctl space goto $AI >/dev/null; probe move $MIDX $MIDY >/dev/null
summary
