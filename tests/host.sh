#!/bin/bash
# The programs of host/ with a made-up console: start, checks and report. No root needed.
#     tests/host.sh
# With an image it also tries install, undo and uninstall on a copy of /usr/local of its own:
#     sudo tests/host.sh IMAGE
set -uo pipefail
top=$(cd "$(dirname "$0")/.." && pwd) good=0 bad=0
check() { if eval "$2"; then echo "ok   $1"; good=$((good + 1)); else echo "FAIL $1"; bad=$((bad + 1)); fi; }
finish() { echo "$good of $((good + bad))"; [ "$bad" = 0 ]; exit; }

if [ -n "${1:-}" ]; then
    [ "$(id -u)" = 0 ] || { echo "needs root"; exit 2; }
    if [ -z "${OWN:-}" ]; then OWN=1 exec unshare --mount --propagation private bash "$0" "$(realpath "$1")"; fi
    work=$(mktemp -d /var/tmp/hvhost.XXXXXX); trap 'umount /usr/local; find "$work" -delete' EXIT
    # Inside HyperVenom these two files are lent from RAM.
    for f in /usr/local/bin/hypervenom /usr/local/share/applications/hypervenom.desktop; do
        while findmnt --mountpoint "$f" >/dev/null; do umount "$f"; done
    done
    mkdir -p "$work"/{bin,sbin,share,lib}; mount --bind "$work" /usr/local || exit 1
    export HV_INSTALL_NS=1; d=/usr/local/lib/hypervenom image=$1
    bash "$top/host/install.sh" "$1" >/dev/null; check "installs" '[ $? = 0 ] && cmp -s "$image" $d/hypervenom.img'
    v=$(cat $d/kernel-version)
    check "writes down the kernel ($v)" '[ -f "/boot/vmlinuz-$v" ] && [ "$(sha256sum < "/boot/vmlinuz-$v" | cut -d" " -f1)" = "$(cat $d/kernel.sha256)" ]'
    bash "$top/host/install.sh" "$1" >/dev/null; check "keeps the previous image" '[ -f $d/hypervenom.img.previous ]'
    bash "$top/host/install.sh" --undo >/dev/null; check "goes back" '[ $? = 0 ] && [ -f $d/hypervenom.img ] && [ ! -e $d/hypervenom.img.previous ]'
    echo no > "$work/not-an-image"
    bash "$top/host/install.sh" "$work/not-an-image" >/dev/null 2>&1; check "refuses another file, and keeps the image" '[ $? != 0 ] && cmp -s "$image" $d/hypervenom.img'
    echo mine > /usr/local/bin/other
    bash "$top/host/install.sh" --uninstall >/dev/null; check "uninstalls everything, and nothing else" '[ "$(find /usr/local -type f | sort | tr "\n" " ")" = "/usr/local/bin/other /usr/local/not-an-image " ]'
    finish
fi

work=$(mktemp -d); trap 'find "$work" -delete' EXIT
r=$work/root b=$work/bin d=$work/root/usr/local/lib/hypervenom
mkdir -p "$r"/{boot/efi,etc,run,proc/sys/kernel,proc/self/ns,sys/kernel,sys/class/dmi/id,sys/class/hwmon/h0,sys/class/hwmon/h1} "$d" "$b"
mkdir -p "$r/usr/lib/modules/9.9.9"; : > "$r/usr/lib/modules/9.9.9/modules.dep"; : > "$r/boot/initrd.img-9.9.9"
echo image > "$d/hypervenom.img"; (cd "$d" && sha256sum hypervenom.img > SHA256SUMS)
echo kernel > "$r/boot/vmlinuz-9.9.9"; echo 9.9.9 > "$d/kernel-version"; sha256sum < "$r/boot/vmlinuz-9.9.9" | cut -d' ' -f1 > "$d/kernel.sha256"
printf 'root=LABEL=mydisk rw quiet\r\n' > "$r/boot/efi/cmdline.txt"
ln -s /usr/share/zoneinfo/Asia/Tokyo "$r/etc/localtime"
echo 'root=/dev/sdz1 rw kho=off hypervenom.lang=es hypervenom.time=5 retain_initrd' > "$r/proc/cmdline"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$b/$1"; chmod 755 "$b/$1"; }
stub id 'echo 0'
stub kexec 'printf "%s\n" "$@" > '"$work/kexec"
stub systemctl 'echo "$@" > '"$work/jump"
stub findmnt 'case "$*" in *UUID*) echo aaaa-bbbb ;; *FSTYPE*) cat '"$work/fs"' ;; esac'
echo ext4 > "$work/fs"
start() { rm -f "$work/kexec" "$work/jump"; HV_ROOT=$r LC_ALL=en_US.UTF-8 PATH=$b:$PATH sh "$top/host/ps5-hypervenom" "$@" > "$work/out" 2>&1; }
has() { grep -qE -- "$1" "$work/kexec"; }

