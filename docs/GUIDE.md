# HyperVenom: the full guide

Everything about how HyperVenom works, how to install it and what has been tested. The short version is the [README](../README.md).

## Why

On a typical PS5 Linux setup, the root filesystem lives on an external USB drive and PID 1 runs from it. That has two costs:

1. **A loose cable can take the system down.** When the drive vanishes, PID 1 can no longer page in its own code. If it dies, the kernel panics (`Attempted to kill init!`) and you have to go through the whole exploit chain again.
2. **The drive is tied to the console.** The kernel, boot files and distro are mixed together, so the same SSD is awkward to use on a PC.

HyperVenom keeps a tiny manager in RAM as the real PID 1 and treats every distro as a guest that can come and go.

## How it works

```mermaid
flowchart TD
    subgraph PC["On a PC"]
        UEFI[UEFI] --> GRUB[GRUB] --> GEN[Ubuntu generic kernel]
    end

    subgraph PS5["On a PS5"]
        LOADER[Linux loader payload] --> KERNEL[PS5 kernel]
        KERNEL -. "optional kexec to a newer PS5 kernel" .-> KERNEL
        KERNEL --> HOST["HyperVenom manager<br/>PID 1, in RAM"]
        HOST --> MENU[Distro menu]
        MENU --> NS["Guest: own PID and mount namespaces<br/>guest systemd is PID 1 inside"]
        NS -- "power off, reboot or crash" --> CLEAN[Stop guest and detach mounts]
        NS -- "USB unplugged" --> CLEAN
        CLEAN --> MENU
    end

    SSD[("Portable Ubuntu SSD")]
    GEN --> SSD
    NS --> SSD
```

| Concern | Approach |
|---|---|
| Surviving a lost drive | The manager never calls `switch_root`. Its binaries, kernel modules and firmware all live in the initramfs. |
| Running a full desktop | `systemd` must be PID 1, so a plain `chroot` is not enough. Each guest gets its own PID and mount namespaces. |
| Cleaning up | The guest runs in its own cgroup. The manager kills that cgroup, then lazily unmounts what is left. |
| PC and PS5 on one SSD | Everything specific to the PS5 lives in RAM. The manager lends its modules, firmware and device settings to the guest with bind mounts, so a normal PC disk needs no PS5 files. |
| Detecting the machine | DMI product name (`PlayStation 5`), not `uname -r`: current PS5 kernels report a plain version such as `7.3.3`. |

### What unplugging really means

The goal is that the **console** survives, not the **session**:

- Every program running from the drive is killed, and unsaved work is lost.
- Writes that had not reached the drive are lost. The filesystem needs a journal replay or `fsck` on its next mount.
- A GPU or USB driver fault can still hang the kernel. No userspace manager can prevent that.

Use the menu to eject a drive whenever you can.

### What belongs in RAM

A normal PC disk knows nothing about the PS5, so the manager must provide:

| Piece | Today | Planned |
|---|---|---|
| Fan control | Built into the 7.3.3 kernel, temperature driven | Refuse to start on kernels without it |
| GPU, USB storage, keyboard | Drivers and firmware in the base initramfs | Same |
| HDMI link wake-up | In the manager | Same |
| Ethernet (`mts`) | Shipped in the image | Same |
| HDMI audio, Bluetooth, gamepads | Shipped in the image and lent to the guest | Same |
| Internal Wi-Fi | Optional (`hypervenom.wifi-test=1` with `hypervenom.keep-kernel=1`), renewed at each change of system | Its firmware cannot be redistributed: you build the image yourself |

### Looking after the user and the console

