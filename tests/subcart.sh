#!/bin/bash
# Several systems as files on one drive (subcart), on the real image and the PS5
# kernel in a virtual PC: restart, drive pulled out, drive full, copies and damage.
# usage: subcart.sh IMAGE KERNEL      (needs qemu-system-x86, gcc and 5 GB free)
set -euo pipefail
image=$(realpath "$1") kernel=$(realpath "$2")
work=$(mktemp -d "${TMPDIR:-/tmp}/hv-subcart.XXXXXX"); trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/add/{stub,hypervenom} "$work"/guest/{sbin,bin,etc,proc,sys,dev,run,tmp,usr/{bin,lib/modules,local},var/log} "$work/drive/cartuchos"
printf '#include <stdio.h>\n#include <sys/io.h>\nint main(void){iopl(3);int c;while((c=getchar())!=EOF)outb(c,0xe9);return 0;}' | gcc -x c -O2 -static -o "$work/add/stub/out" -
cat > "$work/guest.c" <<'C'
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/io.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <unistd.h>
static volatile int stop;
static void asked(int s) { stop = s; }
static void say(const char *s) { while (*s) outb(*s++, 0xe9); }
static char chunk[8 << 20], text[600], line[800];
int main(void) {
    iopl(3); signal(38, asked);
    char name[32] = ""; FILE *f = fopen("/name", "r"); if (f) { if (fscanf(f, "%31s", name)) {} fclose(f); }
    f = fopen("/runs", "a"); if (f) { fputc('x', f); fclose(f); }
    sync(); struct stat st; stat("/runs", &st);
    snprintf(line, sizeof line, "T guest %s run %d\n", name, (int)st.st_size); say(line);
    if (!strcmp(name, "uno")) { /* uses 320 MB and deletes them: the drive must get them back */
        memset(chunk, 'u', sizeof chunk);
        int fd = open("/big", O_CREAT | O_WRONLY, 0600);
        for (int i = 0; i < 40; i++) if (write(fd, chunk, sizeof chunk) < 0) say("T guest uno cannot write\n");
        fsync(fd); close(fd); sleep(21); unlink("/big"); sync(); reboot(RB_AUTOBOOT);
    }
    else if (st.st_size == 1) for (;;) { f = fopen("/busy", "w"); if (f) { fputs("x", f); fclose(f); } sync(); usleep(200000); }
    else {
        memset(chunk, 'z', sizeof chunk);
        int fd = open("/big", O_CREAT | O_WRONLY, 0600), bad = 0;
        for (int i = 0; !stop && i < 2000; i++) { if (write(fd, chunk, sizeof chunk) != sizeof chunk || fsync(fd)) { bad = 1; break; } usleep(120000); }
        int in = open("/run/hypervenom-warning", O_RDONLY); if (read(in, text, sizeof text - 1) < 0) {}
        snprintf(line, sizeof line, "T guest dos stopped by %d, errors %d, warned: %s\n", stop, bad, text); say(line);
        close(fd); sync(); reboot(RB_POWER_OFF);
    }
    for (;;) pause();
}
C
gcc -O2 -static -o "$work/guest/sbin/init" "$work/guest.c"
printf '#include <unistd.h>\nint main(int c,char**v){return execv(v[c-1],v+c-1);}' | gcc -x c -O2 -static -o "$work/guest/usr/bin/env" -
d=$work/drive/cartuchos
for n in uno dos; do
    echo $n > "$work/guest/name"; printf 'PRETTY_NAME="Test %s"\nID=test\n' $n > "$work/guest/usr/lib/os-release"
    truncate -s 4G "$d/Sistema $n.img"; /usr/sbin/mkfs.ext4 -q -m 0 -d "$work/guest" "$d/Sistema $n.img"
done
uno=$(/usr/sbin/blkid -s UUID -o value "$d/Sistema uno.img") dos=$(/usr/sbin/blkid -s UUID -o value "$d/Sistema dos.img")
truncate -s 20M "$d/repetido a.img"; /usr/sbin/mkfs.ext4 -q "$d/repetido a.img"; cp "$d/repetido a.img" "$d/repetido b.img"
truncate -s 20M "$d/vacio.img"; /usr/sbin/mkfs.ext4 -q "$d/vacio.img"
head -c 3000000 /dev/urandom > "$d/roto.img"; ln -s /etc/passwd "$d/enlace.img"; echo hola > "$d/notas.txt"
truncate -s 3G "$work/disk"; /usr/sbin/mkfs.ext4 -q -m 0 -d "$work/drive" "$work/disk"; rm -rf "$work/drive"
cat > "$work/add/hypervenom/hvui" <<'U'
#!/bin/sh
case $1 in --reset-console|--free) exit 0 ;; --machine) echo x86-64; exit 0 ;; --watch-pads) exec sleep 1000 ;; --poweroff) echo o > /proc/sysrq-trigger; sleep 9 ;; esac
k=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^hypervenom\.reload=//p'); k=${k:-0}
n=0; [ ! -e /menus ] || n=$(cat /menus); n=$((n + 1)); echo $n > /menus
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do sh /hypervenom/scan > /rows; grep -q Sistema /rows && break; sleep 1; done
pick() { echo "cartridge $(grep "Sistema $1" /rows | cut -f2)"; }
{
    echo "T menu $k.$n options: $*"; sed "s/^/T row $k.$n /" /rows
    echo "T menu $k.$n says: $(cat /run/hypervenom/message 2>/dev/null)"
    echo "T menu $k.$n left: loops $(cat /sys/block/loop*/loop/backing_file 2>/dev/null | grep -c cartuchos), mounts $(grep -cE 'carrier|probe' /proc/mounts)"
    sed "s/^/T log $k.$n /" /run/hypervenom/log | grep -E 'subcart|cartridge|reload'
} | /stub/out
rm -f /run/hypervenom/message
case $k.$n in 0.1) pick uno ;; 1.1|2.1) pick dos ;; 3.1) pick uno ;; *) echo poweroff ;; esac > /run/hypervenom/action
U
printf '#!/bin/sh\ncd /run/hypervenom; : > thermal-ok; echo 45 > temperature\n' > "$work/add/hypervenom/thermal"
chmod 755 "$work/add/hypervenom/thermal" "$work/add/hypervenom/hvui"
cp "$image" "$work/initrd"; truncate -s $(( ($(stat -c %s "$image") + 3) / 4 * 4 )) "$work/initrd"
(cd "$work/add" && find . | cpio --quiet -o -H newc -R 0:0 | gzip -1) >> "$work/initrd"
# Pulls the drive out while "dos" writes, and plugs it in again for the next kernel.
python3 - "$work" <<'P' &
import pathlib, socket, sys, time
work = pathlib.Path(sys.argv[1]); out = work / "out"
def wait(text):
    for _ in range(3000):
        if out.exists() and text in out.read_bytes(): return
        time.sleep(.1)
