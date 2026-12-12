#!/bin/zsh
# Shared helpers for integration + visual tests. Source this file.
ROOT="${ROOT:-$(cd "$(dirname "${(%):-%x}")/../.." && pwd)}"
APP=/Applications/Spaces.app
CTL="$APP/Contents/MacOS/spacesctl"
PROBE="$ROOT/Tests/probe.sh"
PASS=0; FAIL=0; FAILED=()
SUITE="${SUITE:-test}"

ctl()   { "$CTL" "$@"; }
probe() { "$PROBE" "$@"; }
# jq on a ctl/probe output: q '<filter>' <cmd...>
q() { local f=$1; shift; "$@" | jq -r "$f"; }

ok()   { PASS=$((PASS+1)); print -- "  ✔ $1"; }
bad()  { FAIL=$((FAIL+1)); FAILED+=("$SUITE: $1"); print -- "  ✘ $1${2:+ — $2}"; }
check() { # check "<name>" <command...>  (pass if exit 0)
  local name=$1; shift
  local out; if out=$("$@" 2>&1); then ok "$name"; else bad "$name" "${out[1,300]}"; fi
}
eq() { # eq "<name>" <actual> <expected>
  [[ "$2" == "$3" ]] && ok "$1" || bad "$1" "got '$2', want '$3'"
}
near() { # near "<name>" <a> <b> <tol>
  python3 -c "import sys; sys.exit(0 if abs(float('$2')-float('$3'))<=float('$4') else 1)" && ok "$1" || bad "$1" "$2 vs $3 (±$4)"
}
waitfor() { # waitfor <timeout_s> <command...>  → 0 when command succeeds
  local t=$1; shift; local end=$(( $(date +%s) + t ))
  while (( $(date +%s) <= end )); do "$@" >/dev/null 2>&1 && return 0; sleep 0.1; done; return 1
}
ms() { python3 -c 'import time; print(int(time.time()*1000))'; }

# Visual: capture <name> [x y w h]  → $VOUT/<name>.png ; asserts non-trivial image
capture() {
  local name=$1; shift
  mkdir -p "$VOUT"; local f="$VOUT/$name.png"; rm -f "$f"
  if probe capture "$f" "$@" >/dev/null && [[ -s "$f" ]] && (( $(stat -f%z "$f") > 1000 )); then
    ok "capture $name"; print -- "    → $f"
  else bad "capture $name"; fi
}

# Grid tests: keep the first-run grid tour out of the way, restore the user's value on exit.
no_tour() {
  TOUR0=$(jq -r '.data.gridTourDone // false' "$HOME/Library/Application Support/Spaces/settings.json")
  ctl settings set gridTourDone true >/dev/null
  trap 'ctl settings set gridTourDone $TOUR0 >/dev/null' EXIT
}
summary() {
  print -- "$SUITE: $PASS passed, $FAIL failed"
  print -- "RESULT $SUITE $PASS $FAIL" >> "${RESULTS:-/dev/null}"
  (( FAIL == 0 ))
}

# Cocoa frame JSON {x,y,w,h} (bottom-left origin) → "x y w h" in top-left screen coords for capture.
PRIMARY_H=${PRIMARY_H:-$(probe screens | jq '[.[] | select(.frame.x==0 and .frame.y==0)][0].frame.h')}
cocoa2cap() { jq -r --argjson H "$PRIMARY_H" '"\(.x|floor) \(($H - .y - .h)|floor) \(.w|floor) \(.h|floor)"'; }

stop_app() { ctl app quit >/dev/null 2>&1; for i in {1..50}; do pgrep -x Spaces >/dev/null || break; sleep 0.1; done; }
start_app() {
  # LaunchServices can ignore an open that arrives right after a quit (it still sees the old instance): retry.
  local k; for k in 1 2 3 4; do open -g "$APP"; waitfor 6 ctl ping && return 0; done
  print -- "    ! app did not answer after restart"
}
restart_app() { stop_app; start_app
}

# Pointer/keyboard scenarios share the Mac with a real user. quiet: wait (≤30 s) until no input for ≥1 s.
quiet() { local i=0; while (( i < 150 )); do python3 -c "import sys; sys.exit(0 if float('$(probe idle)') >= 1.0 else 1)" && return 0; sleep 0.1; i=$((i+1)); done; return 0; }
# eqr "<name>" "<want>" <scenario fn...> — run after quiet; on mismatch retry once (real-user interference), then assert.
eqr() {
  local name=$1 want=$2; shift 2
  quiet; local got; got=$("$@" 2>/dev/null)
  if [[ "$got" != "$want" ]]; then print -- "    ↻ retry '$name' (got '$got')"; quiet; got=$("$@" 2>/dev/null); fi
  eq "$name" "$got" "$want"
}

# Close only the TextEdit document a test opened (never quit/kill the user's apps).
close_doc() { osascript -e "tell application \"TextEdit\" to close (every document whose name is \"${1:t}\") saving no" >/dev/null 2>&1; rm -f "$1"; }
