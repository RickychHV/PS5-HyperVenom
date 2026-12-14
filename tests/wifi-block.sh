#!/bin/bash
# The block of the internal Wi-Fi must win over the settings of each system. Loads nothing.
# usage: tests/wifi-block.sh [ROOT...]   (default: this system)
set -uo pipefail
top=$(cd "$(dirname "$0")/.." && pwd); bad=0; [ $# -gt 0 ] || set -- /
for r in "$@"; do
    d=$(mktemp -d)
    for m in usr/lib lib etc run; do cp "$r/$m/modprobe.d/"*.conf "$d/" 2>/dev/null; done
    rm -f "$d"/*no-internal-wifi.conf
    before=$(modprobe -C "$d" -n -v moal 2>&1 | grep -c insmod)
    cp "$top/initramfs/lib/no-internal-wifi.conf" "$d/00-hypervenom-no-internal-wifi.conf"
    for w in moal mlan pci:v00001B4Bd00002B56sv00000000sd00000000bc02sc00i00; do
        if modprobe -C "$d" -n -v "$w" 2>&1 | grep -q insmod; then echo "FAIL $r: $w would load"; bad=1; else echo "ok   $r: $w stays out"; fi
    done
    modprobe -C "$d" -n -v aic8800_fdrv 2>&1 | grep -qiE 'fatal|error|/bin/true' && { echo "FAIL $r: the USB Wi-Fi is affected"; bad=1; } || echo "ok   $r: the USB Wi-Fi is not affected (insmod lines before the block: $before)"
    rm -rf "$d"
done
exit $bad
