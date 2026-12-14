#!/bin/bash
# HyperVenom first on a drive that already starts Ubuntu from the loader. On the PS5 the
# loader opens HyperVenom, without any jump; a PC keeps its own start (folder EFI).
#     sudo scripts/boot-first.sh USB_FOLDER BOOT_PARTITION
#     sudo scripts/boot-first.sh --undo BOOT_PARTITION
# USB_FOLDER comes from build-usb-direct.py. The files of Ubuntu move to the folder
# "antes-de-hypervenom" of the partition, so the way back also works from a PC, by hand.
set -eu
[ "$(id -u)" = 0 ] && [ $# = 2 ] && [ -b "$2" ] || { echo "usage: sudo $0 USB_FOLDER|--undo BOOT_PARTITION"; exit 2; }
files="initrd.img cmdline.txt vram.txt bzImage" # bzImage last: without it the loader starts nothing
was=$(findmnt -no TARGET "$2" || :); mnt=$(mktemp -d)
[ -z "$was" ] || umount "$was"
trap 'umount "$mnt" 2>/dev/null || :; rmdir "$mnt" || :; [ -z "$was" ] || mount "$was"' EXIT
fsck.vfat -n "$2" || { echo "$2 has errors, nothing was changed"; exit 1; }
mount -t vfat "$2" "$mnt"; old=$mnt/antes-de-hypervenom
others() { (cd "$mnt" && find EFI linux24 -type f -exec sha256sum {} + 2>/dev/null | sort); }
before=$(others)
if [ "$1" = --undo ]; then
    for f in $files; do [ -f "$old/$f" ] || { echo "$old lacks $f"; exit 1; }; done
    (cd "$old" && sha256sum -c SHA256SUMS)
    rm -f "$mnt/bzImage"; sync
    for f in $files; do rm -f "$mnt/$f"; mv "$old/$f" "$mnt/$f"; sync; done
    rm -rf "$old" "$mnt/hypervenom"; rm -f "$mnt/bazzite-bootc-loader-v3.4.5.elf"
    rm -f "$mnt/ps5-bt-sync.json" # the Bluetooth keys of the console, left by the loader
else
    for f in $files bazzite-bootc-loader-v3.4.5.elf; do [ -f "$1/$f" ] || { echo "$1 lacks $f"; exit 1; }; done
    for f in $files; do [ -f "$mnt/$f" ] || { echo "the partition lacks $f: see add-direct-to-drive.sh"; exit 1; }; done
    [ ! -e "$old" ] || { echo "already done: use --undo first"; exit 1; }
    [ "$(df --output=avail -k "$mnt" | tail -1)" -gt $(($(du -sk "$1" | cut -f1) + 20480)) ] || { echo "not enough space"; exit 1; }
    mkdir "$old" "$mnt/new"
    cp "$1"/{initrd.img,cmdline.txt,vram.txt,bzImage,bazzite-bootc-loader-v3.4.5.elf} "$mnt/new/"
    (cd "$mnt" && sha256sum $files) > "$old/SHA256SUMS"
    mkdir -p "$mnt/hypervenom"; [ ! -f "$1/hypervenom/LEEME.txt" ] || cp "$1/hypervenom/LEEME.txt" "$mnt/hypervenom/"; sync
    mv "$mnt/bzImage" "$old/"
    for f in initrd.img cmdline.txt vram.txt; do mv "$mnt/$f" "$old/"; done
    (cd "$old" && sha256sum --quiet -c SHA256SUMS)
    mv "$mnt/new/bazzite-bootc-loader-v3.4.5.elf" "$mnt/"
    for f in $files; do mv "$mnt/new/$f" "$mnt/"; done
    rmdir "$mnt/new"; sync; echo 1 > /proc/sys/vm/drop_caches
    for f in $files bazzite-bootc-loader-v3.4.5.elf; do cmp "$1/$f" "$mnt/$f"; done
fi
[ "$before" = "$(others)" ] || { echo "WARNING: the start of the PC changed"; exit 1; }
sync; umount "$mnt"; fsck.vfat -n "$2"
echo OK
