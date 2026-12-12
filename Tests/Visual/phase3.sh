#!/bin/zsh
# Phase 3 visual: MC labels collapsed (each display's bar) and expanded.
source "${0:a:h}/../Integration/lib.sh"
open -a "Mission Control"; sleep 1.5
i=0; probe screens | jq -c '.[]' | while read -r s; do
  i=$((i+1)); x=$(jq -r .frame.x <<<$s); w=$(jq -r .frame.w <<<$s); y=$(jq -r --argjson H $PRIMARY_H '$H - .frame.y - .frame.h' <<<$s)
  capture mc-labels-display$i $x $y $w 80
done
D=$(ctl spaces list | jq -r 'group_by(.display)|map(select(length>1))|.[0][0].display')
x=$(probe screens | jq -r --arg d $D '.[]|select(.uuid==$d).frame.x'); w=$(probe screens | jq -r --arg d $D '.[]|select(.uuid==$d).frame.w')
probe move $((x + w/2)) 6 >/dev/null; sleep 1.2
capture mc-labels-expanded $x 0 $w 200
probe key 53 >/dev/null; probe move $((x + w/2)) 700 >/dev/null
summary
