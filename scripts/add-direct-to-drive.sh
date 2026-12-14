#!/bin/bash
# Puts HyperVenom on the boot partition of a drive that already has systems, so that the
# loader of the PS5 starts it directly. Only adds files: what is there is not touched, and
# a PC still starts the drive as before.
#     sudo scripts/add-direct-to-drive.sh USB_FOLDER BOOT_PARTITION
#     sudo scripts/add-direct-to-drive.sh --undo BOOT_PARTITION
# USB_FOLDER comes from build-usb-direct.py. The partition must not be mounted.
set -eu
[ "$(id -u)" = 0 ] && [ $# = 2 ] && [ -b "$2" ] || { echo "usage: sudo $0 USB_FOLDER|--undo BOOT_PARTITION"; exit 2; }
! findmnt -n "$2" >/dev/null || { echo "$2 is mounted"; exit 1; }
[ -n "${INSIDE:-}" ] || INSIDE=1 exec unshare -m --propagation private bash "$0" "$@"
fsck.vfat -n "$2" >/dev/null || {
    # GameOS updates only one of the two FATs when it writes: harmless, and fsck fixes it.
    echo "$2 has errors, nothing was changed. See: fsck.vfat -n $2; after a backup, fsck.vfat -a $2"; exit 1; }
mnt=$(mktemp -d); trap 'umount "$mnt" 2>/dev/null || :; rmdir "$mnt"' EXIT
mount -t vfat "$2" "$mnt"
list=$mnt/hypervenom/installed.txt # what to take away with --undo
if [ "$1" = --undo ]; then
    [ -f "$list" ] || { echo "HyperVenom is not there"; exit 1; }
    while read -r f; do case $f in */*|.*|'') ;; *) rm -f "$mnt/$f" ;; esac; done < "$list"
    # Left by the loader: the Wi-Fi firmware and the Bluetooth keys of the console.
    rm -f "$mnt/ps5-bt-sync.json" "$mnt/lib/nxp/pcieuartiw620_combo_v1.bin"
    rmdir "$mnt/lib/nxp" "$mnt/lib" 2>/dev/null || :
    rm -r "$mnt/hypervenom"
else
    for f in bzImage initrd.img cmdline.txt vram.txt; do [ -f "$1/$f" ] || { echo "$1 lacks $f"; exit 1; }; done
    for f in "$1"/*; do
        [ ! -e "$mnt/${f##*/}" ] || { echo "${f##*/} is already there, nothing was changed"; exit 1; }
    done
    [ "$(df --output=avail -k "$mnt" | tail -1)" -gt $(($(du -sk "$1" | cut -f1) + 20480)) ] || { echo "not enough space"; exit 1; }
    mkdir "$mnt/hypervenom"
    (cd "$1" && find . -maxdepth 1 -type f -printf '%f\n') > "$list"
    # bzImage goes last: without it the loader starts nothing.
    for f in "$1"/*; do case ${f##*/} in bzImage|hypervenom) ;; *) cp "$f" "$mnt/" ;; esac; done
    cp -r "$1/hypervenom/." "$mnt/hypervenom/"; sync
    cp "$1/bzImage" "$mnt/"; sync
    echo 1 > /proc/sys/vm/drop_caches
    diff -r -x installed.txt "$1/hypervenom" "$mnt/hypervenom"
    while read -r f; do cmp "$1/$f" "$mnt/$f"; done < "$list"
fi
sync; umount "$mnt"; fsck.vfat -n "$2"
echo OK
