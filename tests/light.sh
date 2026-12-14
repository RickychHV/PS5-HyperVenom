#!/bin/bash
# Checks the light codes with made-up files: the real light is not touched.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/hv" "$work/state" "$work/none"
sed "s,^HV=/hypervenom,HV=$work/hv," "$top/initramfs/lib/light" > "$work/hv/light"
printf '#!/bin/sh\n:\n' > "$work/hv/log"; chmod +x "$work/hv/log"
for e in off blue_breathe purple white_medium orange_dim orange_breathe pink_breathe_fast; do
    mkdir -p "$work/leds/ps5:$e:indicator"; : > "$work/leds/ps5:$e:indicator/brightness"
done
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 (shown: $(shown))"; failed=1; fi; }
light() { for f in "$work"/leds/*/brightness; do : > "$f"; done; HV_STATE=$work/state HV_LEDS=${LEDS:-$work/leds} sh "$work/hv/light" "$@"; }
shown() { for f in "$work"/leds/*/brightness; do [ ! -s "$f" ] || { f=${f%:indicator*}; echo "${f##*ps5:}"; }; done; }
for pair in busy:blue_breathe menu:purple running:white_medium unplug:orange_dim problem:pink_breathe_fast; do
    light "${pair%:*}"; check "${pair%:*} is ${pair#*:}" '[ "$(shown)" = "${pair#*:}" ]'
done
light idle;    check "a problem stays until the next choice"      '[ -z "$(shown)" ] && grep -qx problem "$work/state/light"'
light unplug; light idle; check "so does the all clear to unplug" '[ -z "$(shown)" ] && grep -qx unplug "$work/state/light"'
light busy; light idle;   check "anything else goes back to the menu" '[ "$(shown)" = purple ]'
light heat;    check "heat is shown over the rest"                '[ "$(shown)" = orange_breathe ]'
light heat;    check "and does not start again each time"         '[ -z "$(shown)" ]'
light running; check "and hides later changes"                    '[ "$(shown)" = orange_breathe ]'
light cool;    check "then the last state comes back"             '[ "$(shown)" = white_medium ]'
light cool;    check "being cool changes nothing"                 '[ -z "$(shown)" ]'
rm -f "$work"/state/*
LEDS=$work/none light menu; check "without the light nothing happens" '[ $? = 0 ] && [ ! -e "$work/state/light" ]'
exit $failed
