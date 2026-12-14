#!/bin/bash
# Runs the bridge of a USB folder made by scripts/build-usb.py, against a FAT32
# image. The jump is only written down. Needs root: mounts in its own namespace.
#     sudo tests/bridge.sh USB_FOLDER
set -u
[ "$(id -u)" = 0 ] && [ -f "$1/hypervenom/CRC32" ] || { echo "usage: sudo tests/bridge.sh USB_FOLDER"; exit 2; }
[ -n "${INSIDE:-}" ] || INSIDE=1 exec unshare -m --propagation private bash "$0" "$@"
usb=$(realpath "$1") work=$(mktemp -d -p "${TMPDIR:-/var/tmp}") failed=0 loop=
trap 'umount "$work/card" "$work/root/usb" "$work/root/proc" 2>/dev/null; [ -z "$loop" ] || losetup -d "$loop"; rm -rf --one-file-system "$work"' EXIT
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
mkdir "$work/root" "$work/card"; (cd "$work/root" && cpio -idm --quiet < "$usb/initrd.img")
mount -t proc -o ro proc "$work/root/proc"
truncate -s 300M "$work/img"; mkfs.vfat -F 32 -n TEST "$work/img" >/dev/null
loop=$(losetup --show -f "$work/img")
mount "$loop" "$work/card"; cp -r "$usb/." "$work/card/"; echo song > "$work/card/song.mp3"; umount "$work/card"
mv "$work/root/bin/kexec" "$work/kexec"
printf '#!/bin/sh\nprintf "%%s " "$@" >> /jumps; echo >> /jumps\n[ "$1" != -l ] || cmp /ram/hypervenom.img /same\n[ "$1" != -e ] || { [ -z "$(ls /usb)" ] || echo mounted >> /jumps; kill $PPID; }\n' > "$work/root/bin/kexec"; chmod +x "$work/root/bin/kexec"
ln "$usb/hypervenom/hypervenom.img" "$work/root/same" 2>/dev/null || cp "$usb/hypervenom/hypervenom.img" "$work/root/same"
rm "$work/root/dev/console"; : > "$work/root/dev/console"
run() { rm -f "$work/root/jumps"; rm -f "$work"/root/ram/*; timeout 120 chroot "$work/root" /bin/busybox env HV_TEST="$1" /init; }
node() { rm -f "$work"/root/dev/sd*; mknod "$work/root/dev/sdx1" b $(stat -c '0x%t 0x%T' "$2"); mv "$work/root/dev/sdx1" "$work/root/dev/$1"; }

check "the initrd has the size that the loader wants" '[ "$(stat -c %s "$usb/initrd.img")" = 54376639 ] && [ "$(stat -c %s "$usb/bzImage")" = 12702720 ]'
node sdb1 "$loop"; run 3
check "the drive is found and the kernel loaded" 'grep -q "^-l /ram/vmlinuz --initrd=/ram/hypervenom.img --command-line=root=.*hypervenom.lang=es" "$work/root/jumps"'
check "the options are on one line" '[ "$(grep -c . "$work/root/jumps")" = 2 ]'
check "then it jumps, with the drive closed" 'grep -qx -- "-e " "$work/root/jumps" && ! grep -q mounted "$work/root/jumps"'
(sleep 2; node sdb1 "$loop") & rm -f "$work"/root/dev/sd*; run 8; wait
check "a slow card reader is waited for" 'grep -qx -- "-e " "$work/root/jumps"'
umount "$work/root/usb" 2>/dev/null
mount "$loop" "$work/card"; printf X | dd of="$work/card/hypervenom/hypervenom.img" bs=1 seek=5000000 conv=notrunc 2>/dev/null; umount "$work/card"
(cat /dev/null > "$work/root/dev/kmsg"); run 2
check "a damaged image is never started" '[ ! -e "$work/root/jumps" ]'
mount -o ro "$loop" "$work/card"
r=$work/card/hypervenom/registro
check "and the reason is left on the drive" 'grep -q "ERROR.*damaged" "$r/puente.txt"'
check "the start before it is kept" 'grep -q "saltando" "$r/puente-anterior.txt" && grep -q "la PS5 abrio" "$r/puente-anterior.txt"'
check "other files stay as they were" '[ "$(cat "$work/card/song.mp3")" = song ]'
umount "$work/card"
fsck.vfat -n "$loop" >/dev/null; rc=$?; check "the drive is left clean" '[ $rc = 0 ]'
mv "$work/kexec" "$work/root/bin/kexec"
check "the real kexec program runs in the bridge" 'chroot "$work/root" /bin/kexec --version | grep -q kexec'
exit $failed
