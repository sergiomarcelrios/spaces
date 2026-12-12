#!/bin/zsh
# Phase 5 visual: drag-tiling preview mid-drag, Settings → Windows (snap & drag tiling), Shortcuts → Snap (conflict banner).
source "${0:a:h}/../Integration/lib.sh"
ctl settings set dragTilingEnabled true >/dev/null; ctl settings set dragTilingModifier '"ctrl"' >/dev/null
read VX VY VW VH <<<"$(ctl window screens | jq -r '.[]|select(.frame.x==0 and .frame.y==0)|.visible|"\(.x|floor) \(.y|floor) \(.w|floor) \(.h|floor)"')"
F=${TMPDIR:-/tmp}/snap5-vis.txt; echo "drag tiling" > $F; open -F -a TextEdit $F; sleep 2
W=$(probe cgwindows | jq '[.[]|select(.owner=="TextEdit" and .layer==0 and (.name|contains("snap5-vis")))][0].id')
ctl window set-frame $W $((VX+700)) $((VY+300)) 900 600 >/dev/null; sleep 0.2
GX=$((VX+1150)); GY=$((VY+312))
quiet; probe mdown $GX $GY >/dev/null; probe mdrag $((GX+40)) $((GY+40)) 6 flags=ctrl >/dev/null
probe mdrag $((VX+VW*92/100)) $((VY+VH*8/100)) 10 flags=ctrl >/dev/null; sleep 0.3
[[ $(ctl tiling state | jq -r .zone) == topRight ]] && ok "preview showing the top-right zone" || bad "no tiling preview for capture"
capture tile-preview $((VX+VW/2)) $VY $((VW/2)) $((VH/2+40))
probe mup $((VX+VW*92/100)) $((VY+VH*8/100)) flags=ctrl >/dev/null; sleep 0.4
capture tiled-top-right $((VX+VW/2)) $VY $((VW/2)) $((VH/2+40))
close_doc $F
ctl ui settings Windows >/dev/null; sleep 1
capture settings-windows $(ctl ui settings Windows | jq -c .frame | cocoa2cap)
ctl ui settings Shortcuts >/dev/null; sleep 1
capture settings-shortcuts-snap $(ctl ui settings Shortcuts | jq -c .frame | cocoa2cap)
ctl ui settings close >/dev/null
summary
