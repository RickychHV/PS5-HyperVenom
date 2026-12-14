#!/bin/bash
# Build a PS5-HyperVenom image from a stock PS5 Linux initramfs.
#
# The kernel unpacks concatenated cpio archives in order and later files win.
# So the base image is copied untouched and a small archive is appended to it.
# The original /init is kept as /init.stock.
set -euo pipefail

usage() {
    cat <<'U'
Usage: build-ramhost-initramfs.sh --base INITRD --output IMAGE

  --base    stock PS5 initramfs made by initramfs-tools (never modified)
  --output  image to create (must not exist)

Optional, taken from the running system by default:
  --modules   directory with the modules of the PS5 kernel in the base image
  --firmware  directory with the firmware files
  --kernel    the PS5 kernel of the base image, to start it again after each system
  --vds       directory with vdsd, vdsctl and vds_hcd.ko for that kernel: the headphone
              jack of a wireless DualSense (used only with hypervenom.pad-audio=1)

The result contains firmware that may not be redistributable (internal Wi-Fi).
Build it for yourself; do not publish it.
U
}
die() { echo "error: $*" >&2; exit 1; }

base='' output='' modules='' kernel='' vds='' firmware=/usr/lib/firmware
while [ $# -gt 0 ]; do
    case $1 in
        --base)    [ $# -ge 2 ] || die "--base needs a value"; base=$2; shift 2 ;;
        --output)  [ $# -ge 2 ] || die "--output needs a value"; output=$2; shift 2 ;;
        --modules)  [ $# -ge 2 ] || die "--modules needs a value"; modules=$2; shift 2 ;;
        --firmware) [ $# -ge 2 ] || die "--firmware needs a value"; firmware=$2; shift 2 ;;
        --kernel)  [ $# -ge 2 ] || die "--kernel needs a value"; kernel=$2; shift 2 ;;
        --vds)     [ $# -ge 2 ] || die "--vds needs a value"; vds=$2; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *)         usage >&2; die "unknown option: $1" ;;
    esac
done
[ -n "$base" ] && [ -n "$output" ] || { usage >&2; exit 2; }
[ -r "$base" ] || die "cannot read $base"
[ ! -e "$output" ] || die "$output already exists"
for c in cpio gzip file unmkinitramfs gcc mksquashfs depmod; do
    command -v "$c" >/dev/null || die "missing command: $c"
done

top=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
src=$top/initramfs
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

echo "Reading $base"
mkdir "$work/base" "$work/add"
unmkinitramfs "$base" "$work/base"
root=$work/base
[ -d "$root/main" ] && root=$root/main

[ ! -e "$root/hypervenom" ] || die "the base image already contains HyperVenom"
[ -f "$root/init" ] && [ -r "$root/scripts/functions" ] ||
    die "the base does not look like an initramfs-tools image"
for c in sh mount umount openvt env clear readlink cut grep dmesg reboot poweroff udevadm \
         chroot stat blkid modprobe dhcpcd e2fsck pidof find \
         losetup tail tr sort wc rmdir blockdev awk sed cat base32; do
    [ -L "$root/usr/bin/$c" ] || [ -e "$root/usr/bin/$c" ] || [ -e "$root/usr/sbin/$c" ] || die "the base image lacks '$c'"
done

install -m 0755 "$src/init" "$work/add/init"
install -m 0755 "$root/init" "$work/add/init.stock"
mkdir -m 0755 "$work/add/hypervenom"
cp -R "$src"/lib/. "$work/add/hypervenom/"
chmod -R u=rwX,go=rX "$work/add/hypervenom"
chmod 0755 "$work"/add/hypervenom/{bluetooth,cartridge,cartridge-enter,claude,claude-stage,clock,detect,diag,eject,guest-command,kernel-of,ownkernel} \
    "$work"/add/hypervenom/{hardware,keep,light,log,manager,reload,scan,screen,setup,subcart,teardown,task,textmenu,thermal,twins,uas-off,usbwatch,wifi-test}
mkdir -p "$work/add/usr/bin"
for c in diag claude; do ln -s "/hypervenom/$c" "$work/add/usr/bin/$c"; done # easy to type in the terminal

# The graphical menu. Static: an initramfs has few libraries.
(cd "$top/ui" && gcc -std=gnu11 -O2 -Wall -Wextra -static -s -o "$work/add/hypervenom/hvui" hvui.c)

# Every driver of the PS5 kernel, and the firmware for its devices and for the
# usual USB adapters. The GPU firmware is already in the base image.
kver=$(basename "$(echo "$root"/usr/lib/modules/*)")
[ -d "$root/usr/lib/modules/$kver" ] || die "the base image must have the modules of exactly one kernel"
[ -n "$modules" ] || modules=/usr/lib/modules/$kver
[ -n "$kernel" ] || kernel=/boot/vmlinuz-$kver
[ -r "$kernel" ] || die "cannot read $kernel (see --kernel)"
file -bL "$kernel" | grep -qF "version $kver " || die "$kernel is not the kernel $kver"
install -m 0644 "$kernel" "$work/add/hypervenom/vmlinuz"
[ -f "$modules/modules.dep" ] || die "no kernel modules in $modules (see --modules)"
# Same version is not enough: the modules must come from the same build.
amdgpu=kernel/drivers/gpu/drm/amd/amdgpu
cmp -s "$modules/$amdgpu/amdgpu.ko" "$root/usr/lib/modules/$kver/$amdgpu/amdgpu.ko" ||
    die "the modules in $modules are not from the same build as the base image"
pack=$work/pack
mkdir -p "$pack/modules/$kver" "$pack/firmware"
cp -R "$modules/kernel" "$modules"/modules.* "$pack/modules/$kver/"
for d in updates extra; do
    [ ! -d "$modules/$d" ] || cp -RL "$modules/$d" "$pack/modules/$kver/"
done
for f in aic8800D80 aic8800DC nxp rtl_bt regulatory.db regulatory.db.p7s; do
    if [ -e "$firmware/$f" ]; then cp -RL "$firmware/$f" "$pack/firmware/"
    else echo "note: no $f in $firmware"; fi
done
# Bluetooth for the menu (see lib/bluetooth): the programs of this system and their libraries.
bt=$pack/bluetooth
mkdir -p "$bt"/{etc/bluetooth,usr/bin,usr/lib,usr/lib64,usr/sbin}
if [ -n "$vds" ]; then
    [ "$(modinfo -F vermagic "$vds/vds_hcd.ko" | cut -d' ' -f1)" = "$kver" ] || die "$vds/vds_hcd.ko is not for kernel $kver"
    install -m 0644 "$vds/vds_hcd.ko" "$bt/"
    install -D -m 0644 "$vds/LICENSE" "$bt/usr/share/licenses/vds"
fi
for c in /usr/libexec/bluetooth/bluetoothd /usr/bin/dbus-daemon ${vds:+"$vds/vdsd" "$vds/vdsctl"}; do
    [ -x "$c" ] || die "missing $c (packages bluez and dbus-daemon, or --vds)"
    case $c in /usr/*) install -D -m 0755 "$c" "$bt$c" ;; *) install -D -m 0755 "$c" "$bt/usr/libexec/${c##*/}" ;; esac
    ldd "$c" | grep -o '/[^ ]*' | while read -r l; do
        case $l in /usr/*) ;; *) l=/usr$l ;; esac
        install -D -m 0755 "$l" "$bt$l"
    done
done
cp "$src/bluetooth-etc/hypervenom-bus.conf" "$src/bluetooth-etc/passwd" "$src/bluetooth-etc/group" "$bt/etc/"
cp "$src/bluetooth-etc/main.conf" "$bt/etc/bluetooth/"
mksquashfs "$pack" "$work/add/hypervenom/ps5.squashfs" -comp zstd -all-root -no-progress -quiet \
    -mkfs-time "${SOURCE_DATE_EPOCH:-0}" -all-time "${SOURCE_DATE_EPOCH:-0}"

# These are missing from stock images. They only need the C library.
for c in unshare kexec; do
    program=$(command -v "$c" || ls "/usr/sbin/$c" 2>/dev/null) || die "missing command: $c"
    install -m 0755 "$program" "$work/add/hypervenom/$c"
    libs=$(ldd "$program" | awk '$2 == "=>" {print $1}')
    [ "$libs" = libc.so.6 ] || die "unexpected libraries in $c: $libs"
done

find "$work/add" -exec touch -h -d "@${SOURCE_DATE_EPOCH:-0}" {} +

(cd "$work/add" && find . -mindepth 1 -print0 | LC_ALL=C sort -z |
    cpio --quiet --null --create --format=newc --owner=0:0 --reproducible) |
    gzip -9n > "$work/add.cpio.gz"

# Archives must start on a 4-byte boundary; the kernel skips zero padding.
size=$(stat -Lc %s "$base")
cp -- "$base" "$work/out"
chmod 0644 "$work/out"
truncate -s $(( (size + 3) / 4 * 4 )) "$work/out"
cat "$work/add.cpio.gz" >> "$work/out"
mv -- "$work/out" "$output"

echo "Kernel $kver: $(find "$pack/modules" -name '*.ko*' | wc -l) modules"
echo "Created $output ($(stat -c %s "$output") bytes, base $size)"
