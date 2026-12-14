#!/bin/bash
# Starts the system of a folder as a guest, isolated from this one: its own network, few
# devices, /sys and /proc/sys read only, no display manager. What it writes stays in RAM.
# usage: sudo tests/boot-isolated.sh ROOT_MOUNTED_READ_ONLY [SECONDS]
set -euo pipefail
L=$(realpath "$1") seconds=${2:-60} W=/run/hvtest HV=$(cd "$(dirname "$0")/../initramfs/lib" && pwd)
[ "$(id -u)" = 0 ] || { echo "needs root"; exit 2; }
if [ -z "${INSIDE:-}" ]; then
    findmnt -no OPTIONS --mountpoint "$L" | grep -qE '(^|,)ro(,|$)' || { echo "mount it read only first"; exit 2; }
    modprobe overlay; mkdir -p $W
    INSIDE=1 unshare --mount --uts --ipc --net --pid --cgroup --fork --kill-child --propagation private bash "$0" "$L" > $W.log 2>&1 &
    job=$!; trap 'kill -9 $job 2>/dev/null || true' EXIT
    sleep 2; pid=
    for ((i = 0; i < seconds; i++)); do
        pid=$(pgrep -P $job | head -1) || true
        [ -n "$pid" ] || { echo "FAIL it ended"; tail -20 $W.log; exit 1; }
        guest() { nsenter -t "$pid" -m -u -i -n -p -C -r -w -- /usr/bin/env -i PATH=/usr/bin:/usr/sbin:/bin:/sbin LC_ALL=C.UTF-8 "$@"; }
        state=$(guest systemctl is-system-running 2>/dev/null) || true
        case $state in running|degraded) break ;; esac
        sleep 1
    done
    echo "state: $state after $i s"; guest systemd-analyze 2>/dev/null | head -2 || true
    echo "failed units:"; guest systemctl --failed --no-legend --plain --no-pager || true
    echo "waiting:"; guest systemctl list-jobs --no-legend --no-pager | head || true
    for u in hypervenom-ready console-getty NetworkManager systemd-networkd systemd-logind; do printf '%s: ' $u; guest systemctl is-active $u || true; done
    guest test -e /run/hypervenom-running && echo "ok   it tells HyperVenom that it started" || echo "FAIL it does not tell HyperVenom that it started"
    [ -z "${TEST_COMMAND:-}" ] || guest bash -c "$TEST_COMMAND" 2>&1 || true
    guest systemctl poweroff || true
    for ((i = 0; i < 40; i++)); do kill -0 $job 2>/dev/null || { echo "ok   it powers off in $i s"; trap - EXIT; exit 0; }; sleep 1; done
    echo "FAIL it does not power off"; exit 1
fi
mount -t tmpfs -o size=1500m tmpfs $W; mkdir $W/{up,wk,r}; R=$W/r
mount -t overlay overlay -o lowerdir="$L",upperdir=$W/up,workdir=$W/wk $R
mount -t proc proc $R/proc; mount --bind $R/proc/sys $R/proc/sys; mount -o remount,ro,bind $R/proc/sys
mount --bind $R/proc/sysrq-trigger $R/proc/sysrq-trigger; mount -o remount,ro,bind $R/proc/sysrq-trigger
mount -t sysfs -o ro sysfs $R/sys; mount -t cgroup2 cgroup2 $R/sys/fs/cgroup
mount -t tmpfs -o mode=755 tmpfs $R/dev; mkdir $R/dev/{pts,shm,dri}
mount -t devpts -o newinstance,ptmxmode=0666,mode=620 devpts $R/dev/pts; ln -s pts/ptmx $R/dev/ptmx
for n in null zero full random urandom tty fuse dri/renderD128; do : > $R/dev/$n; mount --bind /dev/$n $R/dev/$n; done
mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs $R/run; : > $R/run/hypervenom-cartridge
mkdir -p "$R/usr/lib/modules/$(uname -r)"; cp -R "$HV/guest-run/." $R/run/; : > $R/run/hypervenom-warning
for u in gdm.service gdm3.service sddm.service plasmalogin.service display-manager.service apparmor.service snapd.service snapd.socket snapd.seeded.service snapd.apparmor.service boot-efi.mount; do ln -sf /dev/null $R/run/systemd/system/$u; done
cd $R; mount -o move $R /
exec chroot . /usr/bin/setpriv --bounding-set -sys_module,-sys_time,-sys_rawio,-mac_admin,-syslog /usr/bin/env -i TERM=linux /sbin/init
