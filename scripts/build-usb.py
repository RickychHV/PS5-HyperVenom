#!/usr/bin/env python3
"""Prepares the files of a HyperVenom-only USB drive, in a folder:

    scripts/build-usb.py IMAGE KERNEL BOOT_DIR BASE_INITRD OUTPUT_DIR

BOOT_DIR holds the bzImage, initrd.img and cmdline.txt that the loader of the PS5
accepts. Some loaders check the exact size of both files, so the small initrd made
here is filled up with zeros to the size of the original. No drive is touched: copy
the result to the root of a FAT32 drive, other files there can stay.
"""
import os, shutil, stat, subprocess, sys, tempfile, zlib
from pathlib import Path

if len(sys.argv) != 6:
    sys.exit(__doc__)
image, kernel, boot, base, out = map(Path, sys.argv[1:])
top = Path(__file__).resolve().parent.parent
out.mkdir(parents=True)

archive = bytearray()
count = 0
def add(name, mode, data=b"", device=(0, 0)):
    """One file of a cpio archive in the "newc" format, owned by root."""
    global count
    count += 1
    path = name.encode() + b"\0"
    fields = (count, mode, 0, 0, 1, 0, len(data), 0, 0, *device, len(path), 0)
    archive.extend(b"070701" + b"".join(b"%08X" % f for f in fields) + path)
    archive.extend(bytes(-len(archive) % 4)); archive.extend(data); archive.extend(bytes(-len(archive) % 4))

with tempfile.TemporaryDirectory() as work:
    subprocess.run(["unmkinitramfs", base, work], check=True)
    root = Path(work, "main") if Path(work, "main").is_dir() else Path(work)
    busybox = (root / "usr/bin/busybox").read_bytes()
    Path(work, "busybox").write_bytes(busybox); os.chmod(Path(work, "busybox"), 0o755)
    applets = subprocess.run([Path(work, "busybox"), "--list"], capture_output=True, text=True, check=True).stdout.split()
    libraries = {}
    for program in (Path(work, "busybox"), "/usr/sbin/kexec"):
        for word in subprocess.run(["ldd", program], capture_output=True, text=True, check=True).stdout.split():
            if word.startswith("/"):
                libraries[word] = Path(word).read_bytes()

folders = {"bin", "dev", "proc", "sys", "usb", "ram"}
for name in libraries:
    folders.update(str(p)[1:] for p in Path(name).parents if str(p) != "/")
for name in sorted(folders):
    add(name, stat.S_IFDIR | 0o755)
add("dev/console", stat.S_IFCHR | 0o600, device=(5, 1))
add("dev/null", stat.S_IFCHR | 0o666, device=(1, 3))
add("init", stat.S_IFREG | 0o755, (top / "bridge/init").read_bytes())
add("bin/busybox", stat.S_IFREG | 0o755, busybox)
for name in applets:
    if name != "busybox":
        add("bin/" + name, stat.S_IFLNK | 0o777, b"busybox")
add("bin/kexec", stat.S_IFREG | 0o755, Path("/usr/sbin/kexec").read_bytes())
for name, data in sorted(libraries.items()):
    add(name[1:], stat.S_IFREG | 0o755, data)
add("TRAILER!!!", 0)

size = (boot / "initrd.img").stat().st_size
if len(archive) > size:
    sys.exit("the bridge does not fit in the size of the original initrd")
(out / "initrd.img").write_bytes(archive.ljust(size, b"\0"))
shutil.copyfile(boot / "bzImage", out / "bzImage")
for name in ("cmdline.txt", "vram.txt"):
    if (boot / name).exists():
        shutil.copyfile(boot / name, out / name)

(out / "hypervenom").mkdir()
shutil.copyfile(image, out / "hypervenom/hypervenom.img")
shutil.copyfile(kernel, out / "hypervenom/vmlinuz")
zone = os.path.realpath("/etc/localtime").partition("/zoneinfo/")[2]
# The same options as host/ps5-hypervenom, without a system to start by itself.
# hypervenom.log=USB: each session leaves its log in hypervenom/registro.
options = "ps5_rtc.write=0 hypervenom.log=USB hypervenom.lang=es kho=off usbcore.autosuspend=-1 retain_initrd"
(out / "hypervenom/options.txt").write_text(options + (f" hypervenom.tz={zone}" if zone else "") + "\n")
with open(out / "hypervenom/CRC32", "w") as sums:
    for name in ("vmlinuz", "hypervenom.img", "options.txt"):
        sums.write(f"{zlib.crc32((out / 'hypervenom' / name).read_bytes()):08x} {name}\n")
print(f"bridge: {len(archive)} bytes, filled up to {size}")
