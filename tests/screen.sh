#!/bin/bash
# Checks the "1080p" button with made-up files: the real screen is not touched.
set -u
top=$(cd "$(dirname "$0")/.." && pwd) work=$(mktemp -d) failed=0
trap 'kill $(jobs -p) 2>/dev/null; rm -rf "$work"' EXIT
mkdir -p "$work"/{hv,state,sys/class/drm/card0-DP-1,sys/class/drm/card0-DP-2,sys/kernel/debug/dri/0000:20:00.0/DP-{1,2}}
cp "$top"/initramfs/lib/{screen,lang,safe-1080p.edid} "$work/hv/"; sed -i "s,^HV=/hypervenom,HV=$work/hv," "$work/hv/screen"
sed -i "s/^case .lang.*/lang=en/" "$work/hv/lang"; printf '#!/bin/sh\n:\n' > "$work/hv/log"; chmod +x "$work/hv/log"
drm=$work/sys/class/drm debug=$work/sys/kernel/debug/dri/0000:20:00.0
ln -s 0000:20:00.0 "$work/sys/kernel/debug/dri/0"
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failed=1; fi; }
reset() { echo connected > "$drm/card0-DP-1/status"; echo disconnected > "$drm/card0-DP-2/status"
    printf '3840x2160\n1920x1080\n' > "$drm/card0-DP-1/modes"; for c in 1 2; do : > "$debug/DP-$c/edid_override"; rm -f "$debug/DP-$c/trigger_hotplug"; : > "$debug/DP-$c/trigger_hotplug"; done; rm -f "$work"/state/*; }
screen() { HV_STATE=$work/state HV_SYS=$work/sys HV_TICK=.2 sh "$work/hv/screen" "$1"; }
says() { grep -q "$1" "$work/state/message"; }
E="$top/initramfs/lib/safe-1080p.edid"
check "the identity of the safe screen is well formed" 'python3 -c "
b = open(\"$E\", \"rb\").read()
assert len(b) == 256 and b[:8] == bytes.fromhex(\"00ffffffffffff00\") and b[126] == 1 and b[128] == 2
assert sum(b[:128]) % 256 == 0 and sum(b[128:]) % 256 == 0
t = b[54:72]
w, h = t[2] | (t[4] & 0xf0) << 4, t[5] | (t[7] & 0xf0) << 4
wb, hb = t[3] | (t[4] & 15) << 8, t[6] | (t[7] & 15) << 8
assert (w, h) == (1920, 1080) and (t[0] | t[1] << 8) * 10000 / ((w + wb) * (h + hb)) == 60"'
reset; (sleep .3; printf '1920x1080\n1280x720\n' > "$drm/card0-DP-1/modes") & screen on; rc=$?
check "the screen in use gets it" '[ $rc = 0 ] && cmp -s "$debug/DP-1/edid_override" "$E" && grep -qx 1 "$debug/DP-1/trigger_hotplug"'
check "and the one that is not connected does not" '[ ! -s "$debug/DP-2/edid_override" ]'
check "the menu knows" '[ -e "$work/state/safe-screen" ] && says "Safe screen"'
screen off
check "it can be undone" '[ "$(cat "$debug/DP-1/edid_override")" = reset ] && [ ! -e "$work/state/safe-screen" ]'
reset; screen on; rc=$?
check "a kernel that ignores it is noticed, and undone" '[ $rc = 1 ] && [ "$(cat "$debug/DP-1/edid_override")" = reset ] && [ ! -e "$work/state/safe-screen" ] && says "did not accept"'
reset; rm "$debug/DP-1/trigger_hotplug"; mkfifo "$debug/DP-1/trigger_hotplug"; screen on
check "a stuck driver does not hang the menu" 'says "did not accept"'
exec 9<>"$debug/DP-1/trigger_hotplug" # lets the stuck ones go
wait
exit $failed
