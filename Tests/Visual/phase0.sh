#!/bin/zsh
# Phase 0 visual: menu bar region around the status item (inspect: "Spaces" text visible).
source "${0:a:h}/../Integration/lib.sh"
F=$(probe extras Spaces | jq -r '.[0].frame | "\(.x-60|floor) 0 \(.w+120|floor) 34"')
capture menubar ${=F}
summary
