#!/bin/bash
# Boots the real RAM manager in an isolated namespace, with no root access, and
# runs a tiny systemd guest in it. The real drives, screen and fan are not used:
# "mount -t ext4" is replaced with a folder and the sensors are fake files.
# usage: manager.sh IMAGE BASE_INITRD
set -euo pipefail
image=$(realpath "$1") base=$(realpath "$2")
top=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/hv-test.XXXXXX")
trap 'chmod -R u+rwX "$work" 2>/dev/null; rm -rf "$work"' EXIT
root=$work/root guest=$work/root/guest

echo "Unpacking the image"
unmkinitramfs "$base" "$work/base"
mkdir "$root"
if [ -d "$work/base/main" ]; then mv "$work/base/main"/* "$root/"; else mv "$work/base"/* "$root/"; fi
skip=$(( ($(stat -Lc %s "$base") + 3) / 4 * 4 ))
tail -c +$((skip + 1)) "$image" | gunzip | (cd "$root" && cpio -idu --quiet)

echo "Building a small guest"
mkdir -p "$guest"/{usr/{bin,lib/{systemd/system,modules},local,lib64},etc,proc,sys,dev,run,tmp,var/log,root}
for d in bin lib lib64; do ln -s usr/$d "$guest/$d"; done; ln -s usr/bin "$guest/sbin"; ln -s bin "$guest/usr/sbin"
programs=$(command -v bash cat ls cp rm sleep systemctl mount umount id touch grep sh head env uname sed)
programs="$programs $(ls /usr/lib/systemd/{systemd,systemd-executor,systemd-shutdown} 2>/dev/null || true)"
for f in $programs; do
    to=$guest/usr/${f#/usr/}; [[ $f == /usr/* ]] || to=$guest/usr$f
    cp -L "$f" "$to"
    ldd "$f" | grep -o '/[^ ]*\.so[^ ]*' | while read -r l; do
        l2=${l#/usr}; mkdir -p "$guest/usr${l2%/*}"; cp -Ln "$l" "$guest/usr$l2" 2>/dev/null || true
    done
done
ln -sf ../lib/systemd/systemd "$guest/usr/bin/init"
for u in multi-user basic sysinit shutdown poweroff reboot umount final sockets timers paths slices local-fs swap \
    local-fs-pre exit halt; do cp -L "/usr/lib/systemd/system/$u.target" "$guest/usr/lib/systemd/system/"; done
for u in poweroff reboot halt exit; do cp -L "/usr/lib/systemd/system/systemd-$u.service" "$guest/usr/lib/systemd/system/"; done
# systemd adds a login prompt to containers with this generator.
mkdir -p "$guest/usr/lib/systemd/system-generators"
cp -L /usr/lib/systemd/system-generators/systemd-getty-generator "$guest/usr/lib/systemd/system-generators/"
for u in getty.target console-getty.service; do cp -L "/usr/lib/systemd/system/$u" "$guest/usr/lib/systemd/system/"; done
printf 'PRETTY_NAME="Test Linux 1.0"\nID=test\n' > "$guest/usr/lib/os-release"
ln -s ../usr/lib/os-release "$guest/etc/os-release"
# It brings two PS5 kernels, to see that the tools of the image find the newest.
mkdir -p "$guest/boot"
for v in 6.9.2 6.10.1; do
    mkdir "$guest/usr/lib/modules/$v"; echo kernel/drivers/ps5/fan.ko > "$guest/usr/lib/modules/$v/modules.builtin"
    echo x | tee "$guest/boot/vmlinuz-$v" > "$guest/boot/initrd.img-$v"
done
: > "$guest/etc/machine-id"
printf 'root:x:0:0::/root:/bin/sh\n' > "$guest/etc/passwd"; printf 'root:x:0:\n' > "$guest/etc/group"
cat > "$guest/usr/lib/systemd/system/default.target" <<'U'
[Unit]
Requires=basic.target multi-user.target try.service
After=basic.target multi-user.target
AllowIsolate=yes
U
cat > "$guest/usr/lib/systemd/system/try.service" <<'U'
[Service]
ExecStart=/bin/bash /try
StandardOutput=file:/out
StandardError=file:/out
U
cat > "$guest/try" <<'U'
runs=$(($(cat /runs 2>/dev/null || echo 0) + 1)); echo $runs > /runs
{ echo "run $runs"
  echo "modules: $(ls /usr/lib/modules/$(uname -r) | head -n 1)"
  echo "wifi: $(ls /run/modprobe.d)"
  echo "extra login: $(ls /run/systemd/generator/getty.target.wants) $(systemctl show -p LoadState console-getty.service)"
  echo "zone: $(cat /run/hypervenom-timezone)"
  echo "sound: $(head -n 1 /etc/wireplumber/main.lua.d/51-hypervenom.lua)"
  echo "sensors: $(systemctl show -p LoadState lm-sensors.service)"
  echo "screen: $(ls /run/systemd/user/graphical-session.target.wants /run/hypervenom-screen-on)"
  echo "marker: $(ls /run/hypervenom-cartridge)"; } >> /report
case $runs in
    1) sleep 21; systemctl reboot ;;                # must start again
    2) hypervenom --yes ;;                          # must go back to the menu
    3) systemctl poweroff ;;                        # so must this
    4) while :; do cp /run/hypervenom-warning /warning; sleep 1; done ;; # overheats
    *) sleep 300 ;;
esac
U

echo "Faking the hardware"
mkdir -p "$root/fake/hwmon0" "$root/stub"
for e in off blue_breathe purple white_medium orange_dim orange_breathe pink_breathe_fast; do
    mkdir -p "$root/leds/ps5:$e:indicator"; : > "$root/leds/ps5:$e:indicator/brightness"
done
sed -i 's,HV_LEDS:-/sys/class/leds,HV_LEDS:-/leds,' "$root/hypervenom/light"
echo ps5_fan > "$root/fake/hwmon0/name"; echo 99000 > "$root/fake/hwmon0/temp1_input"; echo 2 > "$root/fake/hwmon0/pwm1_enable"
# The temperature comes from the chip. The sensors of the fan must not be read:
# the 99 C above would turn the console off.
mkdir "$root/fake/hwmon1"; echo amdgpu > "$root/fake/hwmon1/name"; echo 45000 > "$root/fake/hwmon1/temp1_input"
mkdir -p "$guest/usr/share/wireplumber/main.lua.d"
mv "$root/hypervenom/hvui" "$root/stub/hvui"
cat > "$root/stub/mount-ext4" <<'U'
#!/bin/sh
for last; do :; done
exec busybox mount --bind /guest "$last"
U
# What the user "chooses", one per menu.
cat > "$root/hypervenom/hvui" <<'U'
#!/bin/sh
case $1 in --watch-pads) exit 0 ;; esac
case $1 in --reset-console) exit 0 ;; --free) exit 0 ;; --machine|--poweroff|--reboot) exec /stub/hvui "$@" ;; esac
n=$(($(cat /menus 2>/dev/null || echo 0) + 1)); echo $n > /menus
echo "options $n: $*" >> /options
echo "menu $n: $(cat /run/hypervenom/message 2>/dev/null)" >> /report
rm -f /run/hypervenom/message
sh /hypervenom/scan > /scan-$n
case $n in
    1) sleep 3; echo America/Mexico_City > /run/hypervenom/timezone-chosen; echo "cartridge /dev/fake0" ;;
    2) echo "cartridge /dev/fake0" ;;
    3) ( sleep 12; echo 1 > /fake/hwmon0/pwm1_enable; echo 94000 > /fake/hwmon1/temp1_input ) >/dev/null 2>&1 &
       echo "cartridge /dev/fake0" ;;
    4) ls /guest/etc > /etc-after; exit 3 ;;                                    # a crash must be survived
    5) cat /fake/hwmon0/pwm1_enable > /fan-after; cp /run/hypervenom/log /log; diag > /diag 2>&1; /hypervenom/kexec --version > /kexec 2>&1;
       cat /run/hypervenom/usbwatch.pid > /usbwatch; kill -0 $(cat /usbwatch) && echo alive >> /usbwatch; echo poweroff ;;
esac > /run/hypervenom/action
U
printf '#!/bin/sh\ncase "$*" in *"-s TYPE"*) echo ext4 ;; *"-s UUID"*) echo 1234 ;; *) echo /dev/fake0 ;; esac\n' > "$root/stub/blkid"
# Never a real jump from here (see reload.sh): without the kernel, the menu must go on.
rm "$root/hypervenom/vmlinuz"
printf '#!/bin/sh\nexit 0\n' | tee "$root/stub/e2fsck" "$root/stub/udevadm" > "$root/stub/systemd-udevd"
chmod +x "$root"/stub/* "$root/hypervenom/hvui"
for b in blkid e2fsck; do cp --remove-destination "$root/stub/$b" "$(readlink -f "$root/usr/sbin/$b")" 2>/dev/null || cp --remove-destination "$root/stub/$b" "$root/usr/sbin/$b"; done
sed -i 's,mount -t ext4,/stub/mount-ext4,; s,\[ -b "\$dev" \],true,; s,/usr/lib/systemd/systemd-udevd,/stub/systemd-udevd,; s,^\( *\)date -s,\1true,; s,date -s "@,true "@,' \
    "$root"/hypervenom/{cartridge,scan}
# The fake drive has no entry in /sys: follow a file instead.
sed -i 's,disk=$(readlink -f "/sys/class/block/${dev##\*/}"),disk=/guest,' "$root/hypervenom/cartridge"
# What goes to the screen, in a file.
: > "$root/tty1"; sed -i 's,> /dev/tty1,>> /tty1,' "$root"/hypervenom/{setup,log}
sed -i '/proc\/sys\/kernel\/printk/s,/proc/sys/kernel/printk,/printk,' "$root/hypervenom/setup"; echo "4 4 1 7" > "$root/printk"
sed -i '/run_scripts\|load_modules\|udevadm/d' "$root/hypervenom/setup"
# Not the options of this computer: after a jump of HyperVenom they have verbose=0.
echo "quiet" > "$root/cmdline"; sed -i 's,/proc/cmdline,/cmdline,' "$root/hypervenom/setup"
# The /dev of the host comes with mounts that a user namespace cannot split.
sed -i 's,mount --bind /dev ,mount --rbind /dev ,' "$root/hypervenom/cartridge-enter"
# No loop devices without root: hand over the modules directly.
mkdir -p "$root/usr/lib/modules"
cat > "$root/hypervenom/hardware" <<'U'
: > /run/hypervenom/hardware-ready; : > /run/hypervenom/hardware-done
U
sed -i "s,^hwmon=.*,," "$root/hypervenom/thermal"
sed -i 's,hwmon=${HV_HWMON:-/sys/class/hwmon},hwmon=/fake,' "$root/hypervenom/thermal"
: > "$root/usr/lib/modules/$(uname -r)/modules.dep"

