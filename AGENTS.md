# AGENTS.md: HyperVenom for AI assistants

You are helping someone with **PS5-HyperVenom**, a boot manager that lives in RAM on a PS5 that runs Linux. Read this whole file before you change anything or give instructions. The person may know very little about Linux: explain each step, one at a time, and wait for their answer.

## What it is

**The core idea:** the PS5 kernel and the manager stay in RAM and many systems take turns, from swappable drives, until the console is turned off. Protect this idea in every change.

- The PS5 starts Linux through an exploit and a loader made by other people (see Credits in the README). HyperVenom does **not** replace them.
- HyperVenom is an initramfs. Its `init` stays PID 1 **in RAM** and never calls `switch_root`. Each Linux on a USB drive runs as a **guest** in its own PID and mount namespaces and cgroup, with its own `systemd`.
- When a guest powers off, crashes or loses its drive, the manager kills its cgroup, unmounts what is left and shows the menu again.
- With `hypervenom.keep-kernel=1` the same kernel goes on between guests and `initramfs/lib/keep` tidies it up. Otherwise `initramfs/lib/reload` starts a fresh kernel with `kexec` at each return to the menu.

## Map of the code

| Path | Role |
|---|---|
| `initramfs/init` | PID 1 in RAM |
| `initramfs/lib/manager` | Main loop: menu, actions, guests |
| `initramfs/lib/cartridge` | Runs one guest and cleans up after it |
| `initramfs/lib/subcart` | Several systems as `.img` files on one drive |
| `initramfs/lib/keep`, `reload` | Between guests: tidy the same kernel, or jump to a new one |
| `initramfs/lib/thermal` | **Temperature guard** |
| `initramfs/lib/wifi-test` | Internal Wi-Fi (IW620): load, and `--renew` at each change of system |
| `initramfs/lib/lang` | `t 'English' 'Español' 'Français' 'Deutsch'`: every message in 4 languages |
| `ui/hvui.c` | Graphical menu, plain C, no libraries. `ui/make-assets.py` draws fonts and icons |
| `scripts/build-ramhost-initramfs.sh` | Builds the image from the user's own PS5 initramfs |
| `host/` | Check, install, uninstall and report, on the user's Linux |
| `tests/` | Simulated hardware and QEMU tests |
| `docs/BUILD-USB.md` | **Building a USB drive, step by step, with rules for assistants** |
| `docs/GUIDE.md` | Full manual and status table |

## Rules that keep the console safe (never break them)

1. **The temperature guard is sacred.** Never weaken, skip or delay `thermal`, its limits (warn 88 °C, close the guest 92 °C, power off 97 °C) or the fan returning to automatic. No jump with `kexec` at 80 °C or more, or without a reading.
2. **Never write to a drive without the user asking.** Scanning only reads. Ask before ejecting, formatting or repairing.
3. **Never fake input devices** (gamepads, keyboards) on a running system.
4. **No Sony files, firmware, keys, exploit code or built images** in the repository, in issues or in releases. The image contains firmware that cannot be redistributed: each user builds their own.
5. **The internal Wi-Fi only works without `kexec`**: do not "fix" it by jumping kernels.
6. **Shell is POSIX `sh`** (busybox in the initramfs): no bash-only syntax in `initramfs/`.
7. **Every message for the user goes through `t`** with all four languages.

## Build and test

To make a USB drive that starts HyperVenom, follow [docs/BUILD-USB.md](docs/BUILD-USB.md). To change the code:

```sh
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$(uname -r)" --output build/hypervenom.img
bash tests/manager.sh build/hypervenom.img "/boot/initrd.img-$(uname -r)"   # the whole manager with a small guest
bash tests/keep.sh build/hypervenom.img /boot/vmlinuz-$(uname -r)   # QEMU, a few minutes
python3 tests/ui.py /path/to/hvui /tmp/pictures          # the menu, with simulated screen and input
```

Run the tests that touch what you changed before you say it works. Say plainly what was tested in a virtual PC and what on a real PS5: **never announce something as working on a PS5 if it was not tried on one.**

## Being a good citizen

- Credit authors with a link and their license (README, Credits). Do not copy code from others without its license allowing it and a credit.
- Loaders and kernels are downloaded from their authors, never re-uploaded here.
- Small commits with one purpose, a clear message and an entry in `CHANGELOG.md`.
- Test reports must not contain serial numbers, MAC or IP addresses, names or locations: `host/report.py` removes them.

## Helping a beginner

Start from [docs/EMPIEZA-AQUI.md](docs/EMPIEZA-AQUI.md) (Spanish) or [docs/START-HERE.md](docs/START-HERE.md). Check first: a backup of their drives, a PS5 that already runs Linux, not a PS5 Pro, and `sudo host/check.sh` saying ready. If something smells hot or the fan is silent while the temperature rises, tell them to turn the console off right away.
