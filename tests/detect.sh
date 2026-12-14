#!/bin/bash
# Checks the "Detect USB" button on a made-up /sys: no real drive is touched.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/hv" "$work/state"
cp "$top"/initramfs/lib/{detect,lang,light,uas-off} "$work/hv/"
sed -i "s,^HV=/hypervenom,HV=$work/hv," "$work"/hv/{detect,light,uas-off}
sed -i "s/^case .lang.*/lang=en/" "$work/hv/lang"
printf '#!/bin/sh\n:\n' > "$work/hv/log"; printf '#!/bin/sh\necho diagnosis\n' > "$work/hv/diag"; printf '#!/bin/sh\ncat "%s/inside" 2>/dev/null\n' "$work" > "$work/hv/hvui"; chmod +x "$work"/hv/*
# A kernel log of our own, and a controller that can be started again.
mkdir -p "$work/bin"; : > "$work/dmesg"; printf '#!/bin/sh\ncat %s/dmesg\n' "$work" > "$work/bin/dmesg"; chmod +x "$work/bin/dmesg"
PATH=$work/bin:$PATH
pci=$work/sys/bus/pci; mkdir -p "$pci/drivers/xhci_hcd" "$work/sys/module/usb_storage/parameters"
quirks=$work/sys/module/usb_storage/parameters/quirks; echo > "$quirks"
for c in 0000:20:00.4 0000:20:00.5; do mkdir -p "$pci/devices/$c/power"; echo untouched > "$pci/devices/$c/power/control"; done
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
usb=$work/sys/bus/usb/devices
hub() { mkdir -p "$usb/usb$1"; echo untouched > "$usb/usb$1/authorized"; }
plug() { # NAME CLASS [DISK]
    mkdir -p "$usb/$1/$1:1.0" "$work/sys/block"; echo 1234 > "$usb/$1/idVendor"; echo abcd > "$usb/$1/idProduct"
    echo "$2" > "$usb/$1/$1:1.0/bInterfaceClass"; echo untouched > "$usb/$1/authorized"
    [ -z "${3:-}" ] || disk "$1" "$3"
}
disk() { mkdir -p "$usb/$1/$1:1.0/host0/target0/block/$2"; ln -s "$usb/$1/$1:1.0/host0/target0/block/$2" "$work/sys/block/$2"; }
run() { : > "$work/state/log"; HV_STATE=$work/state HV_SYS=$work/sys HV_TICK=.1 sh "$work/hv/detect"; }
is() { [ "$(cat "$usb/$1/authorized")" = "$2" ]; }
says() { grep -q "$1" "$work/state/message"; }

hub 1; hub 2; hub 3; plug 1-1 08 sda; plug 1-2 03
run
check "working drives, keyboards and their ports are left alone" 'is 1-1 untouched && is 1-2 untouched && is usb1 untouched'
check "empty ports are restarted" 'is usb2 1 && is usb3 1'
check "live controllers are left alone" '[ ! -e "$pci/drivers/xhci_hcd/unbind" ]'
check "nothing new is explained" 'says "No new USB drives"'
plug 2-1 08; (sleep .5; disk 2-1 sdb) & run; wait
check "a drive that gave no disk is restarted and found" 'is 2-1 1 && says "Found: sdb"'
check "and will use the simple way to talk" '[ "$(cat "$quirks")" = 1234:abcd:u ]'
# Adapters that stay connected while the drive inside changes.
: > "$quirks"; mkdir -p "$work/state/ejected"; plug 2-2 08; echo 5 > "$usb/2-2/devnum"; echo "$usb/2-2 5 sg9" > "$work/state/ejected/2-2"
(sleep .5; disk 2-2 sdc) & run; wait
check "an ejected adapter is looked at again" 'is 2-2 1 && says "Found: sdc" && [ ! -e "$work/state/ejected/2-2" ]'
check "without calling it a bad adapter" '[ ! -s "$quirks" ]'
plug 2-3 08; echo 6 > "$usb/2-3/devnum"; echo "$usb/2-3 5 sg9" > "$work/state/ejected/2-3"; disk 2-3 sde; echo 9 > "$work/sys/block/sde/size"; run
check "but not if it was plugged in again since" 'is 2-3 untouched'
rm "$work/state/ejected/2-3"
echo 0 > "$work/sys/block/sde/size"; echo 0 > "$work/sys/block/sde/removable"
(sleep .5; echo 9 > "$work/sys/block/sde/size") & run; wait
check "an empty adapter that gets a drive is found" 'is 2-3 1 && says "Found: sde"'
echo untouched > "$usb/2-3/authorized"; echo absent > "$work/inside"; mkdir "$work/sys/block/sde/device"; ln -s x/sg9 "$work/sys/block/sde/device/generic"; run
check "so is one whose drive was pulled out without ejecting" 'is 2-3 1'
rm "$work/inside"
echo '[ 9.1] xhci_hcd 0000:20:00.5: xHCI Host Controller
[ 9.1] xhci_hcd 0000:20:00.4: xHCI Host Controller
[ 354.1] xhci_hcd 0000:20:00.4: HC died; cleaning up' > "$work/dmesg"
(sleep .6; echo '[ 400.1] xhci_hcd 0000:20:00.4: xHCI Host Controller' >> "$work/dmesg") & run; wait
check "a dead controller is started again" '[ "$(cat "$pci/drivers/xhci_hcd/unbind" "$pci/drivers/xhci_hcd/bind" | sort -u)" = 0000:20:00.4 ] && grep -qx on "$pci/devices/0000:20:00.4/power/control"'
check "and not the other one" 'grep -qx untouched "$pci/devices/0000:20:00.5/power/control"'
check "the user is told to plug the drive again" 'says "were started again"'
rm "$pci"/drivers/xhci_hcd/*; run
check "a revived controller is not restarted twice" '[ ! -e "$pci/drivers/xhci_hcd/unbind" ]'
echo '[ 500.1] xhci_hcd 0000:20:00.4: HC died; cleaning up' >> "$work/dmesg"; run
check "one that stays dead is explained" 'says "stopped working"'
: > "$work/dmesg"
plug 3-1 08; run
check "a drive that never answers is explained" 'says "does not answer"'
check "and diagnosed in the log" 'grep -q diagnosis "$work/state/log"'
# A kernel that never finishes: opening a FIFO with no reader waits for ever.
rm "$usb/3-1/authorized"; mkfifo "$usb/3-1/authorized"; run
check "a stuck kernel does not hang the menu" 'says "stopped working"'
exec 9<>"$usb/3-1/authorized"; wait
exit $failed
