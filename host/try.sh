#!/bin/sh
# Starts the HyperVenom of a folder made by build-usb.py, from a running PS5 Linux:
#     sudo host/try.sh build/usb-3.4 [--load-only]
# Like starting from its USB drive, but without restarting the console. Nothing is
# installed: a restart of the PS5 brings everything back. Closes this system!
set -e
dir=$1
[ "$(id -u)" = 0 ] && [ -f "$dir/hypervenom/CRC32" ] || { echo "usage: sudo $0 USB_FOLDER [--load-only]" >&2; exit 2; }
[ ! -e /run/hypervenom-cartridge ] || { echo "Already running on HyperVenom / Ya corre sobre HyperVenom" >&2; exit 1; }
while read -r sum name; do
    [ "$(python3 -c 'import sys,zlib; print("%08x" % zlib.crc32(open(sys.argv[1],"rb").read()))' "$dir/hypervenom/$name")" = "$sum" ] ||
        { echo "damaged file / archivo dañado: $name" >&2; exit 1; }
done < "$dir/hypervenom/CRC32"
kexec -l "$dir/hypervenom/vmlinuz" --initrd="$dir/hypervenom/hypervenom.img" \
    --command-line="$(cat "$dir/cmdline.txt" "$dir/hypervenom/options.txt" | tr -s '\r\n' '  ')hypervenom.time=$(date +%s)"
if [ "$2" = --load-only ]; then kexec -u; echo OK; exit 0; fi
systemctl kexec
