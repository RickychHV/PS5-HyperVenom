#!/bin/bash
# Checks which other drives could be taken for the system of a drive (same labels
# or UUIDs), on a made-up /sys and a fake blkid: no real drive is touched.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/sys/class/block"
printf '#!/bin/sh\ncase "$*" in *"-o export"*) cat %s/blk ;; esac\n' "$work" > "$work/bin/blkid"; chmod +x "$work/bin/blkid"
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1: got [$out]"; failed=1; fi; }
# part DISK NAME: a partition of a disk in the fake /sys
part() {
    mkdir -p "$work/sys/devices/$1/$2"; echo 1 > "$work/sys/devices/$1/$2/partition"
    ln -sfn "$work/sys/devices/$1/$2" "$work/sys/class/block/$2"
}
whole() { mkdir -p "$work/sys/devices/$1"; ln -sfn "$work/sys/devices/$1" "$work/sys/class/block/$1"; }
# rec DEV KEY=VALUE...: what blkid -o export says about a partition (spaces and $ get a backslash)
rec() { echo "DEVNAME=$1"; shift; printf '%s\n' "$@" | sed 's/[ $]/\\&/g'; echo; }
twins() { # DISK ROOT FSTAB
    out=$(PATH=$work/bin:$PATH HV_SYS=$work/sys sh "$top/initramfs/lib/twins" "$@"); rc=$?
}
for d in sda sdb sdc; do whole $d; done
part sda sda1; part sda sda2; part sdb sdb1; part sdb sdb2; part sdc sdc1
printf 'LABEL=ubuntu2404 / ext4 defaults 0 1\nLABEL=boot /boot/efi vfat umask=0077 0 1\n' > "$work/fstab"

# A clone: the same UUIDs and labels on another drive.
{ rec /dev/sda1 LABEL=ubuntu2404 UUID=aaaa-1 TYPE=ext4; rec /dev/sda2 LABEL=boot UUID=1111-1111 TYPE=vfat
  rec /dev/sdb1 LABEL=ubuntu2404 UUID=aaaa-1 TYPE=ext4; rec /dev/sdb2 LABEL=boot UUID=1111-1111 TYPE=vfat; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab"
check "a clone is found" '[ "$out" = sdb ] && [ $rc = 0 ]'
twins sdb /dev/sdb1 "$work/fstab"
check "and the other way round" '[ "$out" = sda ]'

# Only the label "boot" is shared.
{ rec /dev/sda1 LABEL=ubuntu2404 UUID=aaaa-1; rec /dev/sda2 LABEL=boot UUID=1111-1111
  rec /dev/sdb1 LABEL=other UUID=bbbb-2; rec /dev/sdb2 LABEL=boot UUID=2222-2222; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab"
check "a shared label alone is enough" '[ "$out" = sdb ]'
twins sda /dev/sda1 /dev/null
check "without the fstab, only the UUID of the system counts" '[ -z "$out" ]'

# Different drives.
{ rec /dev/sda1 LABEL=ubuntu2404 UUID=aaaa-1; rec /dev/sda2 LABEL=boot UUID=1111-1111
  rec /dev/sdb1 LABEL=fedora UUID=bbbb-2; rec /dev/sdb2 LABEL=efi UUID=2222-2222; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab"
check "different drives print nothing at all" '[ -z "$out" ] && [ $rc = 0 ]'

# Two partitions of the same disk are not a conflict.
{ rec /dev/sda1 LABEL=ubuntu2404 UUID=aaaa-1; rec /dev/sda2 LABEL=boot UUID=1111-1111
  rec /dev/sda3 LABEL=boot UUID=1111-1111; } > "$work/blk"; part sda sda3
twins sda /dev/sda1 "$work/fstab"
check "the same disk does not count" '[ -z "$out" ]'

# Quotes, comments, UUID=, PARTUUID=, PARTLABEL= and capitals.
printf '# LABEL=ghost / ext4 0 0\nUUID="cccc-3" /data ext4 0 2\n  PARTUUID=%s /x ext4 0 2\nPARTLABEL='"'"'My\\040Part'"'"' /y ext4 0 2\n' dddd-4 > "$work/fstab2"
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 LABEL=ghost
  rec /dev/sdc1 UUID=CCCC-3; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab2"
check "comments are ignored, quotes and capitals are not a problem" '[ "$out" = sdc ]'
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 PARTUUID=DDDD-4; rec /dev/sdc1 PARTLABEL="My Part"; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab2"
check "PARTUUID and PARTLABEL, in both directions" '[ "$out" = "sdb sdc" ]'
{ rec /dev/sdb1 PARTLABEL="My Part"; rec /dev/sdc1 PARTUUID=dddd-4; rec /dev/sda1 UUID=zzzz; } > "$work/blk"
twins sdb /dev/sdb1 "$work/fstab2"
check "no duplicates, own disk left out" '[ "$out" = sdc ]'

# /dev/disk/by-* paths, with escapes; \040 in fstab.
printf '/dev/disk/by-label/my\\x20root / ext4 0 1\n/dev/disk/by-uuid/EEEE-5 /a ext4 0 1\nLABEL=with\\040space /b ext4 0 1\n' > "$work/fstab3"
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 "LABEL=my root"; rec /dev/sdc1 UUID=eeee-5; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab3"
check "by-label with \\x20 and by-uuid" '[ "$out" = "sdb sdc" ]'
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 "LABEL=with space"; } > "$work/blk"
twins sda /dev/sda1 "$work/fstab3"
check "\\040 in the fstab" '[ "$out" = sdb ]'

# The UUID of the system is compared even if the fstab is missing; loop devices are skipped.
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 UUID=aaaa-1; rec /dev/loop0 UUID=aaaa-1; } > "$work/blk"
twins sda /dev/sda1 "$work/nothing"
check "a missing fstab is fine, and loops are skipped" '[ "$out" = sdb ] && [ $rc = 0 ]'
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 UUID=aaaa-1; } > "$work/blk"; rm "$work/sys/class/block/sdb1"
twins sda /dev/sda1 /dev/null
check "a device that is not in /sys is skipped" '[ -z "$out" ]'
sh "$top/initramfs/lib/twins" sda 2>/dev/null; rc=$?
check "wrong usage fails" '[ $rc = 2 ]'

