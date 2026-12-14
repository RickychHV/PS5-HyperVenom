# Build a HyperVenom USB drive

**For AI assistants and for people.** It takes you from this repository to a USB drive that starts HyperVenom on a PS5. [En español](ARMAR-USB.md).

> **Use your Linux the easy way.** The PS5 kernel, its drivers and its firmware travel in the HyperVenom image, in RAM. Your Ubuntu, or another [compatible system](#which-linux-can-i-use), needs no special kernel and no PS5 files: install it on a USB drive as on any PC, plug it in and choose it in the menu.

## Instructions for the AI assistant

1. Read [`AGENTS.md`](../AGENTS.md) first. Its safety rules apply here.
2. Do one step at a time. Show the command, say what it does, run it or have it run, and check the result before the next one.
3. **Never write to a drive, format it or partition it** until the person has seen `lsblk -o NAME,SIZE,MODEL,FSTYPE,LABEL,MOUNTPOINTS`, has named the drive and has said yes. Formatting erases everything on it.
4. Do not download a kernel, firmware or a loader from unknown places. The kernel and firmware come from the person's own PS5 Linux; the loader, from its authors.
5. Never upload, attach or commit the result. It contains firmware that cannot be redistributed.
6. If a check fails, stop and explain it. Do not work around it.

## What goes in, what comes out

Nothing here is included in the repository, because it is not ours to share:

| You need | Where it comes from |
|---|---|
| A PS5 that already starts Linux, with Ubuntu or Debian on ext4 | Needed **once**, to build. See the [credits](../README.md#-credits) for the projects that make it possible |
| `/boot/vmlinuz-VERSION` | The PS5 kernel of that Linux. Tested: 7.3.3 |
| `/boot/initrd.img-VERSION` | Its initramfs, made by `initramfs-tools` |
| `/usr/lib/modules/VERSION`, `/usr/lib/firmware` | Its drivers and firmware |
| `cmdline.txt` and `vram.txt` | The boot partition of the drive that your loader already starts, usually `/boot/efi` |
| A jailbroken PS5 and a Linux loader for its firmware | The authors of the loader, who also say which firmwares and models it supports. HyperVenom was tested on 11.60 only: for any other, check their page and do not guess |

The result is a folder with these files, to copy to a FAT32 drive:

| File | What it is |
|---|---|
| `bzImage` | The PS5 kernel |
| `initrd.img` | The HyperVenom image: menu, drivers and firmware |
| `cmdline.txt`, `vram.txt` | Boot options and video memory |
| `hypervenom/` | Mark of the drive, and its logs in `registro/` |

## Step 1. Check the console

On the PS5, in its Linux. It only reads:

```sh
sudo host/check.sh
```

It must end with `READY`. If programs are missing, it prints the `apt install` line. The Bluetooth of the menu also needs the packages `bluez` and `dbus-daemon`.

## Step 2. Build the image

```sh
v=$(uname -r)
mkdir -p build
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$v" --output build/hypervenom.img
```

`uname -r` must be the **PS5 kernel**, not a generic one. The script stops if the kernel, its modules and the initramfs are not from the same build. It must end with `Created build/hypervenom.img`; about 115 MB is normal.

## Step 3. Choose the kind of drive

| Your loader | Use |
|---|---|
| Takes files of any reasonable size | **Direct** (step 4a). Simpler, and the one that can use the internal Wi-Fi |
| Only takes files of an exact size | **Bridge** (step 4b) |

Direct has started on a real PS5 (firmware 11.60) with the loader of [PS5 Bazzite Deck](https://github.com/VivaLaVent/ps5-bazzite-deck), `bazzite-bootc-loader-v3.4.5.elf`. The kernel and the image may take 160 MiB together; the script checks it.

## Step 4a. Direct drive

```sh
sudo cat /boot/efi/cmdline.txt     # must show the options of your PS5 Linux
python3 scripts/build-usb-direct.py build/hypervenom.img "/boot/vmlinuz-$v" /boot/efi build/usb
```

Then look at `build/usb/cmdline.txt`, which is one single line. Optional changes:

| Option | Effect |
|---|---|
| `hypervenom.lang=es` | Language of the menu: `es`, `en`, `fr` or `de` |
| `hypervenom.keep-kernel=1 hypervenom.wifi-test=1` | Internal Wi-Fi (IW620). Both together: the chip does not survive a change of kernel |
| `hypervenom.tz=Area/City` | Time zone. The script writes the one of your system |

## Step 4b. Drive with the bridge

```sh
python3 scripts/build-usb.py build/hypervenom.img "/boot/vmlinuz-$v" /boot/efi "/boot/initrd.img-$v" build/usb
```

Here `/boot/efi` must hold the `bzImage` and `initrd.img` that your loader accepts today. The options are in `build/usb/hypervenom/options.txt`. If you change that file, its line in `hypervenom/CRC32` must change too, or the bridge refuses it:

```sh
python3 -c 'import zlib;print("%08x options.txt" % zlib.crc32(open("build/usb/hypervenom/options.txt","rb").read()))'
```

Do not add the two internal Wi-Fi options here: the bridge changes kernels, and the chip stops answering.

## Step 5. Copy it to the drive

Use a drive with a **FAT32** partition and 300 MB free. Other files there can stay, but not another `bzImage`, `initrd.img` or `cmdline.txt`: those belong to a Linux that already starts from that drive. If it has them, stop and use [the section below](#on-a-drive-that-already-starts-linux).

With the drive mounted at `/media/you/USB`:

```sh
ls /media/you/USB                      # is it the right one? does it have a bzImage?
cp -r build/usb/. /media/you/USB/
sync
diff -r build/usb /media/you/USB       # must not show differences in the files of build/usb
```

Then eject it from the desktop. Cheap card readers have failed; an SSD or hard drive in a USB adapter has worked.

## Step 6. Start it

1. Turn the PS5 off completely. Connect **only** this drive.
2. Start the exploit and the loader as always.
3. The screen may stay black for up to a minute. Then the menu appears and the light turns purple.
4. Connect the drive with your Linux and press **Start**.

If the screen is still black after a minute, hold the power button until the console turns off. Nothing was written to the console. Read `hypervenom/registro` on the drive: it tells how far it got. Remove network addresses and serial numbers before you share it.

## Which Linux can I use?

| System | On a real PS5 |
|---|---|
| Ubuntu 24.04 | Works |
| Ubuntu 26.04, installed with the normal PC kernel | Works |
| Debian 13, Bazzite | Work, as `.img` files on one drive ([how](GUIDE.md#several-systems-on-one-drive)) |
| Another distro with `systemd` on ext4 | Should work, not tested. Tell us |
| btrfs, xfs, encrypted systems, live and installer images | Not yet |

**Why it needs no changes:** HyperVenom starts the system with the PS5 kernel that is already running and lends it the drivers. The generic kernel of the drive is not used on the PS5, and stays there for the PC.

## On a drive that already starts Linux

These scripts change the boot partition of a drive. Make a backup, and confirm the partition with its owner:

| Script | When |
|---|---|
| `sudo scripts/add-direct-to-drive.sh build/usb /dev/sdXN` | The partition has no PS5 boot files. It only adds files |
| `sudo scripts/boot-first.sh build/usb /dev/sdXN` | The partition already starts Linux on the PS5. Its files move to the folder `antes-de-hypervenom`. First put `bazzite-bootc-loader-v3.4.5.elf`, from its authors, in `build/usb` |

Both go back with `--undo /dev/sdXN`.

## Never share

`build/`, the drive's `initrd.img`, the files of `hypervenom/registro`, or `ps5-bt-sync.json`, which some loaders leave on the drive with the Bluetooth keys of the console.
