#!/bin/bash
# Checks which drives are taken for Windows, with folders instead of drives.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{bin,hv,probe,windows/EFI/Microsoft/Boot,installer/efi/microsoft/boot,linux/EFI/ubuntu}
: > "$work/windows/EFI/Microsoft/Boot/bootmgfw.efi"; : > "$work/installer/efi/microsoft/boot/bcd"
cp "$top"/initramfs/lib/{lang,kernel-of} "$work/hv/"; sed -i 's/^case .lang.*/lang=es/' "$work/hv/lang"
# The fakes go by their path: busybox prefers its own mount and umount.
sed "s,^HV=/hypervenom,HV=$work/hv,; s,/run/hypervenom/,$work/,g; s,\[ -b \"\$dev\" \],true,; s,/sys/block/sd\*,/none/*,; s,\bu*mount \(-\|\"\),$work/bin/&," "$top/initramfs/lib/scan" > "$work/hv/scan"
cat > "$work/bin/blkid" <<U
#!/bin/sh
case "\$*" in *"-o device"*) cat "$work/devices" ;; *TYPE*) echo vfat ;; *) echo 1234-ABCD ;; esac
U
cat > "$work/bin/mount" <<U
#!/bin/sh
case "\$*" in *ro,*) ;; *) echo "\$*" >> "$work/written" ;; esac
rmdir "$work/probe"; for dir; do :; done
dev=\$(echo "\$*" | sed 's,.*/dev/\([a-z]*\).*,\1,'); ln -s "$work/\$dev" "$work/probe"
U
printf '#!/bin/sh\nrm "%s/probe"; mkdir "%s/probe"; echo >> "%s/closed"\n' "$work" "$work" "$work" > "$work/bin/umount"
printf '#!/bin/sh\n' > "$work/bin/udevadm"; chmod +x "$work"/bin/*
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1: $out"; failed=1; fi; }
scan() { echo "/dev/$1" > "$work/devices"; : > "$work/closed"; out=$(PATH=$work/bin:$PATH sh "$work/hv/scan"); }
scan windows;   check "a drive with Windows is recognized"     '[[ "$out" == win$'"'\t'"'*Windows*PSWloader* ]]'
check "and left unmounted" '[ -s "$work/closed" ] && [ -d "$work/probe" ] && [ ! -h "$work/probe" ]'
scan installer; check "its installer is not"                   '[ -z "$out" ]'
scan linux;     check "nor the boot partition of a Linux"      '[ -z "$out" ]'

# Two Linux drives: the second one has the name that the first one asks for.
mkdir -p "$work"/first/{etc,sbin,usr/lib/systemd}; : > "$work/first/usr/lib/systemd/systemd"; : > "$work/first/sbin/init"
echo 'PRETTY_NAME="Ubuntu"' > "$work/first/usr/lib/os-release"; echo 'LABEL=boot /boot/efi vfat' > "$work/first/etc/fstab"
printf '#!/bin/sh\necho x86-64\n' > "$work/hv/hvui"; printf '#!/bin/sh\n[ ! -e "$3" ] || ! grep -q LABEL=boot "$3" || cat %s/twins\n' "$work" > "$work/hv/twins"; chmod +x "$work"/hv/{hvui,twins}
sed -i 's/echo vfat/echo ext4/' "$work/bin/blkid"
echo "sdb sdc" > "$work/twins"
scan first; check "a drive with twins is not offered to start" '[[ "$out" == twin$'"'\t'"'/dev/first*Ubuntu*"sdb, sdc:"* ]]'
: > "$work/twins"
scan first; check "without them it is" '[[ "$out" == ok$'"'\t'"'/dev/first*Ubuntu* ]]'
check "a system without a PS5 kernel does not offer it" '[[ "$out" == *$'"'\t'"'- ]]'
mkdir -p "$work"/first/boot "$work"/first/usr/lib/modules/{7.1.7,7.3.3,7.10.1,6.8.0-45-generic}
for v in 7.1.7 7.3.3 6.8.0-45-generic; do echo x > "$work/first/boot/vmlinuz-$v"; echo x > "$work/first/boot/initrd.img-$v"; echo kernel/fs/ext4.ko > "$work/first/usr/lib/modules/$v/modules.builtin"; done
scan first; check "nor one with a PC kernel" '[[ "$out" == *$'"'\t'"'- ]]'
for v in 7.1.7 7.3.3; do echo kernel/drivers/ps5/fan.ko >> "$work/first/usr/lib/modules/$v/modules.builtin"; done
scan first; check "with PS5 kernels, the newest is offered" '[[ "$out" == ok*$'"'\t'"'7.3.3 ]]'
for v in 7.10.1; do echo x > "$work/first/boot/vmlinuz-$v"; echo x > "$work/first/boot/initrd.img-$v"; echo kernel/drivers/ps5/fan.ko > "$work/first/usr/lib/modules/$v/modules.builtin"; done
scan first; check "7.10 is newer than 7.3" '[[ "$out" == *$'"'\t'"'7.10.1 ]]'
check "drives are only read" '[ ! -e "$work/written" ]'
exit $failed