def send(line):
    s = socket.socket(socket.AF_UNIX); s.connect(str(work / "mon")); s.send(line + b"\n"); time.sleep(1); s.close()
wait(b"guest dos run 1"); time.sleep(3); send(b"device_del stick"); time.sleep(8); send(b"device_add usb-storage,drive=d,id=stick2")
P
skip=$(for i in mp1 spcie_driver ps5_buzzer ps5_fan ps5_cec ps5_gpufreq_driver ps5_led ps5_cpufreq_module; do printf '%s_init,' $i; done)
kvm=(); [ ! -w /dev/kvm ] || kvm=(-enable-kvm -cpu host)
timeout "${LIMIT:-420}" qemu-system-x86_64 "${kvm[@]}" -m 3072 -smp 4 -display none -nodefaults -vga std -debugcon "file:$work/out" \
    -kernel "$kernel" -initrd "$work/initrd" -monitor "unix:$work/mon,server,nowait" \
    -append "console=tty0 initcall_blacklist=${skip%,} kho=off retain_initrd hypervenom.lang=es hypervenom.time=$(date +%s)" \
    -device qemu-xhci -blockdev "driver=raw,node-name=d,file.driver=file,file.filename=$work/disk" -device usb-storage,drive=d,id=stick || echo "qemu: $?"
o=$work/out; cat "$o"; failed=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
check "both systems of the drive are offered"         '[ "$(grep -c "^T row 0.1 sub	.*Sistema" "$o")" = 2 ]'
check "with their names"                              'grep -q "^T row 0.1 sub	.*Sistema uno	Test uno  ·  ocupa 0.* GB" "$o"'
check "copies, empty and damaged files are refused"   '[ "$(grep -c "^T row 0.1 subno" "$o")" = 4 ] && [ "$(grep -c "^T row 0.1 subno.*copia exacta" "$o")" = 2 ]'
check "and the drive has a card of its own"             '[ "$(grep -c "^T row 0.1 box	.*2 sistemas" "$o")" = 1 ]'
check "links and other files are ignored"             '! grep -q "^T row.*\(enlace\|notas\)" "$o"'
check "a subcartridge runs"                           'grep -q "^T guest uno run 1" "$o"'
check "its restart opens the same one"                'grep -q "^T menu 1.1 options:.*--autostart-uuid $uno" "$o"'
used=$(/usr/sbin/debugfs -R "stat \"/cartuchos/Sistema uno.img\"" "$work/disk" 2>/dev/null | sed -n 's/.*Blockcount: \([0-9]*\).*/\1/p')
echo "uno takes $((${used:-9999999} / 2048)) MB in the drive after using 320 MB more and deleting them"
check "a closed system gives its free space back"     '[ "${used:-9999999}" -lt $((200 * 2048)) ]'
check "the other one runs, on a new kernel"           'grep -q "^T guest dos run 1" "$o" && grep -q "^T menu 2.1 says: Se desconectó" "$o"'
check "and again after its drive was pulled out"      'grep -q "^T guest dos run 2" "$o"'
check "a full drive warns and closes it, no errors"   'grep -q "^T guest dos stopped by 38, errors 0, warned: El disco se llenó" "$o"'
check "with a full drive nothing starts"              'grep -q "^T menu 3.2 says: El disco está casi lleno" "$o" && [ "$(grep -c "^T guest uno" "$o")" = 1 ]'
check "nothing stays open in the menus"               '[ "$(grep -c "left: loops 0, mounts 0" "$o")" = "$(grep -c "left:" "$o")" ]'
check "the drive ends healthy"                        '/usr/sbin/e2fsck -fn "$work/disk" >/dev/null 2>&1'
for n in uno dos; do
    /usr/sbin/debugfs -R "dump \"/cartuchos/Sistema $n.img\" $work/$n.img" "$work/disk" 2>/dev/null
    check "and so does the system $n"                 '/usr/sbin/e2fsck -fn "$work/$n.img" >/dev/null 2>&1'; rm -f "$work/$n.img"
done
exit $failed
