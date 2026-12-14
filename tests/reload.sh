#!/bin/bash
# Boots the real image on the PS5 kernel in a virtual PC (QEMU). Two systems that
# make a mess run one after the other; the drive of the second one is pulled out
# while it runs. After each one a new, clean kernel must start from RAM.
# usage: reload.sh IMAGE KERNEL      (needs qemu-system-x86, gcc, busybox of the image)
set -euo pipefail
image=$(realpath "$1") kernel=$(realpath "$2")
work=$(mktemp -d "${TMPDIR:-/tmp}/hv-reload.XXXXXX"); trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/add/{stub,hypervenom} "$work"/guest/{sbin,bin,etc,proc,sys,dev,run,tmp,usr/lib/modules,usr/local,var/log}
# Writes to the debug port of QEMU: this kernel has no serial port.
printf '#include <stdio.h>\n#include <sys/io.h>\nint main(void){iopl(3);int c;while((c=getchar())!=EOF)outb(c,0xe9);return 0;}' | gcc -x c -O2 -static -o "$work/add/stub/out" -
cp "$work/add/stub/out" "$work/guest/bin/out"
# The small guest: changes settings of the kernel and leaves things in /dev.
cat > "$work/guest.c" <<'C'
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <sys/io.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
static void say(const char *s) { while (*s) outb(*s++, 0xe9); }
int main(void) {
    iopl(3);
    FILE *f = fopen("/proc/sys/vm/swappiness", "w"); if (f) { fputs("7\n", f); fclose(f); }
    mknod("/dev/leftover", S_IFCHR | 0666, 1 << 8 | 3); if (symlink("sdz", "/dev/oldname")) {}
    f = fopen("/runs", "a"); if (f) { fputc('x', f); fclose(f); }
    sync(); struct stat st; stat("/runs", &st);
    say(st.st_size == 1 ? "T guest 1 running\n" : "T guest 2 running\n");
    if (st.st_size > 1) for (;;) { f = fopen("/busy", "w"); if (f) { fputs("x", f); fclose(f); } sync(); usleep(200000); }
    sleep(25); sync(); reboot(RB_AUTOBOOT); for (;;) pause();
}
C
gcc -O2 -static -o "$work/guest/sbin/init" "$work/guest.c" 2>/dev/null
mkdir -p "$work/guest/usr/bin" # the manager starts it with "env -i TERM=linux /sbin/init"
printf '#include <unistd.h>\nint main(int c,char**v){return execv(v[c-1],v+c-1);}' | gcc -x c -O2 -static -o "$work/guest/usr/bin/env" -
printf 'PRETTY_NAME="Test Linux"\nID=test\n' > "$work/guest/etc/os-release"
truncate -s 64M "$work/drive"; /usr/sbin/mkfs.ext4 -q -L PRUEBA -d "$work/guest" "$work/drive"
uuid=$(/usr/sbin/blkid -s UUID -o value "$work/drive")
# What the user "chooses" in each kernel.
cat > "$work/add/hypervenom/hvui" <<'U'
#!/bin/sh
case $1 in --reset-console|--free) exit 0 ;; --watch-pads) exec sleep 1000 ;; --poweroff) echo o > /proc/sysrq-trigger; sleep 9 ;; esac
n=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^hypervenom\.reload=//p'); n=${n:-0}
{
    echo "T menu $n at $(cut -d' ' -f1 /proc/uptime) s: boot $(cut -c1-8 /proc/sys/kernel/random/boot_id), swappiness $(cat /proc/sys/vm/swappiness), leftovers [$(ls /dev | grep -E 'leftover|oldname' | tr '\n' ' ')]"
    echo "T menu $n options: $*"
    echo "T menu $n zone $(cat /run/hypervenom/timezone-chosen 2>/dev/null), language $(. /hypervenom/lang; echo $lang), quirks $(cat /sys/module/usb_storage/parameters/quirks), year $(date +%Y)"
    echo "T menu $n says: $(cat /run/hypervenom/message 2>/dev/null)"
    echo "T menu $n memory: $(grep -E 'MemTotal|MemAvailable' /proc/meminfo | tr -s ' \n' ' ')"
    [ "$n" != 2 ] || cat /run/hypervenom/log
} | /stub/out
rm -f /run/hypervenom/message
if [ "$n" = 0 ]; then echo America/Mexico_City | tee /run/hypervenom/timezone > /run/hypervenom/timezone-chosen; echo fr > /run/hypervenom/language; /hypervenom/uas-off 0bda:9210; fi
if [ "$n" -ge 2 ]; then echo poweroff; else
    for _ in 1 2 3 4 5 6 7 8 9 10; do d=$(blkid -L PRUEBA) && break; sleep 1; done; echo "cartridge $d"; fi > /run/hypervenom/action