# As if the loader had asked for the automatic start.
echo 'quiet hypervenom.autostart=15 hypervenom.autostart-uuid=1234-5678' > "$root/cmdline"
sed -i "s,tr ' ' '.n' < /proc/cmdline | sed -n \"s/^hypervenom,tr ' ' '\\\\n' < /cmdline | sed -n \"s/^hypervenom," "$root/hypervenom/manager"
grep -q '< /cmdline' "$root/hypervenom/manager"
echo "Booting the manager (about a minute)"
cat > "$work/enter" <<U
set -e
# The real manager sits in the root cgroup, which is exempt from the rule "no
# processes next to children". Here, move out of the way to get the same effect.
if [ -z "\$INSIDE" ]; then
    cg=/sys/fs/cgroup\$(cut -d: -f3 /proc/self/cgroup)
    mkdir "\$cg/hv"; echo 0 > "\$cg/hv/cgroup.procs"
    INSIDE=1 exec unshare --cgroup sh "\$0"
fi
mount -t sysfs sysfs /sys; mount -t cgroup2 cgroup2 /sys/fs/cgroup
mkdir /sys/fs/cgroup/manager; echo 0 > /sys/fs/cgroup/manager/cgroup.procs
mount --bind "$root" "$root"; cd "$root"
mkdir -p dev; mount --rbind /dev dev
exec chroot . /bin/sh /init
U
# setup mounts its own /dev; keep the one given here instead.
sed -i '/^mount -t devtmpfs/d; /^mount -t devpts/d; s,^mkdir -p /dev/pts,:,' "$root/hypervenom/setup"
timeout 300 systemd-run --user --scope --quiet -p Delegate=yes \
    unshare --user --map-root-user --mount --pid --fork --net --uts --ipc --kill-child \
    sh "$work/enter" > "$work/console" 2>&1 < /dev/null || echo "manager status $?"

