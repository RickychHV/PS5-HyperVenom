#!/bin/bash
# Saves the log on a FAT32 image, as with a HyperVenom drive. Needs root: it
# mounts in its own namespace. blkid only knows about that image.
set -u
[ "$(id -u)" = 0 ] || { echo "run it with sudo"; exit 2; }
[ -n "${INSIDE:-}" ] || INSIDE=1 exec unshare -m --propagation private bash "$0" "$@"
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0 loop=
trap 'umount "$work/card" "$work/state/usblog" 2>/dev/null; [ -z "$loop" ] || losetup -d "$loop"; rm -rf --one-file-system "$work"' EXIT
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
mkdir "$work"/{bin,card,state}; truncate -s 64M "$work/img"; mkfs.vfat -F 32 "$work/img" >/dev/null 2>&1
loop=$(losetup --show -f "$work/img"); vol=$(blkid -c /dev/null -s UUID -o value "$loop")
cat > "$work/bin/blkid" <<U
#!/bin/sh
echo "\$*" >> "$work/asked"
case "\$*" in *"-s UUID"*) echo $vol ;; *) cat "$work/devices" ;; esac
U
chmod +x "$work/bin/blkid"; echo "$loop" > "$work/devices"; echo "quiet hypervenom.log=USB" > "$work/cmdline"
log() { HV_STATE=$work/state HV_CMDLINE=$work/cmdline PATH=$work/bin:$PATH timeout 30 sh "$top/initramfs/lib/log" "$@"; }
look() { mount -o ro "$loop" "$work/card"; eval "$1"; r=$?; umount "$work/card"; return $r; }
d=$work/card/hypervenom/registro
log "hello one"; log --save
check "a drive without HyperVenom is not written" 'look "[ ! -e $work/card/hypervenom ]"'
mount "$loop" "$work/card"; mkdir -p "$d"; : > "$work/card/hypervenom/hypervenom.img"; echo song > "$work/card/song.mp3"
for i in 06 07 08 09 37; do : > "$d/00$i-old.log"; done; umount "$work/card"
log --save-usb
check "the session gets the next number" 'look "grep -q \"hello one\" $d/0038-*.log"'
check "with the messages of the kernel" 'look "grep -q \"== kernel\" $d/0038-*.log"'
check "old sessions go away one by one" 'look "[ ! -e $d/0008-old.log ] && [ -e $d/0009-old.log ]"'
log "hello two"; : > "$work/asked"; mkdir "$work/guest"; log --save "$work/guest"
check "later saves go to the same file" 'look "[ \$(ls $d | grep -c ^0038) = 1 ] && grep -q \"hello two\" $d/0038-*.log"'
check "without opening other drives" 'grep -q "UUID=$vol" "$work/asked" && ! grep -q TYPE=vfat "$work/asked"'
check "and never on the drive of a system" '[ -z "$(ls "$work/guest")" ]'
check "the drive is left closed and clean" '! grep -q "$loop" /proc/mounts && fsck.vfat -n "$loop" >/dev/null'
check "music is untouched" 'look "[ \$(cat $work/card/song.mp3) = song ]"'
echo quiet > "$work/cmdline"; rm "$work/asked"; log --save; log --save-usb
check "without the option nothing is saved" '[ ! -e "$work/asked" ]'
echo "quiet hypervenom.log=LABEL=x" > "$work/cmdline"; log --save "$work/guest"; log --save-usb
check "other destinations work as before" 'ls "$work"/guest/var/log/hypervenom/*.log >/dev/null'
exit $failed
