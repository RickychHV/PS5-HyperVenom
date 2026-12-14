#!/bin/bash
# Builds vdsd, the program of the headphone jack of a wireless DualSense, with the patches of
# HyperVenom (volume limit and steady pace). Source: https://github.com/hurryman2212/vds (MIT).
#     scripts/build-vds.sh SOURCE.tar.gz OUTPUT_FILE [SYSROOT]
# Needs g++ and the packages libopus-dev libbluetooth-dev libdbus-1-dev libudev-dev, installed
# or unpacked with "dpkg-deb -x" in SYSROOT.
set -euo pipefail
[ $# -ge 2 ] || { sed -n '2,7p' "$0"; exit 2; }
top=$(cd "$(dirname "$0")/.." && pwd); r=${3:-}/usr; l=/lib/x86_64-linux-gnu
source=$(realpath "$1"); output=$(realpath -m "$2")
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
tar xzf "$source" -C "$work"; cd "$work/vds"
for p in "$top"/patches/vds-*.patch; do patch -s -p1 < "$p"; done
mkdir gen
printf '#pragma once\nnamespace vds {\ninline constexpr const char *kVersion = "0.4.0-rc1+";\ninline constexpr const char *kBuildYear = "2026";\n}\n' > gen/vds_build_info.hh
g++ -std=c++20 -O2 -s -Iinclude -Isrc -Igen -I"$r/include" -I"$r/include/opus" -I"$r/include/dbus-1.0" -I"$r$l/dbus-1.0/include" -I"$r/lib/x86_64-linux-gnu/dbus-1.0/include" \
    -o "$output" src/{vds_protocol,jsonl,vds_common,vds_config,vds_log,vdsd_common}.cc \
    src/platform/linux/{vds_fs,vds_io,vds_bt,vds_bluez,vds_udev,vdsd}.cc \
    $l/libopus.so.0 $l/libbluetooth.so.3 $l/libdbus-1.so.3 $l/libudev.so.1
echo "Created $output"