# The warning inside a running guest: the functions of cartridge, with a fake partition list.
mkdir -p "$work/hv" "$work/state"; : > "$work/partitions"
sed -n '/^disk_of()/,/^} 2>\/dev\/null/p' "$top/initramfs/lib/cartridge" | sed "s,/proc/partitions,$work/partitions," > "$work/funcs"
printf '#!/bin/sh\nsleep ${HV_SLOW:-0}; exec sh %s/initramfs/lib/twins "$@"\n' "$top" > "$work/hv/twins"; chmod +x "$work/hv/twins"
cat > "$work/loop" <<U
. "$top/initramfs/lib/lang"; lang=en
export PATH=$work/bin:\$PATH HV_SYS=$work/sys
HV=$work/hv state=$work/state mnt=$work dev=/dev/sda1
warn() { echo "\$1" >> $work/warned; }
. $work/funcs
tjob='' tknown='' tparts=\$(cat $work/partitions)
for i in 1 2 3 4 5 6; do
    case \$i in 2) echo more >> $work/partitions ;; 5) echo again >> $work/partitions ;; esac
    watch_twins; sleep 0.3
done
[ -z "\$tjob" ] || kill "\$tjob"
U
lang_ok=1
{ rec /dev/sda1 UUID=aaaa-1; rec /dev/sdb1 UUID=aaaa-1; } > "$work/blk"; part sdb sdb1; : > "$work/warned"; rm -f "$work/fstab"
check "(the guest) nothing is looked at while the drives do not change" 'sh "$work/loop" >/dev/null 2>&1; [ "$(grep -c . "$work/warned")" = 1 ]'
check "(the guest) a new twin is warned about once" 'grep -q "same names.*(sdb)" "$work/warned"'
: > "$work/warned"; echo untouched > "$work/state/x"
HV_SLOW=5 timeout 20 sh "$work/loop" >/dev/null 2>&1
check "(the guest) a slow blkid does not hold the loop up" '[ ! -s "$work/warned" ]'
exit $failed
