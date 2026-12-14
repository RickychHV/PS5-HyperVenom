#!/bin/bash
# Turns an installed Linux into a subcartridge: one file that HyperVenom starts from a
# drive with several systems. The original is only read, never changed.
#
#   sudo scripts/make-subcart.sh SOURCE FOLDER NAME MAX_GB      copy a system
#   sudo scripts/make-subcart.sh --grow FILE.img MAX_GB         raise the maximum of one
#
# SOURCE: the partition with the system (/dev/sdX2), or a file with one. It must be unmounted,
#         or be the same partition as FOLDER: the system then stays there, next to its copy.
# FOLDER: where the ext4 partition of the new drive is mounted. The file goes to FOLDER/cartuchos.
# MAX_GB: the most it may grow. It only takes what it uses.
set -euo pipefail
export LC_ALL=C PATH=/usr/sbin:/sbin:$PATH
die() { echo "Error: $*" >&2; exit 1; }
usage() { sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 2; }
number() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] || die "el tamaño máximo debe ser un número de GB"; }
kind() { blkid -p -s TYPE -o value "$1" 2>/dev/null || true; }
GB=$((1024 ** 3))
# Mounts of its own: no service of this system can keep a copy of them, and the file with it.
if [ -z "${HV_OWN_MOUNTS:-}" ] && [ "$(id -u)" = 0 ]; then
    HV_OWN_MOUNTS=1 exec unshare --mount --propagation private bash "$(realpath "$0")" "$@"
fi