- **Temperature.** The fan curve is part of the PS5 kernel, so it works with any distro. A guard in RAM also returns the fan to automatic if a guest took it over, warns on the guest's desktop at 88 °C, closes the guest at 92 °C after giving 20 seconds to save, and powers off at 97 °C. Guests do not start on a kernel without the fan and temperature sensors.
- **Sensors.** The guard reads the temperature from the chip, not from the power controller: on PS5 kernels older than 9 December 2026, programs that read every `ps5_fan` sensor all the time are [reported](https://github.com/ps5-linux/ps5-linux-patches/issues/76) to turn the console off. For the same reason `lm-sensors` and `fancontrol` do not start in guests.
- **Filesystems.** Looking for systems never writes to a drive. Before a guest starts its filesystem is checked, and only safe repairs are made. Hibernated systems are refused. Drives are always unmounted and flushed before the menu returns.
- **Eject.** Every USB drive has an eject button. The menu stays on the screen meanwhile. It refuses if the drive is in use, then flushes it, lets go of it and stops its motor. The adapter stays alive and is watched: put another drive in it and it shows up by itself.
- **The drive of HyperVenom.** Once everything is in RAM, a HyperVenom-only USB drive is ejected by itself, so that its port or adapter is free. This needs `hypervenom.log=USB`, and does not happen if there is a system on that drive.
- **Its own kernel.** If a system brings a PS5 kernel, the menu asks which one to use: the one of HyperVenom, or its own. With its own it starts as always, through kexec, and HyperVenom ends there.
- **Detect USB.** If a drive does not show up, this button restarts USB connections that give no disk, ports that look empty and USB controllers that the kernel gave up on ("HC died"). A drive that gives no disk is then used without UAS, which many adapters do badly. It never touches a drive that works, and only acts when you press it.
- **Twin drives.** A system finds its partitions by name. If another connected drive has the same names, as a clone does, the system is not started and the menu asks you to eject one of them. If the twin arrives later, the desktop shows a warning.
- **Safe 1080p.** If a system stays black, come back to the menu, choose this button and start it again. The kernel then believes that the screen only knows 1920x1080 at 60 Hz. It goes back by itself unless you confirm that you can see it, and nothing is written to the drive.
- **Screen and sound of the guest.** The desktop does not turn the screen off when idle, as it may not come back (GNOME and KDE). A DualSense on a cable does not take the sound away from the TV, unless you choose it (WirePlumber).
- **Drives it cannot run.** Plugging in a drive with Windows, or with nothing to boot, shows a notice that says why and what to do. The drive is only read.
- **Asking first.** The `hypervenom` command and its icon in the applications menu remind the user to save, and cancel by default. A new drive is offered, never started by itself.
- **The drive stays a normal PC drive.** Drivers, settings and commands are lent from RAM. Only empty placeholder files are created, and they are removed when the guest closes normally.

### The light of the PS5

It tells what is going on even if the screen is blank. While it breathes, do not unplug the drive.

| Light | Meaning |
|---|---|
| Purple | The menu is waiting |
| Blue, breathing | Wait: a system or a drive is starting, closing or stopping |
| White | A system is running |
| Orange | The drive was ejected: you can unplug it |
| Orange, breathing | Too hot (88 °C or more) |
| Pink, breathing fast | Something failed: look at the screen |

`hypervenom.light=off` on the kernel command line leaves the light alone.

The internal Wi-Fi (IW620) is blocked in the systems you start, because its chip stops answering after a kernel jump. On the kernel that the loader started it does work: `hypervenom.wifi-test=1` turns it on from HyperVenom, and `hypervenom.keep-kernel=1` avoids the jumps. Its firmware can hang when it reconnects, so HyperVenom reloads the driver at each change of system: if the Wi-Fi fails inside a system, go back to the menu and open it again. `hypervenom.internal-wifi=1` lets the systems load the driver themselves.

### What it does not do

- It does not jailbreak the console or replace a Linux loader. You still need one after every cold boot.
- It is not a hypervisor. Guests share one kernel and are **not** a security boundary.
- It does not run PS5 system software alongside Linux.

## Quick start

> **Testers: read [docs/TESTING.md](TESTING.md) first** ([en español](PROBAR.md)). It has the risks, the order of the tests and what to do if the screen stays black. Not for the PS5 Pro yet.

All of this runs on the PS5, in an Ubuntu or Debian on ext4 that already starts with a PS5 kernel.

**1. Check the console.** Only reads:

```sh
sudo host/check.sh
```

**2. Build the RAM manager** from your own PS5 initramfs. There is no ready-made image, because it contains firmware from your system that may not be redistributable. Do not publish yours.

```sh
mkdir -p build
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$(uname -r)" --output build/hypervenom.img
```

**3. Install it.** Your boot partition is not touched, and a restart of the console brings everything back as it was:

```sh
sudo host/install.sh build/hypervenom.img
sudo ps5-hypervenom --load-only && sudo kexec -u    # only checks that the kernel accepts it
```

**4. Start it.** Save your work first, it closes this system:

```sh
hypervenom
```

To go back: `sudo host/install.sh --undo` returns to the previous image, and `--uninstall` removes everything.

The menu speaks Spanish (default), English, French and German: choose at the top right, or with `hypervenom.lang=en` on the kernel command line. The clock next to it opens a world map to choose the time zone, which the systems you start will then use as their own. `hypervenom.ui=text` gives a plain text menu, and `hypervenom.verbose=0` hides the messages while it starts.

**With a gamepad only.** The left stick moves the pointer, the d-pad jumps between options, cross chooses and circle goes back. Use a DualSense on a USB cable: the menu never pairs it. If your loader exports the pairings of the console, a DualSense also connects over Bluetooth with the PS button, and stays linked to the console. To come back to the menu, power off the system or open its HyperVenom icon: no button of the gamepad closes it.

**Automatic start.** After `hypervenom`, the first menu counts down 15 seconds and returns to the system you came from. Any touch stops it. To change the seconds, or `0` for never: `echo 0 | sudo tee /etc/hypervenom-autostart`. Other drives are never started by themselves.

> The gamepad, Safe 1080p and the recovery of USB controllers pass simulated tests; they have not been confirmed on a real PS5 yet. The [status table](#status) has the details.

### Several systems on one drive

A drive can carry several systems as files, `cartuchos/NAME.img`, on an ext4 partition. The menu then shows a **Systems** button next to Eject. Each file keeps its own programs and settings, and only takes the space that it uses.

> **Warning: a system in a file is slower than one on its own partition.** Every read goes through two file systems (the one inside the `.img` and the one of the partition), and the RAM may keep two copies of the same data. It shows when the system starts, opens programs or loads games; what is already in memory runs at the same speed. On a real PS5 (2026-12-14) Ubuntu 24 on its own partition felt faster and smoother than the Debian and Bazzite files. For the system you use most, give it a partition.

![Several systems on one drive](../assets/screenshots/21-systems.png)

To copy an installed Linux (ext4) into one. The original is only read:

```sh
sudo scripts/make-subcart.sh /dev/sdX2 /mnt/drive "My Ubuntu" 40
```

They only run on the PS5, through HyperVenom: a PC cannot start them.

## Compatibility

| Component | Requirement |
|---|---|
| Console | Any PS5 that can already boot Linux. Firmware support depends on your loader, not on HyperVenom. |
| Loader | Must accept a custom initramfs. Some loaders only accept files of an exact size; on those, boot the stock image and `kexec` from it. |
| PS5 kernel | `CONFIG_PID_NS`, `CONFIG_CGROUPS`, `CONFIG_TMPFS`, `CONFIG_DEVTMPFS`; `CONFIG_KEXEC` for the kexec route. USB storage and ext4 built in or included in the initramfs. |
| Portable distro | Ubuntu 24.04 is the first target. |

**Known limits of other models**, from reports of the community; HyperVenom has not been tried on them:

- **PS5 Pro:** `kexec`, which starts HyperVenom, is [reported](https://github.com/VivaLaVent/ps5-bazzite-deck/issues/88) to leave the screen off. Until somebody finds out why, expect it not to work.
- **PS5 Slim with MediaTek Bluetooth:** the internal Bluetooth [may not come back](https://github.com/VivaLaVent/ps5-bazzite-deck/issues/36) after `kexec`. Use a gamepad and a keyboard on a cable.
- **Loud fan in the PS5 system after Linux:** old kernels left their fan settings behind. The [community fix](https://github.com/VivaLaVent/ps5-bazzite-deck/issues/50) is to shut down, pull the power cable, hold the power button for 10 seconds and plug it in again.

### A USB drive only for HyperVenom

> Step by step, also for AI assistants: [BUILD-USB.md](BUILD-USB.md) ([en español](ARMAR-USB.md)). This is the summary.

`scripts/build-usb.py` prepares the files for a FAT32 drive that starts HyperVenom without an installed Linux. Other files on the drive can stay.

```
scripts/build-usb.py build/hypervenom.img /boot/vmlinuz-7.3.3 /boot/efi /boot/initrd.img-7.3.3 build/usb
```

Copy the contents of `build/usb` to the root of the drive. Turn the console on with only that drive connected and send the same ELF as always. The screen stays black until the menu appears; then connect the drive with your Linux.

Each session leaves a log in `hypervenom/registro`, with the messages of the kernel, the disks and the network addresses of the console: read it before you share it. `puente.txt` there tells how far the first step got.

#### Without the bridge

With a loader that takes files of any size, the loader can start HyperVenom itself: one kernel less to start, and 118 MB instead of 182 MB on the drive.

```
scripts/build-usb-direct.py build/hypervenom.img /boot/vmlinuz-7.3.3 /boot/efi build/usb-direct
```

The kernel and the image may take 160 MiB together. Loaders to look at: the [PS5 Bazzite Deck](https://github.com/VivaLaVent/ps5-bazzite-deck) one, or a "bounded" 11.60 build of [gzimbric](https://github.com/gzimbric/ps5-linux-loader/releases/tag/firmware-11.60-dma-e820-bounded-run21). Get the loader from its authors: it is not part of HyperVenom. A loader that exports the Bluetooth pairings of the console leaves their keys on the drive, in `ps5-bt-sync.json`: never share that file. **It has started on a real PS5** (11.60) with the PS5 Bazzite Deck loader.

#### Without any USB drive: from the console's own storage

The PS5 Bazzite Deck loader 3.4.5 also looks for its files in `/data/PS5/Linux/`, on the internal storage of the console, when no USB drive has them. Copy the same four files from `build/usb` there (`bzImage`, `initrd.img`, `cmdline.txt`, `vram.txt`) with an FTP client, through an FTP server running on the jailbroken console, and HyperVenom starts with nothing plugged in. Other loaders may only read USB drives: check with their authors.

It goes well with a Linux on the internal M.2. Prepare the M.2 with `m2_init` from [ps5-linux-tools](https://github.com/ps5-linux/ps5-linux-tools) (it erases the M.2, and the PS5 can no longer use it for games), then copy your system to it as ext4 with its own label. In `cmdline.txt`, change `hypervenom.log=USB` to `hypervenom.log=UUID=<the M.2 partition>`, so the logs go to the M.2, and if the line has a `root=`, point it at the M.2 too.

- If a USB drive with the four files is connected, the loader prefers it. Keep one as a rescue.
- After you update the kernel or HyperVenom, copy the files to `/data/PS5/Linux/` again.
- If nothing starts, the loader leaves its reason in `/data/linuxdebug/loader.log`.

**It has started on a real PS5** (11.60, PS5 Bazzite Deck loader 3.4.5): the menu, Ubuntu 24.04 on the M.2 and the internal Wi-Fi, with no USB drive connected. The kernel took 28 s, counting the wait at the menu, and Ubuntu 6 s more; from a USB SSD it was 53 s and 7 s.

**First test target:** original PS5, firmware 11.60, Linux 7.3.3 started through `kexec`. Reports from other setups are welcome once there is something to test.

## Status

| Milestone | State |
|---|---|
| Manager boots to a menu from RAM through `kexec` | **Works on a PS5** (text menu) |
| Survives unplugging the drive at the menu | **Works on a PS5** (46 s without the drive) |
| Hand-off to the stock boot | **Works on a PS5** |
| Graphical menu | **Works on a PS5**; the gamepad is only tested with simulated input |
| A new drive is detected and offered | **Works on a PS5** |
| Ubuntu 24.04 runs as a guest, on a text console | **Works on a PS5** |
| Swap drives: eject, unplug, plug another, start it | **Works on a PS5** (two drives, both ways) |
| Back to the menu when the guest shuts down | **Works on a PS5**, filesystem unmounted cleanly |
| Back to the menu with `hypervenom` | **Works on a PS5**, typed in a terminal on the guest's desktop |
| Survives pulling out the drive of a running guest | **Works on a PS5** once, on a text console |
| Another drive can be plugged in after that | **Failed on a PS5**: not recognized, then a blank screen. Cause unknown |
| "Detect USB" button and `diag` | Finds an ejected drive again **on a PS5**; the rest is tested with a simulated `/sys` |
| HyperVenom-only USB drive | **Works on a PS5** (a hard drive in a USB adapter); failed with a card reader |
| Started by the loader, without the bridge | **Works on a PS5** (11.60, PS5 Bazzite Deck loader 3.4.5) |
| Started with no USB drive, from `/data/PS5/Linux/`, with Linux on the internal M.2 | **Works on a PS5** (11.60, PS5 Bazzite Deck loader 3.4.5) |
| Another drive in the same adapter | Eject, watch and restart **work on a PS5** with an ASM115x adapter; a real swap is not tested yet |
| The drive of HyperVenom is ejected by itself | Tested in simulation |
| Starting a system with its own PS5 kernel | Tested in simulation |
| Messages on the screen while it starts | Tested in simulation |
| Safe 1080p, USB controller recovery | Tested with a simulated `/sys`, not yet on a PS5 |
| Sound stays on the TV, screen stays on | Settings tested one by one, not yet with a real gamepad |
| Temperature guard | Tested with simulated sensors |
| Ejecting drives | **Works on a PS5** (two USB drives) |
| A new kernel at every return to the menu | **Works on a PS5**, several times in a row |
| Several systems on one drive | **Works on a PS5**: Bazzite, with its desktop and its Game Mode, and Debian 13 |
| Ubuntu 26.04 as a guest | **Works on a PS5**, 23 minutes the longest session on record |
| All PS5 drivers from RAM | **Works on a PS5**: GPU, HDMI audio device, Ethernet, Bluetooth, USB input |
| Internal Wi-Fi, loaded by HyperVenom | **Works on a PS5** (11.60, `keep-kernel`); a hung chip was revived by reloading the driver by hand. The automatic reload at each change of system is tested in a virtual PC only |
| Notices for Windows and non-bootable drives | Tested in simulation |
| Light codes | The effects **work on a PS5**; the codes are only tested in simulation |
| Clock and time zone map | Tested in simulation |
| Guest desktop (GNOME on Wayland) with GPU acceleration | **Works on a PS5**; sound and gamepad not checked by ear and hand yet |
| Survives unplugging the drive under a desktop | Not tested |
| Live and installer images, btrfs, xfs | Recognized, cannot run yet |
| Encrypted systems | Recognized, cannot run: the 7.3.3 kernel has no `dm-crypt` |
| Same drive boots on PC and PS5 | **Works**: an Ubuntu 26.04 drive, on a laptop and on a PS5 |
| DualSense over Bluetooth, without pairing it again | **Works on a PS5** from Ubuntu 24.04, with the same `lib/bluetooth`; started by the menu itself, not confirmed |
| Headphone jack of the wireless DualSense | **Works on a PS5** from Ubuntu 24.04 with `vds`; from the image, not tested |
| 38 or 40 GPU units with `amdgpu.ps5_cu_unlock` ([guide](GPU-UNLOCK.md)) | **Experimental**, one PS5: 38 (one pair) held 10 minutes of a heavy game, 40 froze. Depends on each console |

## Repository layout

```text
PS5-HyperVenom/
├── AGENTS.md             # for AI assistants: map, safety rules, tests
├── initramfs/
│   ├── init              # RAM manager, PID 1
│   └── lib/              # menu, drives, guests, temperature guard, light, clock, eject
│       └── guest-run/    # settings lent to the guest through its /run
├── ui/
│   ├── hvui.c            # graphical menu, plain C with no libraries
│   └── make-assets.py    # draws its fonts, icons and logo
├── bridge/init           # first step of a HyperVenom-only USB drive
├── scripts/
│   ├── build-usb.py      # files of a HyperVenom-only USB drive
│   ├── make-safe-edid.py # the identity of the "Safe 1080p" screen
│   └── build-ramhost-initramfs.sh
├── host/
│   ├── check.sh          # is this console ready? Only reads
│   ├── report.py         # a test report without personal data
│   ├── install.sh        # installs the image and the "hypervenom" command, undo, uninstall
│   └── ps5-hypervenom    # starts the manager with kexec
├── tests/
│   ├── ui.py             # the menu, with simulated screen and input
│   ├── manager.sh        # the whole manager with a small guest, no root needed
│   ├── detect.sh         # the "Detect USB" button
│   ├── light.sh          # the light codes
│   ├── clock.sh
│   ├── host.sh           # the programs of host/
│   ├── subcart.sh        # several systems on one drive
│   ├── reload.sh         # a new kernel after each system, in QEMU
│   ├── wifi-block.sh     # the internal Wi-Fi stays off
│   ├── usbwatch.sh       # another drive in the same adapter
│   ├── ownkernel.sh      # starting a system with its own kernel
│   ├── twins.sh          # drives with the same names
│   ├── bridge.sh         # the HyperVenom-only USB drive (needs sudo)
│   ├── log.sh            # its log (needs sudo)
│   ├── screen.sh         # the "Safe 1080p" button
│   ├── thermal.sh        # the temperature guard
│   ├── scan.sh           # which drives are taken for Windows
│   └── eject.sh
├── docs/
│   ├── BUILD-USB.md      # a USB drive, step by step (ARMAR-USB.md, in Spanish)
│   ├── TESTING.md        # guide for testers (PROBAR.md, in Spanish)
│   └── ayuda.html        # the help of the menu, as a page
├── assets/               # logo, screenshots, world map (Natural Earth, public domain)
├── LICENSE
└── README.md
```

## Logs

With `hypervenom.log=USB`, the logs go to the HyperVenom-only USB drive.

Add `hypervenom.log=LABEL=<root label>` to the kernel command line and the manager saves its events, a hardware snapshot and the kernel log to `/var/log/hypervenom/` on that disk. The first save happens before the menu, so there is a record even if the screen stays black. Without the option, nothing is written.

## Contributing

The most useful contributions are test reports: follow [docs/TESTING.md](TESTING.md). `sudo host/report.py > my-report.txt` gathers the logs without serial numbers, addresses or names. Read it before you share it.
