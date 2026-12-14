#!/bin/bash
# Is this PS5 Linux ready to build and try HyperVenom? Only reads, changes nothing.
# usage: host/check.sh [KERNEL_VERSION]        (default: the running kernel)
set -uo pipefail
export LC_ALL=C PATH=$PATH:/usr/sbin:/sbin
R=${HV_ROOT:-} # only for the tests
v=${1:-$(uname -r)} bad=0 warn=0
ok()   { echo "ok    $*"; }
no()   { echo "FAIL  $*"; bad=$((bad + 1)); }
note() { echo "note  $*"; warn=$((warn + 1)); }

model=$(cat "$R/sys/class/dmi/id/product_name" 2>/dev/null)
if [ "$model" = "PlayStation 5" ]; then ok "console: $model"
else no "this is not a PS5 running Linux (product name: ${model:-none})"; fi
if [ "$v" = 7.3.3 ]; then ok "kernel $v, the one HyperVenom was tested with"
else note "kernel $v: only 7.3.3 has been tested"; fi

fan=
for h in "$R"/sys/class/hwmon/*; do
    case $(cat "$h/name" 2>/dev/null) in
        ps5_fan) fan=1 ;;
        k10temp) t=$(($(cat "$h/temp1_input" 2>/dev/null || echo 0) / 1000))
            if [ "$t" -lt 75 ]; then ok "temperature: $t C"
            else note "temperature: $t C, let the console cool down first"; fi ;;
    esac
done
if [ -n "$fan" ]; then ok "the kernel controls the fan"
else no "no ps5_fan sensor: the kernel does not control the fan. DO NOT CONTINUE"; fi

if [ -e "$R/sys/kernel/kexec_loaded" ]; then ok "the kernel has kexec"; else no "the kernel has no kexec"; fi
[ "$(cat "$R/proc/sys/kernel/kexec_load_disabled" 2>/dev/null || echo 0)" = 0 ] || no "kexec is disabled (kernel.kexec_load_disabled)"
if [ -e "$R/proc/self/ns/pid" ]; then ok "PID namespaces"; else no "the kernel has no PID namespaces"; fi
if grep -qw cgroup2 "$R/proc/filesystems"; then ok "cgroup v2"; else no "the kernel has no cgroup v2"; fi

for f in "boot/vmlinuz-$v" "boot/initrd.img-$v" "usr/lib/modules/$v/modules.dep"; do
    if [ -e "$R/$f" ]; then ok "/$f"; else no "missing /$f"; fi
done
if [ -s "$R/boot/efi/cmdline.txt" ] || [ -s "$R/boot/cmdline.txt" ]; then ok "boot options: cmdline.txt"
else note "cannot read cmdline.txt in /boot/efi (try with sudo): without it, the options of the running kernel are used"; fi

missing=
while read -r command package; do
    command -v "$command" >/dev/null || missing="$missing $package"
done <<'L'
gcc gcc
cpio cpio
file file
unmkinitramfs initramfs-tools-core
mksquashfs squashfs-tools
depmod kmod
kexec kexec-tools
python3 python3
L
if [ -z "$missing" ]; then ok "programs needed to build"; else no "install first: sudo apt install$missing"; fi

fs=$(findmnt -no FSTYPE /)
if [ "$fs" = ext4 ]; then ok "the system is on ext4"
else no "the system is on ${fs:-an unknown filesystem}: only ext4 can be started from the menu"; fi
free=$(df -Pm /usr/local | awk 'NR == 2 {print $4}')
if [ "${free:-0}" -ge 1024 ]; then ok "free space: $free MB"; else no "free space: ${free:-0} MB, 1024 needed"; fi
twins=$(lsblk -nro UUID 2>/dev/null | grep . | sort | uniq -d)
if [ -z "$twins" ]; then ok "no cloned drives connected"
else note "two connected drives have the same identity: unplug the clone"; fi
[ ! -e "$R/run/hypervenom-cartridge" ] || note "already running on HyperVenom: you can build, but not jump from here"

echo
if [ "$bad" -gt 0 ]; then echo "NOT READY: $bad problem(s), $warn note(s)"; exit 1; fi
echo "READY, with $warn note(s). PS5 Pro: do not continue, see docs/TESTING.md"
