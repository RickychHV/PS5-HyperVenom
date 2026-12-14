#!/bin/bash
# wifi-test must really load the driver of the internal Wi-Fi, although modprobe.d blocks it.
# Real image and PS5 kernel in a virtual PC (QEMU), without the chip: "no card" is expected.
# usage: wifi-load.sh IMAGE KERNEL      (needs qemu-system-x86, gcc)
set -euo pipefail
image=$(realpath "$1") kernel=$(realpath "$2")
work=$(mktemp -d "${TMPDIR:-/tmp}/hv-wifi.XXXXXX"); trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/add/{stub,hypervenom}
printf '#include <stdio.h>\n#include <sys/io.h>\nint main(void){iopl(3);int c;while((c=getchar())!=EOF)outb(c,0xe9);return 0;}' | gcc -x c -O2 -static -o "$work/add/stub/out" -
cat > "$work/add/hypervenom/hvui" <<'U'
#!/bin/sh
case $1 in --swapoff|--reset-console|--free) exit 0 ;; --watch-pads) exec sleep 1000 ;; esac
n=0; while [ "$n" -lt 90 ] && ! grep -qE 'wifi-test: (IT WORKS|no card, try 2|no card\. )' /run/hypervenom/log; do sleep 1; n=$((n + 1)); done
{ cat /run/hypervenom/log; dmesg | grep -iE 'wlan|mlan|moal' | sed 's/^/KERNEL /'; dmesg | grep -E 'BUG:|Oops|Call Trace' | sed 's/^/BAD /'
  ls -d /sys/module/mlan /sys/module/moal 2>/dev/null; [ ! -s /usr/lib/firmware/nxp/pcieuartiw620_combo_v1.bin ] || echo "T firmware"; echo "T end"; } | /stub/out
echo o > /proc/sysrq-trigger; sleep 9
U
printf '#!/bin/sh\ncd /run/hypervenom; : > thermal-ok; echo 45 > temperature\n' > "$work/add/hypervenom/thermal"
chmod 755 "$work/add/hypervenom/"{hvui,thermal}
cp "$image" "$work/initrd"; truncate -s $(( ($(stat -c %s "$image") + 3) / 4 * 4 )) "$work/initrd"
(cd "$work/add" && find . | cpio --quiet -o -H newc -R 0:0 | gzip -1) >> "$work/initrd"
skip=$(for i in mp1 spcie_driver ps5_buzzer ps5_fan ps5_cec ps5_gpufreq_driver ps5_led ps5_cpufreq_module; do printf '%s_init,' $i; done)
kvm=(); [ ! -w /dev/kvm ] || kvm=(-enable-kvm -cpu host)
timeout "${LIMIT:-240}" qemu-system-x86_64 "${kvm[@]}" -m 3072 -smp 4 -display none -nodefaults -vga std -debugcon "file:$work/out" \
    -kernel "$kernel" -initrd "$work/initrd" \
    -append "console=tty0 initcall_blacklist=${skip%,} kho=off retain_initrd hypervenom.lang=es hypervenom.keep-kernel=1 hypervenom.wifi-test=1 hypervenom.time=$(date +%s)" || true
o=$work/out; cat "$o"; failed=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
check "it ends by itself"                  'grep -q "^T end" "$o"'
check "both parts of the driver are in"    'grep -q "^/sys/module/mlan" "$o" && grep -q "^/sys/module/moal" "$o"'
check "the kernel saw the driver start"    'grep -q "^KERNEL.*Driver loaded successfully" "$o"'
check "the firmware is where it looks"     'grep -q "^T firmware" "$o"'
check "without the chip it says no card"   'grep -q "wifi-test: no card, try 2, driver loaded" "$o"'
check "no complaints from the kernel"      '! grep -q "^BAD" "$o"'
exit $failed
