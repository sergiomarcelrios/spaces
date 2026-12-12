#!/bin/zsh
# Phase 0 — Bootstrap: app runs from /Applications, menu bar item exists, Accessibility granted and survives rebuild.
source "${0:a:h}/lib.sh"

check "app answers ping" ctl ping
INFO=$(ctl app info)
eq "runs from /Applications" "$(jq -r .bundlePath <<<$INFO)" "/Applications/Spaces.app"
eq "accessibility granted" "$(jq -r .accessibility <<<$INFO)" "true"
eq "login item enabled" "$(jq -r .loginItem <<<$INFO)" "enabled"
check "signature valid" codesign --verify --strict $APP
eq "designated requirement pinned to Spaces Dev leaf" \
  "$(codesign -dr - $APP 2>&1 | grep -c 'certificate leaf = H')" "1"
eq "LSUIElement (no Dock icon)" "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' $APP/Contents/Info.plist)" "true"

# Menu bar item: independent read via AX (macOS 27 hosts status items in MenuBarAgent, so CGWindowList can't see it)
EX=$(probe extras Spaces)
eq "status item present (AX)" "$(jq 'length' <<<$EX)" "1"
eq "status item title" "$(jq -r '.[0].title' <<<$EX | grep -c .)" "1"
MB=$(ctl menubar)
near "app frame ≈ AX frame (x)" "$(jq '.frame.x' <<<$MB)" "$(jq '.[0].frame.x' <<<$EX)" 3

# Grant survives rebuild: re-sign a fresh build, reinstall, check AX still trusted
if [[ "${SKIP_REBUILD:-0}" != 1 ]]; then
  "$ROOT/Scripts/build.sh" >/dev/null 2>&1 && "$ROOT/Scripts/install.sh" >/dev/null 2>&1
  waitfor 10 ctl ping
  NEWBUILD=$(ctl app info | jq -r .build)
  [[ "$NEWBUILD" != "$(jq -r .build <<<$INFO)" ]] && ok "rebuilt ($NEWBUILD)" || bad "rebuild did not produce a new build"
  eq "accessibility survives rebuild" "$(ctl app info | jq -r .accessibility)" "true"
fi
summary
