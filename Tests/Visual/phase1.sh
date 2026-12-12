#!/bin/zsh
# Phase 1 visual: menu bar with a named/colored/iconed Space; Settings → Spaces page.
source "${0:a:h}/../Integration/lib.sh"
CUR=$(ctl space current | jq -r .uuid)
ORIG=$(ctl spaces records | jq -c --arg u $CUR '.[]|select(.uuid==$u)')
ctl space rename $CUR "Visual Test" >/dev/null; ctl space color $CUR "#FF9500" >/dev/null; ctl space icon $CUR "🚀" >/dev/null
sleep 0.5
F=$(probe extras Spaces | jq -r '.[0].frame | "\(.x-40|floor) 0 \(.w+80|floor) 34"')
capture menubar-named ${=F}
ctl ui settings Spaces $CUR >/dev/null; sleep 1.2
FR=$(ctl ui settings Spaces $CUR | jq -c .frame)
capture settings-spaces $(cocoa2cap <<<$FR)
ctl ui settings close >/dev/null
ctl space rename $CUR "$(jq -r .name <<<$ORIG)" >/dev/null; ctl space color $CUR "$(jq -r .colorHex <<<$ORIG)" >/dev/null
ctl space icon $CUR "$(jq -r '.icon // "none"' <<<$ORIG | sed 's/^$/none/')" >/dev/null
summary