U
# A virtual PC has no sensors, and without them nothing starts (see thermal.sh).
printf '#!/bin/sh\ncd /run/hypervenom; : > thermal-ok; echo 45 > temperature\n' > "$work/add/hypervenom/thermal"
chmod 755 "$work/add/hypervenom/thermal" "$work/add/hypervenom/hvui" "$work/guest/sbin/init"
cp "$image" "$work/initrd"; truncate -s $(( ($(stat -c %s "$image") + 3) / 4 * 4 )) "$work/initrd"
(cd "$work/add" && find . | cpio --quiet -o -H newc -R 0:0 | gzip -1) >> "$work/initrd"
# Pulls the drive out when the second guest runs.
python3 - "$work" <<'P' &
import pathlib, socket, sys, time
work = pathlib.Path(sys.argv[1])
for _ in range(3000):
    if (work / "out").exists() and b"guest 2 running" in (work / "out").read_bytes(): break
    time.sleep(.1)
time.sleep(1)
s = socket.socket(socket.AF_UNIX); s.connect(str(work / "mon")); s.send(b"device_del drive\n"); time.sleep(1)
P
skip=$(for i in mp1 spcie_driver ps5_buzzer ps5_fan ps5_cec ps5_gpufreq_driver ps5_led ps5_cpufreq_module; do printf '%s_init,' $i; done)
kvm=(); [ ! -w /dev/kvm ] || kvm=(-enable-kvm -cpu host)
timeout "${LIMIT:-240}" qemu-system-x86_64 "${kvm[@]}" -m 3072 -smp 4 -display none -nodefaults -vga std -debugcon "file:$work/out" \
    -kernel "$kernel" -initrd "$work/initrd" -monitor "unix:$work/mon,server,nowait" \
    -append "console=tty0 initcall_blacklist=${skip%,} kho=off retain_initrd hypervenom.lang=es hypervenom.autostart=15 hypervenom.autostart-uuid=1234 hypervenom.time=$(date +%s)" \
    -device qemu-xhci -drive "if=none,id=d,format=raw,file=$work/drive" -device usb-storage,drive=d,id=drive || echo "qemu: $?"
o=$work/out; cat "$o"; failed=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
check "a system runs and a new kernel starts after it"  'grep -q "guest 1 running" "$o" && grep -q "^T menu 1 " "$o"'
check "also when its drive is pulled out"               'grep -q "guest 2 running" "$o" && grep -q "^T menu 2 " "$o"'
check "each menu has a kernel of its own"               '[ "$(sed -n "s/.*: boot \([0-9a-f]*\),.*/\1/p" "$o" | sort -u | wc -l)" = 3 ]'
check "and it is clean"                                 '[ "$(grep -c "swappiness 60, leftovers \[\]" "$o")" = 3 ]'
check "the first automatic start does not come back"    '[ "$(grep -c "options:.*--autostart 15" "$o")" = 1 ] && grep -q "^T menu 0 options:.*--autostart 15" "$o"'
check "\"restart\" opens the same system again"           'grep -q "^T menu 1 options:.*--autostart 5 --autostart-uuid $uuid" "$o" && ! grep -q "^T menu 2 options:.*autostart" "$o"'
check "the choices of the user stay"                    '[ "$(grep -c "zone America/Mexico_City, language fr, quirks 0bda:9210:u, year 20[2-9]" "$o")" = 2 ]'
check "and the message of the last system"              'grep -q "^T menu 2 says: Le disque a été débranché" "$o"'
exit $failed
