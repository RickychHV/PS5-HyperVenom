#!/bin/bash
# Installs HyperVenom on a PS5 Linux system that is already running, to start it
# with kexec on demand. The boot partition is not touched: after a restart,
# everything is as before.
# usage: sudo ./host/install.sh IMAGE      (see scripts/build-ramhost-initramfs.sh)
#        sudo ./host/install.sh --undo       (go back to the previous image)
#        sudo ./host/install.sh --uninstall  (remove everything; the logs stay)
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "error: run it with sudo" >&2; exit 1; }
top=$(cd "$(dirname "$0")/.." && pwd)
dir=/usr/local/lib/hypervenom
# Inside a guest, the manager mounts its own copies over these files. Work in a
# private mount namespace without them, to write to the real files on the disk.
if [ -z "${HV_INSTALL_NS:-}" ]; then
    HV_INSTALL_NS=1 exec unshare --mount -- "$BASH" "$(realpath "$0")" "$@"
fi
for f in /usr/local/bin/hypervenom /usr/local/share/applications/hypervenom.desktop; do
    while findmnt --mountpoint "$f" >/dev/null 2>&1; do umount "$f"; done
done
if [ "${1:-}" = --uninstall ]; then
    # Fixed full paths on purpose: nothing here may depend on a variable.
    rm -f /usr/local/lib/hypervenom/hypervenom.img /usr/local/lib/hypervenom/hypervenom.img.new \
        /usr/local/lib/hypervenom/hypervenom.img.previous /usr/local/lib/hypervenom/SHA256SUMS \
        /usr/local/lib/hypervenom/icon.png /usr/local/lib/hypervenom/kernel-version \
        /usr/local/lib/hypervenom/kernel.sha256 \
        /usr/local/sbin/ps5-hypervenom /usr/local/bin/hypervenom \
        /usr/local/share/applications/hypervenom.desktop
    rmdir /usr/local/lib/hypervenom 2>/dev/null || true
    sync
    echo "Removed. Not touched: /var/log/hypervenom and /etc/hypervenom-autostart, if they exist."
    echo "A HyperVenom that is already running stays in RAM until the console is turned off."
    exit 0
fi
# The kernel that an image was made for. It starts with that one, from /boot.
kernel_of() { lsinitramfs "$1" 2>/dev/null | sed -nE 's#^(main/)?usr/lib/modules/([^/]+)$#\2#p' | sort -u; }
if [ "${1:-}" = --undo ]; then
    [ -f "$dir/hypervenom.img.previous" ] || { echo "error: there is no previous image" >&2; exit 1; }
    mv "$dir/hypervenom.img.previous" "$dir/hypervenom.img"
else
    [ -f "${1:-}" ] || { echo "usage: $0 IMAGE | --undo" >&2; exit 2; }
    need=$(( $(stat -Lc %s "$1") / 1048576 + 100 ))
    version=$(kernel_of "$1")
    case $version in ''|*[!A-Za-z0-9._+-]*) echo "error: $1 is not a HyperVenom image" >&2; exit 1 ;; esac
    [ -f "/boot/vmlinuz-$version" ] || { echo "error: the image needs /boot/vmlinuz-$version" >&2; exit 1; }
    [ "$(df -Pm /usr/local | awk 'NR==2 {print $4}')" -gt "$need" ] || { echo "error: not enough disk space" >&2; exit 1; }
    install -d -m 755 "$dir" /usr/local/share/applications
    install -m 644 "$1" "$dir/hypervenom.img.new"
    cmp "$1" "$dir/hypervenom.img.new"
    [ ! -f "$dir/hypervenom.img" ] || mv "$dir/hypervenom.img" "$dir/hypervenom.img.previous"
    mv "$dir/hypervenom.img.new" "$dir/hypervenom.img"
    install -m 755 "$top/host/ps5-hypervenom" /usr/local/sbin/ps5-hypervenom
    install -m 755 "$top/initramfs/lib/guest-command" /usr/local/bin/hypervenom
    install -m 644 "$top/initramfs/lib/guest-run/hypervenom-icon.png" "$dir/icon.png"
    sed "s,^Icon=.*,Icon=$dir/icon.png," "$top/initramfs/lib/guest-launcher.desktop" > /usr/local/share/applications/hypervenom.desktop
fi
[ -n "${version:-}" ] || version=$(kernel_of "$dir/hypervenom.img")
echo "$version" > "$dir/kernel-version"
sha256sum < "/boot/vmlinuz-$version" | cut -d' ' -f1 > "$dir/kernel.sha256"
(cd "$dir" && sha256sum hypervenom.img > SHA256SUMS && sha256sum -c SHA256SUMS)
sync
