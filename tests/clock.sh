#!/bin/bash
# Checks how the clock and the time zone are taken from the command line. The real
# clock is not touched: "date -s" is only written down.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
printf '#!/bin/sh\ncase $1 in -s) echo "$2" > "%s/set" ;; *) echo 100 ;; esac\n' "$work" > "$work/bin/date"; chmod +x "$work/bin/date"
# By its path: busybox prefers its own date.
sed "s,\bdate \([+-]\),$work/bin/date \1,g" "$top/initramfs/lib/clock" > "$work/clock"
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
run() { rm -f "$work/set" "$work/timezone"; echo "quiet $* rw" > "$work/cmdline"
    HV_STATE=$work HV_CMDLINE=$work/cmdline sh "$work/clock"; }
run hypervenom.time=1797149000 hypervenom.tz=America/Mexico_City
check "the clock is set, plus the time since the boot" '[ "$(tr -d @ < "$work/set")" -gt 1797149000 ]'
check "the time zone is kept for the menu"             'grep -qx America/Mexico_City "$work/timezone"'
run; check "without them nothing happens"              '[ ! -e "$work/set" ] && [ ! -e "$work/timezone" ]'
run hypervenom.time=12x hypervenom.tz=../../etc/passwd
check "nonsense is ignored"                            '[ ! -e "$work/set" ] && [ ! -e "$work/timezone" ]'
run hypervenom.time=0000000099; check "and so is a very old time" '[ ! -e "$work/set" ]'
exit $failed