failed=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
cat "$root/report" "$guest/report" || true
check "the drive is recognized"                'grep -q "^ok.*Test Linux 1.0" "$root/scan-1"'
check "the guest runs with modules from RAM"   'grep -q "modules: modules\|modules: kernel" "$guest/report"'
check "no second login prompt"                 'grep -q "extra login:.*LoadState=masked" "$guest/report"'
check "a restart starts the guest again"       'grep -q "run 2" "$guest/report"'
check "hypervenom returns to the menu"         'grep -q "^menu 2: .*cerró" "$root/report"'
check "the user is warned to save first"       'grep -q "Guarda" "$guest/warning"'
check "a hot guest is closed"                  'grep -q "^menu 4: .*caliente" "$root/report"'
check "a crash of the menu is survived"        'grep -q "^menu 5" "$root/report"'
check "powering off returns to the menu too"   'grep -q "^menu 3: .*cerró" "$root/report"'
check "the fan goes back to automatic"         '[ "$(cat "$root/fan-after")" = 2 ]'
check "automatic start only in the first menu" 'grep -q "^options 1: .*--autostart 15 --autostart-uuid 1234-5678" "$root/options" && [ "$(grep -c autostart "$root/options")" = 1 ]'
check "diag works with the tools of the image"  'grep -q "^== kernel" "$root/diag" && ! grep -q "not found" "$root/diag"'
lights=$(sed -n 's/.*\] light: \([a-z]*\) .*/\1/p' "$root/log" | tr '\n' ' ')
echo "lights: $lights"
check "the light follows the system"           '[[ "$lights" == "busy idle busy busy running busy "*" idle "* ]]'
check "the light warns about the heat"         '[[ "$lights" == *"running heat busy "* ]] && [ -s "$root/leds/ps5:orange_breathe:indicator/brightness" ]'
check "the guest is told the chosen time zone"  'grep -q "^zone: America/Mexico_City" "$guest/report"'
check "the sound preference reaches the guest" 'grep -q "^sound: -- Lent by" "$guest/report"'
check "the internal Wi-Fi is blocked in the guest" 'grep -q "^wifi: 00-hypervenom-no-internal-wifi.conf" "$guest/report"'
check "programs that read every sensor stay off" 'grep -q "^sensors: LoadState=masked" "$guest/report"'
check "the screen is kept on in the guest"     'grep -q "^screen: .*hypervenom-screen-on" "$guest/report"'
check "the start is shown on the screen"       'grep -q "setup finished" "$root/tty1" && grep -q "Abriendo el menú" "$root/tty1" && grep -q "Memoria: [0-9.]* / [0-9.]* GB" "$root/tty1"'
check "and so is the start of a system"        'grep -q "cartridge: ready to start" "$root/tty1"'
check "but nothing is written over the guest"  '! grep -q "cartridge: guest ended\|light: running" "$root/tty1"'
check "the kernel is quiet again in the menu"  '[ "$(cat "$root/printk")" = 4 ]'
check "the newest PS5 kernel of the drive is found" 'grep -q "	6.10.1$" "$root/scan-1"'
check "kexec works with the libraries of the image" 'grep -q "^kexec-tools" "$root/kexec"'
check "the USB adapters are watched"           'grep -q alive "$root/usbwatch"'
check "if the kernel cannot be renewed, the menu goes on" '[ "$(grep -c "reload: .*: the menu goes on with the same kernel" "$root/log")" -ge 3 ]'
check "and never with a hot console"           'grep -q "reload: too hot" "$root/log"'
check "nothing is left on the drive"           '[ ! -e "$guest/etc/wireplumber" ] && [ ! -e "$guest/usr/local/bin/hypervenom" ] && [ ! -e "$guest/usr/local/share/applications/hypervenom.desktop" ] && [ "$(ls "$guest/usr/lib/modules" | wc -l)" = 2 ]'
if [ $failed = 1 ]; then echo "--- log"; cat "$root/log" 2>/dev/null || true; echo "--- console"; tail -n 40 "$work/console"; cat "$guest/out" 2>/dev/null || true; fi
exit $failed
