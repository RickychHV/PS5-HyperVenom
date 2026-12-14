#!/usr/bin/env python3
"""Prepares a HyperVenom-only USB drive that starts without the bridge:

    scripts/build-usb-direct.py IMAGE KERNEL BOOT_DIR OUTPUT_DIR

The loader itself starts KERNEL with IMAGE. It needs a loader that takes files of any
reasonable size, such as the "bounded" 11.60 builds of gzimbric/ps5-linux-loader (Run
21). Loaders that want exact sizes refuse these files: for them use build-usb.py.
BOOT_DIR holds the cmdline.txt and vram.txt that already work on the console. No
drive is touched: copy the result to the root of a FAT32 drive.
"""
import os, shutil, sys
from pathlib import Path

if len(sys.argv) != 5:
    sys.exit(__doc__)
image, kernel, boot, out = map(Path, sys.argv[1:])
MiB = 1024 * 1024
pages = lambda size: (size + 0x3fff) & ~0x3fff
k, i = kernel.stat().st_size, image.stat().st_size
if k > 64 * MiB or i > 128 * MiB or pages(k) + pages(i) > 160 * MiB:
    sys.exit("too big for the loader: 64 MiB the kernel, 128 MiB the image, 160 MiB both")
zone = os.path.realpath("/etc/localtime").partition("/zoneinfo/")[2]
line = " ".join((boot / "cmdline.txt").read_text().split())
# The same options as build-usb.py. retain_initrd: the image is started again from RAM.
line += " ps5_rtc.write=0 hypervenom.log=USB hypervenom.lang=es kho=off usbcore.autosuspend=-1 retain_initrd"
line += f" hypervenom.tz={zone}" if zone else ""
if len(line) > 2000 or not line.isascii():
    sys.exit("the kernel options must be plain ASCII, up to 2000 bytes")
if any(w.startswith(("mem=", "memmap=")) or "nokaslr" in w for w in line.split()):
    sys.exit("the loader refuses nokaslr, mem= and memmap= in cmdline.txt")

(out / "hypervenom/registro").mkdir(parents=True)
shutil.copyfile(kernel, out / "bzImage")
shutil.copyfile(image, out / "initrd.img")
shutil.copyfile(boot / "vram.txt", out / "vram.txt")
(out / "cmdline.txt").write_text(line + "\n")
# lib/log knows the drive of HyperVenom by this name. Here it is only a mark.
(out / "hypervenom/hypervenom.img").write_text("The image is initrd.img, in the root of this drive.\n")
print(f"kernel {k}, image {i}: {(pages(k) + pages(i)) / MiB:.0f} of 160 MiB")
