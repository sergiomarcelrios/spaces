#!/bin/zsh
# Phase 2 visual: Quick Switcher list, Space page, Windows tab.
source "${0:a:h}/../Integration/lib.sh"
ctl switcher open >/dev/null; sleep 0.5
capture switcher-spaces $(ctl switcher state | jq -c .frame | cocoa2cap)
ctl switcher type "desk" >/dev/null; sleep 0.3
capture switcher-search $(ctl switcher state | jq -c .frame | cocoa2cap)
probe key 36 cmd >/dev/null; sleep 0.5
capture switcher-page $(ctl switcher state | jq -c .frame | cocoa2cap)
ctl switcher close >/dev/null
ctl ui settings Shortcuts >/dev/null; sleep 1
capture settings-shortcuts $(ctl ui settings Shortcuts | jq -c .frame | cocoa2cap)
ctl ui settings close >/dev/null
summary
