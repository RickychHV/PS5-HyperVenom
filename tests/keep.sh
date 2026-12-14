#!/bin/bash
# hypervenom.keep-kernel=1 on the PS5 kernel in a virtual PC (QEMU). Seven runs of a system
# that makes a mess, one after the other on the same kernel: one restarts, five power off and
# in the last one the drive is pulled out. Each run must find the host tidy, and nothing may hang.
# usage: keep.sh IMAGE KERNEL      (needs qemu-system-x86, gcc, apparmor)
set -euo pipefail
image=$(realpath "$1") kernel=$(realpath "$2")
work=$(mktemp -d "${TMPDIR:-/tmp}/hv-keep.XXXXXX"); trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/add/{stub,hypervenom} "$work"/guest/{sbin,bin,etc,proc,sys,dev,run,tmp,sec,usr/bin,usr/lib/modules,usr/local,var/log}
top=$(cd "$(dirname "$0")/.." && pwd)
(cd "$top/ui" && gcc -std=gnu11 -O2 -static -s -o "$work/add/hypervenom/hvui.real" hvui.c)
printf '#include <stdio.h>\n#include <sys/io.h>\nint main(void){iopl(3);int c;while((c=getchar())!=EOF)outb(c,0xe9);return 0;}' | gcc -x c -O2 -static -o "$work/add/stub/out" -
echo 'profile dirty /usr/bin/dirty { /etc/** r, profile child { /tmp r, } }' > "$work/p"
/usr/sbin/apparmor_parser -K -S "$work/p" > "$work/guest/etc/profile.bin"
cat > "$work/guest.c" <<'C'
#include <arpa/inet.h>
#include <fcntl.h>
#include <net/if.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/io.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/swap.h>
#include <unistd.h>
static void say(const char *s) { while (*s) outb(*s++, 0xe9); }
static void put(const char *p, const char *t) { FILE *f = fopen(p, "w"); if (f) { fputs(t, f); fclose(f); } }
static int count(const char *p, const char *w) { char l[512]; int n = 0; FILE *f = fopen(p, "r"); if (!f) return -1; while (fgets(l, sizeof l, f)) n += !!strstr(l, w); fclose(f); return n; }
int main(void) {
    iopl(3); char b[300];
    FILE *f = fopen("/runs", "a"); if (f) { fputc('x', f); fclose(f); }
    sync(); struct stat st; stat("/runs", &st); int run = st.st_size, s = socket(AF_INET, SOCK_DGRAM, 0);
    mount("securityfs", "/sec", "securityfs", 0, 0);
    struct ifreq r = {0}; strcpy(r.ifr_name, "lo"); struct if_nameindex *i = if_nameindex();
    for (; i && i->if_name; i++) if (strcmp(i->if_name, "lo")) strcpy(r.ifr_name, i->if_name);
    int addr = !ioctl(s, SIOCGIFADDR, &r);
    snprintf(b, sizeof b, "T run %d found: swaps %d, rules %d, address %d, oldname %d, card %s\n", run, count("/proc/swaps", "zram"),
        count("/sec/apparmor/profiles", "dirty"), addr, !lstat("/dev/oldname", &st), r.ifr_name); say(b);
    // The mess.
    int d = open("/etc/profile.bin", O_RDONLY), o = open("/sec/apparmor/.replace", O_WRONLY); static char p[1 << 20]; ssize_t n = read(d, p, sizeof p); int loaded = write(o, p, n) == n;
    struct sockaddr_in *a = (void *)&r.ifr_addr; a->sin_family = AF_INET; a->sin_addr.s_addr = inet_addr("10.1.2.3"); int set = !ioctl(s, SIOCSIFADDR, &r);
    put("/sys/block/zram0/reset", "1"); put("/sys/block/zram0/disksize", "16M");
    static char page[4096]; *(int *)(page + 1024) = 1; *(int *)(page + 1028) = 4095; memcpy(page + 4086, "SWAPSPACE2", 10);
    d = open("/dev/zram0", O_WRONLY); if (d >= 0) { if (write(d, page, 4096)) {} fsync(d); close(d); } int sw = !swapon("/dev/zram0", 0);
    if (symlink("sdz", "/dev/oldname")) {}
    snprintf(b, sizeof b, "T run %d mess: swap %d, rules %d, address %d\n", run, sw, loaded, set); say(b);
    if (run == 7) for (;;) { put("/busy", "x"); sync(); usleep(200000); }
    sleep(run == 1 ? 25 : 5); sync(); reboot(run == 1 ? RB_AUTOBOOT : RB_POWER_OFF); for (;;) pause();
}
C
gcc -O2 -static -o "$work/guest/sbin/init" "$work/guest.c"
printf '#include <unistd.h>\nint main(int c,char**v){return execv(v[c-1],v+c-1);}' | gcc -x c -O2 -static -o "$work/guest/usr/bin/env" -
printf 'PRETTY_NAME="Test Linux"\nID=test\n' > "$work/guest/etc/os-release"
truncate -s 64M "$work/drive"; /usr/sbin/mkfs.ext4 -q -L PRUEBA -d "$work/guest" "$work/drive"
cat > "$work/add/hypervenom/hvui" <<'U'
#!/bin/sh
case $1 in --swapoff) exec /hypervenom/hvui.real --swapoff ;; --reset-console|--free) exit 0 ;; --watch-pads) exec sleep 1000 ;; --poweroff) echo o > /proc/sysrq-trigger; sleep 9 ;; esac
n=$(cat /menus 2>/dev/null); n=${n:-0}; echo $((n + 1)) > /menus
[ "$n" != 0 ] || { while [ ! -e /run/hypervenom/hardware-done ]; do sleep 1; done; modprobe zram; sleep 3; }
{
    echo "T menu $n at $(cut -d' ' -f1 /proc/uptime) s: boot $(cut -c1-8 /proc/sys/kernel/random/boot_id), $(awk '/^MemAvailable/ { print $2 }' /proc/meminfo) kB free, $(ls /proc | grep -c '^[0-9]') processes, fan $(cat /fan/pwm1_enable)"
    [ "$n" != 6 ] || { cat /run/hypervenom/log; dmesg | grep -E 'BUG:|Oops|blocked for more than|Call Trace|soft lockup' | sed 's/^/KERNEL /'; echo "T end"; }
} | /stub/out
echo 1 > /fan/pwm1_enable # as if the next system took the fan
if [ "$n" -ge 6 ]; then echo poweroff; else
    for _ in 1 2 3 4 5 6 7 8 9 10; do d=$(blkid -L PRUEBA) && break; sleep 1; done; echo "cartridge $d"; fi > /run/hypervenom/action
