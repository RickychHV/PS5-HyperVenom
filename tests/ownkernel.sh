#!/bin/bash
# Checks how a system is started with its own kernel: folders instead of drives, and
# a kexec that only writes down what it was asked.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{bin,hv,state} "$work"/root/{boot,etc,usr/lib/modules/7.3.3} "$work/efi" "$work"/sys/{devices/sdz/sdz1,devices/sdz/sdz2,class/block}
for p in 1 2; do echo $p > "$work/sys/devices/sdz/sdz$p/partition"; ln -s "$work/sys/devices/sdz/sdz$p" "$work/sys/class/block/sdz$p"; done
echo KERNEL > "$work/root/boot/vmlinuz-7.3.3"; echo INITRD > "$work/root/boot/initrd.img-7.3.3"
echo kernel/drivers/ps5/fan.ko > "$work/root/usr/lib/modules/7.3.3/modules.builtin"
cp "$top"/initramfs/lib/{ownkernel,kernel-of,lang} "$work/hv/"; sed -i 's/^case .lang.*/lang=en/' "$work/hv/lang"
sed -i "s,^HV=/hypervenom,HV=$work/hv,; s,\bu*mount \(-\|\"\),$work/bin/&," "$work/hv/ownkernel"
printf '#!/bin/sh\necho "$*" >> %s/log\n' "$work" > "$work/hv/log"; printf '#!/bin/sh\n' | tee "$work/hv/light" "$work/hv/hvui" > "$work/bin/e2fsck"
printf '#!/bin/sh\ncat %s/twins 2>/dev/null\n' "$work" > "$work/hv/twins"
cat > "$work/hv/kexec" <<U
#!/bin/sh
for a; do echo "\$a"; done >> $work/asked
[ "\$1" != -l ] || cat "\$2" "\${3#--initrd=}" >> $work/loaded
exit \${KEXEC:-0}
U
cat > "$work/bin/mount" <<U
#!/bin/sh
case "\$*" in *"ro,"*) ;; *) echo "\$*" >> $work/written ;; esac
for dir; do :; done; rmdir "\$dir"
case "\$*" in */dev/sdz1*) ln -s $work/root "\$dir" ;; *) ln -s $work/efi "\$dir" ;; esac
U
printf '#!/bin/sh\n[ -h "$1" ] || exit 1; rm "$1"; mkdir "$1"\n' > "$work/bin/umount"
cat > "$work/bin/blkid" <<U
#!/bin/sh
case "\$*" in *"TYPE"*sdz1) echo ext4 ;; *TYPE*) echo vfat ;; *LABEL*) echo ubuntu2404 ;; *" UUID"*) echo aaaa-bbbb ;; esac
U
chmod +x "$work"/{bin,hv}/*
echo "root=LABEL=other quiet amdgpu.x=1 hypervenom.log=USB kho=off ps5_rtc.write=0" > "$work/cmdline"
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; cat "$work/asked" "$work/state/message"; failed=1; fi; }
run() { rm -f "$work"/{asked,loaded}; PATH=$work/bin:$PATH HV_STATE=$work/state HV_SYS=$work/sys HV_CMDLINE=$work/cmdline sh "$work/hv/ownkernel" /dev/sdz1 >/dev/null; }
options() { sed -n 's/^--command-line=//p' "$work/asked"; }

printf 'root=LABEL=ubuntu2404 rw rootwait amdgpu.y=2\r\n' > "$work/efi/cmdline.txt"; run
check "its kernel and initramfs are the ones loaded" '[ "$(cat "$work/loaded")" = "KERNEL
INITRD" ] && grep -qx -- -e "$work/asked"'
check "with the options of its own drive" '[ "$(options)" = "root=LABEL=ubuntu2404 rw rootwait amdgpu.y=2 ps5_rtc.write=0" ]'
check "the drive is closed before the jump, and only read" '[ ! -h "$work/state/own-mnt" ] && [ ! -e "$work/written" ]'
check "a jump that fails is explained" 'grep -q "jump.*failed" "$work/state/message" && [ ! -e "$work/state/own-files" ]'
for root in LABEL=another /dev/sda1; do echo "root=$root rw" > "$work/efi/cmdline.txt"; run
    check "a root that is not this drive is corrected ($root)" '[ "$(options)" = "root=UUID=aaaa-bbbb rw rootwait ps5_rtc.write=0" ]'; done
rm "$work/efi/cmdline.txt"; run
check "without options, the ones for the screen are kept" '[ "$(options)" = "root=UUID=aaaa-bbbb quiet amdgpu.x=1 ps5_rtc.write=0 rootwait" ]'
KEXEC=1 run; check "a kernel that does not load is not started" '! grep -qx -- -e "$work/asked" && grep -q "could not be loaded" "$work/state/message"'
echo sdy > "$work/twins"; run; check "nor one with a twin drive" '[ ! -e "$work/asked" ] && grep -q "same names" "$work/state/message"'; rm "$work/twins"
echo kernel/fs/ext4.ko > "$work/root/usr/lib/modules/7.3.3/modules.builtin"; run
check "nor one without PS5 support" '[ ! -e "$work/asked" ] && grep -q "no PS5 kernel" "$work/state/message"'
exit $failed