start --load-only
check "loads without jumping"                    '[ $? = 0 ] && [ -f "$work/kexec" ] && [ ! -e "$work/jump" ]'
check "with the kernel of the image"             'has "^$r/boot/vmlinuz-9.9.9$"'
check "with the options of the loader"           'has "root=LABEL=mydisk rw quiet  ? ?hypervenom" && ! grep -q "$(printf "\r")" "$work/kexec"'
check "the log goes to the disk of this system"  'has "hypervenom.log=UUID=aaaa-bbbb " && ! has ubuntu2404'
check "with its time zone and language"          'has "hypervenom.tz=Asia/Tokyo " && has "hypervenom.lang=en "'
start; check "jumps"                             'grep -qx kexec "$work/jump"'
echo xfs > "$work/fs"; start --load-only; check "no log on other filesystems" '! has "hypervenom.log"'; echo ext4 > "$work/fs"
mv "$r/boot/efi/cmdline.txt" "$work/"; start --load-only
check "without cmdline.txt, the current options" 'has "root=/dev/sdz1 rw +hypervenom.autostart" && [ "$(grep -o kho=off "$work/kexec" | wc -l)" = 1 ] && ! has "hypervenom.time=5 "'
mv "$work/cmdline.txt" "$r/boot/efi/"
echo other > "$r/boot/vmlinuz-9.9.9"; start; check "another build of the kernel: stops" '[ $? != 0 ] && [ ! -e "$work/kexec" ] && grep -q "has changed" "$work/out"'
echo kernel > "$r/boot/vmlinuz-9.9.9"
echo x >> "$d/hypervenom.img"; start; check "a damaged image: stops" '[ $? != 0 ] && [ ! -e "$work/kexec" ]'
: > "$r/run/hypervenom-cartridge"; start; check "inside HyperVenom: stops" '[ $? != 0 ] && [ ! -e "$work/kexec" ]'; rm "$r/run/hypervenom-cartridge"

echo "PlayStation 5" > "$r/sys/class/dmi/id/product_name"; echo ps5_fan > "$r/sys/class/hwmon/h0/name"
echo k10temp > "$r/sys/class/hwmon/h1/name"; echo 50000 > "$r/sys/class/hwmon/h1/temp1_input"
echo 0 > "$r/sys/kernel/kexec_loaded"; : > "$r/proc/self/ns/pid"; echo "nodev cgroup2" > "$r/proc/filesystems"
stub df 'printf "x\nx 1 1 5000 1 /\n"'; stub lsblk ''
for c in gcc cpio file unmkinitramfs mksquashfs depmod python3; do stub $c ''; done
ready() { HV_ROOT=$r PATH=$b:$PATH bash "$top/host/check.sh" 9.9.9 > "$work/out" 2>&1; }
ready; check "a good console is ready"           '[ $? = 0 ] && grep -q "^READY" "$work/out"'
echo nct > "$r/sys/class/hwmon/h0/name"; ready; check "without fan control: not ready" '[ $? = 1 ] && grep -q "DO NOT CONTINUE" "$work/out"'; echo ps5_fan > "$r/sys/class/hwmon/h0/name"
echo PC > "$r/sys/class/dmi/id/product_name"; ready; check "another computer: not ready" '[ $? = 1 ]'

cat > "$work/log" <<'L'
usb 2-1: SerialNumber: ABC123XYZ
usb 2-1: New USB device strings: Mfr=1, Product=2, SerialNumber=3
    link/ether 12:34:56:78:9a:bc brd ff:ff:ff:ff:ff:ff
    inet 192.168.7.31/24 brd 192.168.7.255 scope global enx123456789abc
    inet6 fe80::1234:56ff:fe78:9abc/64 scope link
    inet 127.0.0.1/8 scope host lo
root=UUID=0a1b2c3d-1111-2222-3333-444455556666 hypervenom.tz=Asia/Tokyo hypervenom.message=JBSWY3DP
/dev/sda1 /media/carla/disk ext4
[   12.5] at 18:06:06 Linux 7.3.3 pci 0000:20:00.5 thermal: 53 C ps5_fan
L
PATH=${PATH#"$b":} python3 "$top/host/report.py" "$work/log" > "$work/report" 2>/dev/null
check "the report hides what identifies you"     '! grep -qE "ABC123XYZ|12:34:56|123456789abc|192\.168|fe80|0a1b2c3d|Tokyo|JBSWY|carla" "$work/report"'
check "and keeps what is useful"                 'grep -q "18:06:06 Linux 7.3.3 pci 0000:20:00.5 thermal: 53 C ps5_fan" "$work/report" && grep -q "SerialNumber=3" "$work/report" && grep -q "127.0.0.1/8" "$work/report"'
finish