if [ "${1:-}" = --grow ]; then
    [ $# = 3 ] || usage
    [ "$(id -u)" = 0 ] || die "hace falta sudo"
    [ -f "$2" ] && [ ! -h "$2" ] && [ "$(kind "$2")" = ext4 ] || die "$2 no es un subcartucho"
    number "$3"
    [ -z "$(losetup -j "$2")" ] || die "está en uso"
    [ $(($3 * GB)) -gt "$(stat -c %s "$2")" ] || die "ya mide eso o más; solo se puede agrandar"
    e2fsck -fp "$2" || [ $? -lt 2 ] || die "necesita una revisión: e2fsck $2"
    truncate -s "$3G" "$2"
    resize2fs "$2"; e2fsck -fn "$2" >/dev/null || die "la revisión final encontró errores"
    echo "Listo: ahora puede crecer hasta $3 GB."
    exit 0
fi

[ $# = 4 ] || usage
[ "$(id -u)" = 0 ] || die "hace falta sudo"
source=$1 folder=$2 name=$3 max=$4
number "$max"
[[ $name =~ ^[[:alnum:]][[:alnum:]\ ._-]{0,39}$ ]] || die "el nombre solo puede tener letras, números, espacios, puntos y guiones"
[ -b "$source" ] || [ -f "$source" ] || die "no existe $source"
[ "$(kind "$source")" = ext4 ] || die "$source no es ext4; por ahora solo se copian sistemas ext4"
# A copy of a system in use would be a mix of old and new.
same=
if [ -b "$source" ] && [ "$(lsblk -nro MOUNTPOINTS "$source")" = "$(realpath "$folder")" ]; then
    same=1
elif [ -b "$source" ]; then
    [ -z "$(lsblk -nro MOUNTPOINTS "$source" | tr -d '[:space:]')" ] || die "$source está en uso: desmóntalo primero"
else
    [ -z "$(losetup -j "$source")" ] || die "$source está en uso"
fi
[ -n "$same" ] || ! dumpe2fs -h "$source" 2>/dev/null | grep -q needs_recovery || die "$source no se cerró bien: ábrelo y apágalo de forma normal, o revísalo con e2fsck"
[ "$(findmnt -no FSTYPE --mountpoint "$folder" || true)" = ext4 ] || die "$folder debe ser una partición ext4 montada"
out=$folder/cartuchos/$name.img part=$folder/cartuchos/.$name.part
[ ! -e "$out" ] || die "ya existe $out"

tmp=$(mktemp -d) made=
clean() {
    for m in new old; do ! mountpoint -q "$tmp/$m" || umount "$tmp/$m" || true; done
    rmdir "$tmp/new" "$tmp/old" "$tmp" 2>/dev/null || true
    [ -z "$made" ] || rm -f -- "$part"
}
trap clean EXIT; trap 'exit 130' INT TERM HUP
mkdir "$tmp/old" "$tmp/new"
if [ -n "$same" ]; then
    mount --bind "$folder" "$tmp/old"; mount -o remount,bind,ro,nosuid,nodev,noexec "$tmp/old"
else
    mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$source" "$tmp/old"
fi
[ -e "$tmp/old/sbin/init" ] || [ -h "$tmp/old/sbin/init" ] || die "ahí no hay un sistema Linux"
system=$(sed -n 's/^PRETTY_NAME=//p' "$tmp/old/usr/lib/os-release" | tr -d "\"'")
used=$(df -B1 --output=used "$tmp/old" | tail -1) inside=$(du -s -B1 "$tmp/old/cartuchos" 2>/dev/null | cut -f1 || true)
used=$((used - ${inside:-0})) free=$(df -B1 --output=avail "$folder" | tail -1)
[ "$free" -gt $((used + used / 20 + 3 * GB)) ] || die "no cabe: ocupa $((used / GB)) GB y quedan $((free / GB)) GB (deben sobrar 3)"
[ $((max * GB)) -gt $((used + used / 10 + 2 * GB)) ] || die "el máximo es muy chico: el sistema ya ocupa $((used / GB)) GB"

echo "Copiando $system ($((used / GB)) GB). El original solo se lee."
mkdir -p "$folder/cartuchos"
rm -f -- "$part"; made=1
truncate -s "${max}G" "$part"
mkfs.ext4 -q -m 1 "$part" # with a UUID of its own
mount -o loop,discard,nosuid,nodev "$part" "$tmp/new"

# Swap files cannot have holes, and the system does without them.
# Nor does a system carry the other subcartridges of its drive.
skip=(--exclude=/cartuchos --exclude=/lost+found)
while read -r what where type _; do
    [ "$type" = swap ] && [[ $what = /* && $what != /dev/* ]] && skip+=(--exclude="$what")
done < <(grep -v '^[[:space:]]*#' "$tmp/old/etc/fstab" 2>/dev/null || true)
[ ! -f "$tmp/old/swap.img" ] || skip+=(--exclude=/swap.img)
[ ! -f "$tmp/old/swapfile" ] || skip+=(--exclude=/swapfile)
copy=(rsync -aHAXS --numeric-ids "${skip[@]}")
"${copy[@]}" "$tmp/old/" "$tmp/new/"

echo "Comparando cada archivo con el original"
sync; echo 1 > /proc/sys/vm/drop_caches
differ=$("${copy[@]}" -nci --delete "$tmp/old/" "$tmp/new/")
[ -z "$differ" ] || { echo "$differ" | head >&2; die "la copia no quedó igual"; }

# Its own root; the other partitions of the old drive are not there any more.
if [ -f "$tmp/new/etc/fstab" ]; then
    uuid=$(blkid -p -s UUID -o value "$part")
    awk -v uuid="$uuid" '
        /^[ \t]*(#|$)/ { print; next }
        $2 == "/" { $1 = "UUID=" uuid; print; next }
        $1 ~ /^(UUID|LABEL|PARTUUID|PARTLABEL)=|^\/dev\// || $3 == "swap" { print "# HyperVenom: " $0; next }
        { print }' "$tmp/old/etc/fstab" > "$tmp/fstab"
    cat "$tmp/fstab" > "$tmp/new/etc/fstab"; rm "$tmp/fstab"
fi
fstrim "$tmp/new"; umount "$tmp/new" "$tmp/old"
for i in 1 2 3 4 5; do [ -n "$(losetup -j "$part")" ] || break; sleep 1; done
[ -z "$(losetup -j "$part")" ] || die "el archivo nuevo sigue abierto" # e2fsck would damage it
e2fsck -fn "$part" >/dev/null 2>&1 || die "la revisión final encontró errores"
sync "$part"; mv -- "$part" "$out"; made=; sync -f "$out"
echo "Listo: $out ocupa $(du -h "$out" | cut -f1) y puede crecer hasta $max GB."
