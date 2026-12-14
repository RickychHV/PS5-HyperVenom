#!/bin/bash
# Checks eject on a made-up /sys: no real drive is touched.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/hv" "$work/state"
cp "$top"/initramfs/lib/{eject,lang} "$work/hv/"
sed -i "s,^HV=/hypervenom,HV=$work/hv," "$work/hv/eject"
printf '#!/bin/sh\n:\n' > "$work/hv/log"
sed -i "s/^case .lang.*/lang=en/" "$work/hv/lang"
printf '#!/bin/sh\n[ "$1" != --drive-stop ] || { echo "$2" >> %s/stopped; exit 0; }\nexit ${FREE:-0}\n' "$work" > "$work/hv/hvui"
printf '#!/bin/sh\necho "$1" > %s/watching\n' "$work" > "$work/hv/usbwatch"; chmod +x "$work"/hv/*
make_sys() {
    rm -rf "$work/sys"; usb=$work/sys/devices/usb2/2-1
    for d in sdy sdz; do
        mkdir -p "$usb/host0/$d/block/$d"; ln -s .. "$usb/host0/$d/block/$d/device.tmp"; rm "$usb/host0/$d/block/$d/device.tmp"
        mkdir "$usb/host0/$d/block/$d/device"; echo "Test   Drive  " > "$usb/host0/$d/block/$d/device/model"
        : > "$usb/host0/$d/block/$d/device/delete"; ln -s "scsi_generic/sg_$d" "$usb/host0/$d/block/$d/device/generic"
        mkdir -p "$work/sys/block"; ln -s "$usb/host0/$d/block/$d" "$work/sys/block/$d"
    done
    echo 1234 > "$usb/idVendor"; echo 7 > "$usb/devnum"; : > "$usb/remove"
    mkdir -p "$work/sys/devices/pci/sdx/device"; ln -s "$work/sys/devices/pci/sdx" "$work/sys/block/sdx"
}
sd() { mkdir -p "$work/sys/bus/scsi/drivers/sd"; : > "$work/sys/bus/scsi/drivers/sd/unbind"; }
# The kernel removes a drive when "delete" is written, or when sd lets go of it.
kernel() { for _ in $(seq 40); do for d in sdy sdz; do
    [ ! -s "$work/sys/block/$d/device/delete" ] && [ ! -s "$work/sys/bus/scsi/drivers/sd/unbind" ] || { rm -rf "$(readlink -f "$work/sys/block/$d")" "$work/sys/block/$d"; }; done; sleep .1; done; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
run() { HV_SYS=$work/sys HV_STATE=$work/state sh "$work/hv/eject" "$1"; }

make_sys; sd; kernel & run sdz
check "every drive of the adapter is let go and stopped" '[ ! -e "$work/sys/block/sdy" ] && [ ! -e "$work/sys/block/sdz" ] && [ "$(tr "\n" " " < "$work/stopped")" = "/dev/sg_sdy /dev/sg_sdz " ]'
check "its port stays alive, for another drive" '[ ! -s "$usb/remove" ]'
check "and is watched" '[ "$(cat "$work/state/ejected/2-1")" = "$usb 7 sg_sdy sg_sdz" ] && [ "$(cat "$work/watching")" = --ensure ]'
check "the user is told it is safe" 'grep -q "can unplug Test Drive (sdz) now" "$work/state/message"'
wait; make_sys; sd; kernel & HV_SYS=$work/sys HV_STATE=$work/state sh "$work/hv/eject" sdz --own
check "the drive of HyperVenom has its own message" 'grep -q "already in RAM.*Test Drive (sdz)" "$work/state/message"'
wait; rm -r "$work/state/ejected"; make_sys; kernel & run sdz
check "without that way, the drive is deleted as before" '[ ! -e "$work/sys/block/sdz" ] && [ ! -e "$work/state/ejected" ] && grep -q "can unplug" "$work/state/message"'
wait; make_sys
run sdx; check "an internal drive is refused" 'grep -q "not a USB drive" "$work/state/message"'
run nothing; check "a missing drive is explained" 'grep -q "no longer connected" "$work/state/message"'
# /dev/sda1 stands for "a real partition", only looked at; hvui says it is busy.
sed -i 's,for dev in "/dev/$d" ,for dev in "$(ls /dev/sd?1 /dev/nvme?n?p1 2>/dev/null | sed 1q)" ,' "$work/hv/eject"
FREE=1 run sdz
check "a drive in use is not stopped" 'grep -q "still in use" "$work/state/message" && [ ! -s "$usb/host0/sdz/block/sdz/device/delete" ] && [ ! -s "$usb/remove" ]'
exit $failed
