#!/bin/bash
# Makes a subcartridge from a small system, on files instead of drives. Needs root.
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "needs root"; exit 2; }
top=$(cd "$(dirname "$0")/.." && pwd); tool=$top/scripts/make-subcart.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/hv-make.XXXXXX"); export PATH=/usr/sbin:$PATH LC_ALL=C
trap 'for m in look drive; do umount "$work/$m" 2>/dev/null; done; rm -rf "$work"' EXIT
failed=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; failed=1; fi; }
mkdir -p "$work"/{old/{usr/lib,usr/sbin,etc,home/ana},drive,look}
cd "$work/old"; ln -s usr/sbin sbin; cp /bin/true usr/sbin/init
echo 'PRETTY_NAME="Test 1"' > usr/lib/os-release
printf '# mine\nUUID=1111-old / ext4 defaults 0 1\nUUID=AAAA /boot/efi vfat umask=0077 0 1\n/swap.img none swap sw 0 0\ntmpfs /tmp tmpfs defaults 0 0\n' > etc/fstab
head -c 5000000 /dev/urandom > home/ana/photo; ln home/ana/photo home/ana/same; chown -R 1234:1234 home/ana; chmod 4755 usr/sbin/init
truncate -s 300M home/ana/holes; echo end >> home/ana/holes; python3 -c 'import os; os.setxattr("home/ana/photo", "user.x", b"y")'; setcap cap_net_raw+ep usr/sbin/init
head -c 30000000 /dev/zero > swap.img
truncate -s 1G "$work/old.img"; mkfs.ext4 -q -d "$work/old" "$work/old.img"; before=$(sha256sum < "$work/old.img")
truncate -s 12G "$work/drive.img"; mkfs.ext4 -q "$work/drive.img"; mount -o loop "$work/drive.img" "$work/drive"
cd /
make() { "$tool" "$@" > "$work/out" 2>&1; echo $?; }
check "a system becomes a file" "$(make "$work/old.img" "$work/drive" 'Mi sistema' 6)" 0; tail -1 "$work/out"
f="$work/drive/cartuchos/Mi sistema.img"
check "the original did not change" "$(sha256sum < "$work/old.img")" "$before"
check "it only takes what it uses" "$(($(du -m "$f" | cut -f1) < 200))" 1
check "it can grow up to the maximum" "$(stat -c %s "$f")" $((6 * 1024 ** 3))
mount -o loop,ro "$f" "$work/look"; l=$work/look
uuid=$(blkid -p -s UUID -o value "$f")
check "it has a name of its own" "$([ "$uuid" != "$(blkid -p -s UUID -o value "$work/old.img")" ] && echo yes)" yes
check "its root is itself, and the old drives are out" "$(grep -v '^#' "$l/etc/fstab" | tr '\n' '|')" "UUID=$uuid / ext4 defaults 0 1|tmpfs /tmp tmpfs defaults 0 0|"
check "files are the same" "$(cmp "$l/home/ana/photo" "$work/old/home/ana/photo" && echo yes)" yes
check "owners, permissions, links and attributes too" "$(stat -c '%u %a %h' "$l/home/ana/photo" "$l/usr/sbin/init" | tr '\n' ' ')$(python3 -c 'import os, sys; print(os.getxattr(sys.argv[1], "user.x").decode())' "$l/home/ana/photo") $(getcap "$l/usr/sbin/init" | grep -o cap_net_raw)" "$(stat -c '%u %a %h' "$work/old/home/ana/photo" "$work/old/usr/sbin/init" | tr '\n' ' ')y cap_net_raw"
check "no swap file" "$(ls "$l/swap.img" 2>/dev/null)" ""
umount "$l"
check "the same name is refused" "$(make "$work/old.img" "$work/drive" 'Mi sistema' 6)" 1
check "a name with a path is refused" "$(make "$work/old.img" "$work/drive" '../x' 6)" 1
check "a system that does not fit is refused" "$(make "$work/old.img" "$work/drive" 'Otro' 1)" 1
mount -o loop "$work/old.img" "$l"
check "a system in use is refused" "$(make "$work/old.img" "$work/drive" 'Otro' 6)" 1
umount "$l"
check "a folder that is no drive is refused" "$(make "$work/old.img" "$work/look" 'Otro' 6)" 1
dev=$(findmnt -no SOURCE "$work/drive"); rm -r "$work/drive/lost+found"; cp -a "$work/old/." "$work/drive/"
check "a system can have its copy next to it" "$(make "$dev" "$work/drive" 'Vecino' 6)" 0; tail -1 "$work/out"
mount -o loop,ro "$work/drive/cartuchos/Vecino.img" "$l"
check "with its files, without the other systems" "$(ls "$l" | tr '\n' ' ')" 'etc home lost+found sbin usr '
umount "$l"; rm "$work/drive/cartuchos/Vecino.img"
check "it can be made bigger" "$(make --grow "$f" 9)" 0
check "and its filesystem too" "$(dumpe2fs -h "$f" 2>/dev/null | awk '/^Block count/ { print $3 * 4096 }')" $((9 * 1024 ** 3))
check "but not smaller" "$(make --grow "$f" 5)" 1
check "nothing half made is left" "$(ls -A "$work/drive/cartuchos")" "Mi sistema.img"
check "nothing stays open" "$(losetup -nO BACK-FILE | grep -c "^$work/\(drive/\|old\)")" 0
exit $failed
