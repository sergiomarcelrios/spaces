#!/bin/zsh
# Phase 11 visual: onboarding pages, grid spotlight tour, grid appearance presets, Settings → Windows (grid section)
# and Settings → Advanced. Restores the user's settings.
source "${0:a:h}/../Integration/lib.sh"
SJ="$HOME/Library/Application Support/Spaces/settings.json"
SET0=$(jq -c '.data|{onboardingDone,gridTourDone,gridLineWidth,gridColorHex,gridShowNumbers,gridPadding,gridPreset}' "$SJ")
MSCR=$(ctl window screens | jq -c '.[]|select(.frame.x==0 and .frame.y==0).frame')
park() { probe move $(jq -r '.x + .w/2' <<<$MSCR) $(jq -r --argjson H $PRIMARY_H '$H - (.y + .h/2)' <<<$MSCR) >/dev/null; }
gcap() { capture $1 $(ctl grid state | jq -r '.frame|"\(.x|floor) \(.y|floor) \(.w|floor) \(.h|floor)"'); }

# onboarding pages (first show warms the window up)
ctl ui onboarding show welcome >/dev/null; sleep 1.2
for st in welcome accessibility mru jumpBack done; do
  F=$(ctl ui onboarding show $st | jq -c .frame); sleep 0.7
  capture onboarding-$st $(cocoa2cap <<<$F)
done
ctl ui onboarding close >/dev/null
[[ $(jq .data.onboardingDone "$SJ") == true ]] && ok "onboarding pages captured" || bad "onboarding state"

# grid tour: first step (cell spotlight) and toolbar step
park; ctl grid tour start >/dev/null; sleep 0.6; gcap grid-tour-cells
ctl grid tour next >/dev/null; ctl grid tour next >/dev/null; ctl grid tour next >/dev/null; sleep 0.5; gcap grid-tour-arrange
ctl grid tour skip >/dev/null; ctl grid close >/dev/null
ok "tour captured"

# appearance presets on the real grid
for p in bold minimal; do
  ctl grid appearance preset $p >/dev/null; ctl grid open main >/dev/null; sleep 0.6; gcap grid-$p; ctl grid close >/dev/null
done
ok "presets captured"

# Settings pages
ctl grid appearance preset contrast >/dev/null
ctl ui settings Windows >/dev/null; sleep 0.4; OW=$(ctl ui settings Windows | jq -r '"\(.frame.w|floor) \(.frame.h|floor)"')
ctl ui settings resize 860 900 >/dev/null; ctl ui settings scroll top >/dev/null; sleep 1
capture settings-windows-grid $(cocoa2cap <<<$(ctl ui settings Windows | jq -c .frame))
ctl ui settings Advanced >/dev/null; sleep 1
capture settings-advanced $(cocoa2cap <<<$(ctl ui settings Advanced | jq -c .frame))
ctl ui settings resize ${=OW} >/dev/null; ctl ui settings close >/dev/null
ok "settings pages captured"

for k in onboardingDone gridTourDone gridLineWidth gridColorHex gridShowNumbers gridPadding gridPreset; do
  ctl settings set $k "$(jq -c ".$k" <<<$SET0)" >/dev/null
done
summary
