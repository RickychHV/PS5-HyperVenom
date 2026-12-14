#!/bin/bash
# Checks that a drive put in an adapter that stayed connected is noticed, on a
# made-up /sys: no real drive is touched.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/hv" "$work/state/ejected" "$work/sys/block"
cp "$top/initramfs/lib/usbwatch" "$work/hv/"; sed -i "s,^HV=/hypervenom,HV=$work/hv," "$work/hv/usbwatch"
printf '#!/bin/sh\n:\n' > "$work/hv/log"
printf '#!/bin/sh\necho "$2" >> %s/asked\ncat "%s/inside-${2##*/}"\n' "$work" "$work" > "$work/hv/hvui"; chmod +x "$work"/hv/*
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
usb=$work/sys/devices/usb2/2-1
adapter() { rm -rf "$work/state/ejected" "$work/sys/class"; mkdir -p "$usb" "$work/state/ejected" "$work/sys/class/scsi_generic/"{sg5,sg6}
    echo 1234 > "$usb/idVendor"; echo 7 > "$usb/devnum"; echo untouched > "$usb/authorized"; echo "$usb 7 $*" > "$work/state/ejected/2-1"; }
inside() { echo "$2" > "$work/inside-$1"; }
once() { HV_STATE=$work/state HV_SYS=$work/sys sh "$work/hv/usbwatch" --once; sleep 1.2; }
quiet() { [ "$(cat "$usb/authorized")" = untouched ]; }
restarted() { [ "$(cat "$usb/authorized")" = 1 ] && [ ! -e "$work/state/ejected/2-1" ]; }

adapter sg5; inside sg5 "serial A"; once; once; once
check "the ejected drive is left alone while it stays inside" quiet
inside sg5 "serial B"; once
check "another drive restarts the adapter" restarted
: > "$work/asked"; echo untouched > "$usb/authorized"; once
check "and it is not asked any more" 'quiet && [ ! -s "$work/asked" ]'
for empty in absent ready; do
    adapter sg5; inside sg5 "serial A"; once; inside sg5 $empty; once; once
    check "an adapter left empty waits ($empty)" quiet
    inside sg5 "serial A"; once
    check "and the same drive may come back ($empty)" restarted
done
adapter sg5 sg6; inside sg5 absent; inside sg6 ready; once; once
check "a card reader waits" quiet
inside sg5 ready; once
check "and notices a card in any of its slots" restarted
adapter sg5; inside sg5 "serial A"; once; echo 8 > "$usb/devnum"; inside sg5 "serial B"; once
check "an adapter that was plugged in again is not touched" 'quiet && [ ! -e "$work/state/ejected/2-1" ]'
adapter sg5; once; rm -r "$usb"; once
check "an adapter that is gone is forgotten" '[ -z "$(ls -A "$work/state/ejected")" ]'

# An adapter that never had a drive inside.
adapter; rm "$work/state/ejected/2-1"; d=$usb/host0/block/sdz; mkdir -p "$d/device"; ln -s x/sg5 "$d/device/generic"; ln -s "$d" "$work/sys/block/sdz"
echo 0 > "$d/size"; echo 0 > "$d/removable"; inside sg5 ready; once; once
check "a broken drive is not restarted for ever" quiet
inside sg5 absent; once; once
check "an empty adapter waits" quiet
inside sg5 "serial C"; once
check "until a drive arrives" restarted
echo untouched > "$usb/authorized"; echo 999 > "$d/size"; : > "$work/asked"; once
check "a drive in use is never asked" 'quiet && [ ! -s "$work/asked" ]'
exit $failed
