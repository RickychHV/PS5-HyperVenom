#!/bin/bash
# Adds HyperVenom to a drive whose boot partition the loader of the PS5 already starts.
# Nothing is erased: the old initrd.img is kept in hypervenom/original, and the system
# on the drive starts from the menu instead.
#     sudo scripts/add-to-drive.sh USB_FOLDER BOOT_PARTITION
#     sudo scripts/add-to-drive.sh --undo BOOT_PARTITION
# USB_FOLDER comes from build-usb.py. The partition must not be mounted.
set -eu
[ "$(id -u)" = 0 ] && [ $# = 2 ] && [ -b "$2" ] || { echo "usage: sudo $0 USB_FOLDER|--undo BOOT_PARTITION"; exit 2; }
! findmnt -n "$2" >/dev/null || { echo "$2 is mounted"; exit 1; }
[ -n "${INSIDE:-}" ] || INSIDE=1 exec unshare -m --propagation private bash "$0" "$@"
fsck.vfat -n "$2" >/dev/null || { echo "$2 has errors, nothing was changed"; exit 1; }
mnt=$(mktemp -d); trap 'umount "$mnt" 2>/dev/null || :; rmdir "$mnt"' EXIT
mount -t vfat "$2" "$mnt"
old=$mnt/hypervenom/original/initrd.img
if [ "$1" = --undo ]; then
    [ -f "$old" ] || { echo "there is no original to put back"; exit 1; }
    (cd "${old%/*}" && sha256sum --quiet -c SHA256SUMS)
    mv -f "$old" "$mnt/initrd.img"; rm -r "$mnt/hypervenom"
else
    [ ! -e "$mnt/hypervenom" ] || { echo "HyperVenom is already there"; exit 1; }
    for f in bzImage cmdline.txt vram.txt; do
        cmp "$1/$f" "$mnt/$f" || { echo "$f is not the expected one, nothing was changed"; exit 1; }
    done
    [ "$(stat -c %s "$1/initrd.img")" = "$(stat -c %s "$mnt/initrd.img")" ] || { echo "initrd.img has another size, nothing was changed"; exit 1; }
    [ "$(df --output=avail -k "$mnt" | tail -1)" -gt $((($(du -sk "$1" | cut -f1) + 20480))) ] || { echo "not enough space"; exit 1; }
    # All the new files go first. The change of initrd.img is the last step.
    mkdir -p "${old%/*}" "$mnt/hypervenom/registro"
    cp "$mnt/initrd.img" "$old"; cmp "$mnt/initrd.img" "$old"
    (cd "${old%/*}" && sha256sum initrd.img > SHA256SUMS)
    cp "$1"/hypervenom/{CRC32,hypervenom.img,options.txt,vmlinuz} "$mnt/hypervenom/"
    cp "$1/initrd.img" "$mnt/initrd.new"; sync
    diff -r -x registro -x original "$1/hypervenom" "$mnt/hypervenom"; cmp "$1/initrd.img" "$mnt/initrd.new"
    mv -f "$mnt/initrd.new" "$mnt/initrd.img"
fi
sync; umount "$mnt"; fsck.vfat -n "$2"
echo OK
