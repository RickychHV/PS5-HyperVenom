#!/bin/bash
# Makes a whole-drive image of a HyperVenom-only USB, with the same partitions as the
# Ubuntu drive that the loader of the PS5 already starts: GPT, partition 2 is a 499 MB
# FAT32 "EFI System" at sector 2048, partition 1 is an ext4 after it (empty here).
#     sudo scripts/build-usb-disk.sh USB_FOLDER OUTPUT.img
# USB_FOLDER comes from build-usb.py. Only OUTPUT.img is written, never a drive.
set -eu
[ "$(id -u)" = 0 ] && [ -f "$1/hypervenom/CRC32" ] && [ -n "$2" ] || { echo "usage: sudo $0 USB_FOLDER OUTPUT.img"; exit 2; }
[ ! -e "$2" ] || { echo "$2 already exists"; exit 1; }
[ -n "${INSIDE:-}" ] || INSIDE=1 exec unshare -m --propagation private bash "$0" "$@"
mnt=$(mktemp -d) loop=
trap 'umount "$mnt" 2>/dev/null || :; [ -z "$loop" ] || losetup -d "$loop"; rmdir "$mnt"' EXIT
truncate -s 600M "$2"
sgdisk -n 2:2048:1023999 -t 2:EF00 -c 2:primary -n 1:1024000:0 -t 1:8300 -c 1:primary "$2" >/dev/null
# The label is not "boot": the Ubuntu drive has that one, and twins are refused.
loop=$(losetup --show -f -o $((2048 * 512)) --sizelimit $((1021952 * 512)) "$2")
mkfs.vfat -F 32 -s 8 -n HVBOOT "$loop" >/dev/null
mount -t vfat "$loop" "$mnt"
cp -r "$1/." "$mnt/"; mkdir -p "$mnt/hypervenom/registro"; sync
diff -r -x registro "$1" "$mnt"
umount "$mnt"; fsck.vfat -n "$loop"; losetup -d "$loop"
loop=$(losetup --show -f -o $((1024000 * 512)) --sizelimit $(((600 * 2048 - 34 - 1024000) / 8 * 8 * 512)) "$2")
mkfs.ext4 -q -L HVDATOS "$loop"
losetup -d "$loop"; loop=
[ -z "${SUDO_UID:-}" ] || chown "$SUDO_UID:$SUDO_GID" "$2"
sgdisk -v "$2" | tail -2; sgdisk -p "$2" | tail -3
