#!/bin/bash
# Checks which sensors the temperature guard reads, with made-up files.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
mkdir -p "$work"/{hv,state,hwmon/hwmon0,hwmon/hwmon1}
sed "s,^HV=/hypervenom,HV=$work/hv,; s/STEP=2/STEP=1/; s,/proc/sysrq-trigger,$work/sysrq,g" "$top/initramfs/lib/thermal" > "$work/hv/thermal"
for f in log light hvui; do printf '#!/bin/sh\necho "$0 $*" >> %s/calls\n' "$work" > "$work/hv/$f"; done; chmod +x "$work"/hv/*
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
guard() { HV_STATE=$work/state HV_HWMON=$work/hwmon sh "$work/hv/thermal" & pid=$!; }
temp() { echo "$2" > "$work/hwmon/$1/temp1_input"; }
echo ps5_fan > "$work/hwmon/hwmon0/name"; echo 2 > "$work/hwmon/hwmon0/pwm1_enable"; temp hwmon0 99000
echo k10temp > "$work/hwmon/hwmon1/name"; temp hwmon1 51000
guard; sleep 2.5
check "the temperature comes from the chip" '[ "$(cat "$work/state/temperature")" = 51 ] && [ -e "$work/state/thermal-ok" ]'
temp hwmon1 72000; echo 1 > "$work/hwmon/hwmon0/pwm1_enable"; sleep 2
check "a warm console gets its automatic fan back" '[ "$(cat "$work/hwmon/hwmon0/pwm1_enable")" = 2 ]'
temp hwmon1 95000; sleep 12; temp hwmon1 99000; sleep 8
check "a console that burns is turned off" '[ "$(cat "$work/state/would-power-off")" = off ] && [ "$(cat "$work/state/overheat")" = 95 ]'
kill $pid 2>/dev/null; wait $pid 2>/dev/null
rm -rf "$work/hwmon/hwmon1" "$work/state/"*; temp hwmon0 60000; guard; sleep 2
check "without another sensor, the one of the fan" '[ "$(cat "$work/state/temperature")" = 60 ]'
temp hwmon0 61000; sleep 3
check "but not all the time" '[ "$(cat "$work/state/temperature")" = 60 ]'
sleep 7
check "every 10 seconds" '[ "$(cat "$work/state/temperature")" = 61 ]'
exit $failed