U
printf '#!/bin/sh\ncd /run/hypervenom; : > thermal-ok; echo 45 > temperature\n' > "$work/add/hypervenom/thermal"
# A virtual PC has no fan: a folder plays that part.
mkdir -p "$work/add/fan"; echo ps5_fan > "$work/add/fan/name"; echo 2 > "$work/add/fan/pwm1_enable"
sed 's|"${HV_HWMON:-/sys/class/hwmon}"/\*|/fan|' "$top/initramfs/lib/keep" > "$work/add/hypervenom/keep"; grep -q 'in /fan;' "$work/add/hypervenom/keep"
chmod 755 "$work/add/hypervenom/"{thermal,hvui,hvui.real,keep}
cp "$image" "$work/initrd"; truncate -s $(( ($(stat -c %s "$image") + 3) / 4 * 4 )) "$work/initrd"
(cd "$work/add" && find . | cpio --quiet -o -H newc -R 0:0 | gzip -1) >> "$work/initrd"
python3 - "$work" <<'P' &
import pathlib, socket, sys, time
work = pathlib.Path(sys.argv[1])
for _ in range(3600):
    if (work / "out").exists() and b"run 7 mess" in (work / "out").read_bytes(): break
    time.sleep(.1)
time.sleep(1)
s = socket.socket(socket.AF_UNIX); s.connect(str(work / "mon")); s.send(b"device_del drive\n"); time.sleep(1)
P
skip=$(for i in mp1 spcie_driver ps5_buzzer ps5_fan ps5_cec ps5_gpufreq_driver ps5_led ps5_cpufreq_module; do printf '%s_init,' $i; done)
kvm=(); [ ! -w /dev/kvm ] || kvm=(-enable-kvm -cpu host)
rc=0
timeout "${LIMIT:-360}" qemu-system-x86_64 "${kvm[@]}" -m 3072 -smp 4 -display none -nodefaults -vga std -debugcon "file:$work/out" \
    -kernel "$kernel" -initrd "$work/initrd" -monitor "unix:$work/mon,server,nowait" \
    -append "console=tty0 initcall_blacklist=${skip%,} kho=off retain_initrd hypervenom.lang=es hypervenom.keep-kernel=1 hypervenom.time=$(date +%s)" \
    -netdev user,id=n,restrict=on -device qemu-xhci,id=x -device usb-net,netdev=n \
    -drive "if=none,id=d,format=raw,file=$work/drive" -device usb-storage,drive=d,id=drive || rc=$?
o=$work/out; cat "$o"; failed=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
check "nothing hangs: it ends by itself"               '[ $rc = 0 ] && grep -q "^T end" "$o"'
check "the system runs seven times"                    '[ "$(grep -c "^T run [1-7] found" "$o")" = 7 ]'
check "always on the same kernel"                      '[ "$(grep -c "^T menu" "$o")" = 7 ] && [ "$(sed -n "s/.*: boot \([0-9a-f]*\),.*/\1/p" "$o" | sort -u | wc -l)" = 1 ]'
check "the mess is real"                               '[ "$(grep -c "mess: swap 1, rules 1, address 1" "$o")" = 7 ]'
check "and each run finds the host tidy"               '[ "$(grep -c "found: swaps 0, rules 0, address 0, oldname 0" "$o")" = 7 ]'
check "and the network card, not kept by HyperVenom"     '[ "$(grep -c "^T run . found:.*card [eu]" "$o")" = 7 ]'
check "the fan is automatic at each menu"              '[ "$(grep -c "^T menu.* fan 2" "$o")" = 7 ]'
check "the last one was closed when its drive was lost" 'grep -q "keep: the same kernel goes on" "$o" && grep -q "unplugged" "$o"'
check "memory does not run away (under 60 MB)"         '[ "$(sed -n "s/^T menu [16] .*, \([0-9]*\) kB free.*/\1/p" "$o" | paste -sd- | bc)" -lt 60000 ]'
check "no complaints from the kernel"                  '! grep -q "^KERNEL" "$o"'
exit $failed
