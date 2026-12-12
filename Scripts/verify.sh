#!/bin/zsh
# make verify PHASE=N → unit tests + integration + visual checks for phases 0..N.
# Requires the app installed at /Applications/Spaces.app and the probe built (Scripts/probe-build.sh).
set -u
cd "$(dirname "$0")/.."
export ROOT=$PWD
PHASE=${1:-${PHASE:-0}}
export RESULTS=$(mktemp)
LOG="$ROOT/Tests/Visual/out/verify-phase$PHASE.log"
mkdir -p "$ROOT/Tests/Visual/out"
{
print "== verify phase 0..$PHASE — $(date '+%Y-%m-%d %H:%M:%S')"
print "== probe"; Scripts/probe-build.sh >/dev/null || { print "probe build failed"; exit 1; }
/Applications/Spaces.app/Contents/MacOS/spacesctl ping >/dev/null || { print "app not running"; exit 1; }

print "== unit"
UNIT_OUT=$(swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing 2>&1)
UNIT_RC=$?
print -- "$UNIT_OUT" | grep -E "^(✘|✔ Test run|✘ Test run)|error:" | head -40
UNIT_TOTAL=$(print -- "$UNIT_OUT" | grep -Eo "Test run with [0-9]+ tests" | grep -Eo "[0-9]+" | head -1)
UNIT_FAILED=$(print -- "$UNIT_OUT" | grep -cE "^✘ Test [^r]")
(( UNIT_RC != 0 && UNIT_FAILED == 0 )) && UNIT_FAILED=1
print -- "RESULT unit $(( ${UNIT_TOTAL:-0} - UNIT_FAILED )) $UNIT_FAILED" >> $RESULTS

for (( p=0; p<=PHASE; p++ )); do
  for kind in Integration Visual; do
    f="Tests/$kind/phase$p.sh"
    [[ -f $f ]] || continue
    print "== $kind phase $p"
    SUITE="${kind:l}$p" VOUT="$ROOT/Tests/Visual/out/phase$p" zsh "$f"
  done
done

print "== summary"
TOTAL_FAIL=0
for kind in unit integration visual; do
  P=$(grep -E "^RESULT $kind" $RESULTS | awk '{s+=$3} END {print s+0}')
  F=$(grep -E "^RESULT $kind" $RESULTS | awk '{s+=$4} END {print s+0}')
  print "$kind: $P/$((P+F))"
  TOTAL_FAIL=$((TOTAL_FAIL+F))
done
rm -f $RESULTS
if (( TOTAL_FAIL == 0 )); then print "VERIFY PASS (phase $PHASE)"; else print "VERIFY FAIL (phase $PHASE): $TOTAL_FAIL failing"; fi
exit $(( TOTAL_FAIL > 0 ))
} 2>&1 | tee "$LOG"
exit ${pipestatus[1]}
