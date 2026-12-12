#!/bin/zsh
# Runs SpacesProbe.app (own TCC identity) and prints its stdout. Usage: Tests/probe.sh <command...>
APP="$HOME/Applications/SpacesProbe.app"
T=$(mktemp -d)
touch "$T/out" "$T/err"
open -n -g -a "$APP" --stdout "$T/out" --stderr "$T/err" --args "$@" 2>/dev/null
for i in {1..300}; do grep -q $'\x04' "$T/out" 2>/dev/null && break; sleep 0.03; done
sed $'/^\x04$/d' "$T/out"; rc=0
[[ -s "$T/err" ]] && { cat "$T/err" >&2; rc=1; }
rm -rf "$T"; exit $rc
