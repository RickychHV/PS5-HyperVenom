<p align="center">
  <img src="assets/logo.jpg" alt="HyperVenom logo: a V-shaped emblem with a glowing circuit, wrapped in dark liquid tendrils" width="380">
</p>

<h1 align="center">PS5-HyperVenom</h1>

<p align="center"><b>The brain lives in RAM. The disk is just a cartridge.</b><br>
<i>by Riky.ch</i></p>

<p align="center">
  <img alt="Status: experimental" src="https://img.shields.io/badge/status-experimental-orange">
  <img alt="Platform: PS5 Linux" src="https://img.shields.io/badge/platform-PS5_Linux-003791">
  <img alt="Shell: POSIX sh" src="https://img.shields.io/badge/shell-POSIX_sh-4EAA25">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-blue">
  <img alt="AI ready: AGENTS.md" src="https://img.shields.io/badge/AI_ready-AGENTS.md-8A2BE2">
</p>

> **Tested:** **original PS5, firmware 11.60** · **Ubuntu 24.04 / 26.04** · **Bazzite** · **Debian 13**. **Not for PS5 Pro yet**; Slim is untested.
>
> Source code only: **no Sony firmware and no proprietary binaries**. You build the image locally, on your own console. Do not share the built image.

## 🧬 The method

**Keep one kernel alive in RAM, and the PS5 becomes a multi-system console with swappable drives, for as long as it stays on.**

1. The loader starts the PS5 kernel **once**, with HyperVenom inside its initramfs.
2. HyperVenom stays in RAM as PID 1 and **never hands over to a drive** (no `switch_root`).
3. Each Linux runs as a guest on that kernel, and borrows the PS5 drivers and firmware from RAM.
4. When it closes, or its drive is pulled out, HyperVenom cleans up and the next system can start. Same drive or another one.

Between systems HyperVenom either tidies up the same kernel (`hypervenom.keep-kernel=1`) or starts a fresh copy of it, also from RAM (the default). Neither needs the exploit. Only a power-off or a full restart of the console ends it: then you run the exploit and the loader again. The method is the real contribution here: reuse it in your own project. [How it works in detail](docs/GUIDE.md#how-it-works).

> **El método, en español:** un kernel que vive en la RAM y convierte la PS5 en una consola multisistema con discos intercambiables, mientras no se apague ni se reinicie la consola.

> ### 🐧 Use your Linux the easy way
> **The PS5 kernel is already in HyperVenom.** Install Ubuntu, or another [compatible system](docs/BUILD-USB.md#which-linux-can-i-use), on a USB drive as on any PC. Plug it in, press **Start**, done: no special kernel, no PS5 drivers to install, no fight.
>
> **Usa tu Linux fácil, sin batallar.** El kernel de la PS5 ya va en HyperVenom: instala Ubuntu, u otro [sistema compatible](docs/ARMAR-USB.md#qué-linux-puedo-usar), en un disco USB como en cualquier PC, conéctalo y presiona **Iniciar**.
>
> <sub>You build the HyperVenom image once, from a PS5 that already starts Linux: its kernel and firmware come from there and are not in this repository.</sub>

## 🌟 The big idea

<table>
<tr>
<td width="33%" align="center"><h3>💻 ➜ 🎮</h3><b>Your PC's Ubuntu runs on the PS5</b><br>A normal Ubuntu, installed like on any computer, starts on the PS5 as it is. The PS5 drivers and firmware come from RAM, so the drive needs no PS5 files and still boots on the PC.</td>
<td width="33%" align="center"><h3>🔁</h3><b>Swap systems, same loader</b><br>Run the loader once. Then go from Ubuntu to Bazzite to Debian and back, as many times as you like, without the exploit again.</td>
<td width="33%" align="center"><h3>🔌</h3><b>Just one USB drive</b><br>HyperVenom and all your systems fit on a single drive. Several systems can even live as files on one partition.</td>
</tr>
</table>

> Tested on a real PS5: Ubuntu 26.04 installed with the generic PC kernel and GRUB ran as a guest; Ubuntu, Bazzite and Debian were swapped with one loader run from one SSD. That Ubuntu 26.04 drive had started on a laptop first.

![The menu](assets/screenshots/1-menu.png)

> [!NOTE]
> **An idea, shared.** HyperVenom is offered to the PS5 Linux community as a possible way to fix two everyday problems: a loose cable that crashes the console, and running the exploit again just to change systems. It is not a finished product. Take the idea, improve it, or build it better in your own project.

> 🐣 **New to this?** [Start here](docs/START-HERE.md) · [Empieza aquí (español)](docs/EMPIEZA-AQUI.md) · 💾 [Build the USB drive](docs/BUILD-USB.md) · [Armar la USB (español)](docs/ARMAR-USB.md)

## ⚡ What it does

A small menu that starts before your Linux and **lives in RAM**. Your systems become cartridges you can swap.

| | |
|---|---|
| 🎮 **Pick a system** | Ubuntu, Bazzite, Debian… even several on one drive. Gamepad, mouse or keyboard. |
| 🔁 **Switch without the exploit** | Close a system, you are back in the menu, open another. |
| 🔌 **Survive a loose cable** | The drive disconnects, the console does not crash. The menu waits. |
| 🌡️ **Look after the console** | Temperature guard, fan on automatic, the light of the PS5 tells what is going on. |
| 📶 **Internal Wi-Fi** | Optional, reloaded fresh at each change of system. |
| 🎮 **Wireless DualSense** | Over Bluetooth, without losing its link with the console. Its headphone jack too, optional. |
| 💽 **One SSD, PC and PS5** | The drive stays a normal PC drive: the same Ubuntu 26.04 started on a laptop and on the PS5. |

**It is not** a jailbreak, it does not touch the PS5 system software and it does not replace your Linux loader.

<p align="center"><img src="assets/screenshots/21-systems.png" alt="Several systems on one drive" width="32%"> <img src="assets/screenshots/8-eject.png" alt="Two USB drives, ready to eject" width="32%"> <img src="assets/screenshots/13-map.png" alt="Time zone map" width="32%"></p>

<details>
<summary><b>🧠 How it works, in 20 seconds</b></summary>

```mermaid
flowchart LR
    L[Your Linux loader] --> K[PS5 kernel] --> H["HyperVenom<br/>PID 1, in RAM"]
    H --> M[Menu]
    M --> G["A system on the drive<br/>(a guest)"]
    G -- "power off, crash or cable out" --> M
```

HyperVenom never hands the console over to the drive. Each system runs as a guest with its own `systemd`; when it ends, or its drive vanishes, the menu cleans up and comes back. Details: [the full guide](docs/GUIDE.md#how-it-works).
</details>

## 🔓 Which PS5 do I need?

A **jailbroken PS5 that can run a Linux loader**. HyperVenom does not jailbreak it.

| | |
|---|---|
| **Tested** | Firmware **11.60**, original PS5. It is the only one its author could try |
| **Other firmwares and models** | It depends on the loader, not on HyperVenom. Its authors keep the list: see [PS5 Bazzite Deck](https://github.com/VivaLaVent/ps5-bazzite-deck), whose `.elf` loader was used here, and [ps5-linux-loader](https://github.com/ps5-linux/ps5-linux-loader) |

**En español:** solo necesitas una PS5 liberada que pueda abrir un cargador de Linux. Se probó únicamente en 11.60; las demás compatibilidades las indican los autores del cargador.

## 🚀 Try it

> [!IMPORTANT]
> Testers: read [docs/TESTING.md](docs/TESTING.md) first ([en español](docs/PROBAR.md)). Not for the PS5 Pro yet.

On the PS5, in an Ubuntu or Debian that already starts with a PS5 kernel:

```sh
sudo host/check.sh                                   # 1. is this console ready? (only reads)
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$(uname -r)" --output build/hypervenom.img   # 2. build
sudo host/install.sh build/hypervenom.img            # 3. install (undo: --undo)
hypervenom                                           # 4. start it (save your work first)
```

You build the image yourself: it contains firmware from your own system that cannot be shared. You also need a Linux loader, which you get from its authors (see [Credits](#-credits)). To start HyperVenom straight from a USB drive, follow **[Build a HyperVenom USB drive](docs/BUILD-USB.md)**. Everything else is in **[the full guide](docs/GUIDE.md)**.

## 🛠️ Common problems

- **Drive disconnected:** the console should stay on, but unsaved work is lost. Use **Eject** whenever you can.
- **Drive not showing:** press **Detect USB**.
- **After power off or full restart:** run the exploit and the loader again.
- **Black screen when a system starts:** go back to the menu, choose **Safe 1080p** and start it again (not yet tested on a real PS5).
- **Internal Wi-Fi fails:** go back to the menu and open the system again.
- **Loud fan in the PS5 system after Linux:** shut down, unplug the power, hold the power button for 10 seconds, plug it back in.

## ✅ Tested on a real PS5

Original PS5, firmware 11.60, Linux 7.3.3.

| It works | How it was seen |
|---|---|
| 🧠 **Menu and kernel in RAM** | Started by the loader, with no system on a drive needed. Several returns to the menu in a row |
| 🔁 **Several systems, one loader run** | Ubuntu 24.04, Ubuntu 26.04, Bazzite and Debian 13 |
| 💾 **No USB drive at all** | Started from the internal storage of the console (`/data/PS5/Linux/`) with Ubuntu 24.04 on the internal M.2: [how](docs/GUIDE.md#without-any-usb-drive-from-the-consoles-own-storage) |
| 🔌 **Swapping drives** | Eject one, plug in another, start it. Pulling out the drive at the menu does not crash the console |
| 💻 **Same drive on PC and PS5** | An Ubuntu 26.04 installed for PC started on a laptop, and then on the PS5 |
| 📶 **Internal Wi-Fi** | Turned on by HyperVenom, connected and browsing from Ubuntu 24.04. Optional |
| 🎮 **DualSense over Bluetooth** | Connects with the PS button and keeps its link with the console: gamepad, touchpad, battery, and turning itself off when unused. Tested from Ubuntu 24.04 with the same program that the menu uses; needs a loader that exports the pairings |
| 🎧 **Headphone jack of the wireless DualSense** | Sound heard, tested from Ubuntu 24.04 with [vds](https://github.com/hurryman2212/vds). Optional |
| 🖥️ **Desktop** | GPU acceleration, HDMI, Ethernet, USB keyboard and mouse |
| 🕹️ **Games** | Steam and the Game Mode of Bazzite |
| 🧪 **38 GPU units instead of 36** (experimental) | One of the two GPU parts switched off at the factory, turned on with an option of the ps5-linux kernel: 10 minutes of a heavy game without errors. 40 froze. Every console must test its own: [how](docs/GPU-UNLOCK.md) ([en español](docs/GPU-DESBLOQUEO.md)) |

**Not tested yet, or with problems:** PS5 Pro and Slim, other firmwares, pulling out the drive under a running desktop, plugging in another drive after that (failed once), the automatic reload of the Wi-Fi driver (virtual PC only), and the wireless gamepad and its headphones started by the menu itself.

Every item, honestly marked: [the status table](docs/GUIDE.md#status).

## 📂 The source code

This repository **is** the whole source code of HyperVenom. No binaries, no firmware, no Sony files: you build everything from here.

| Folder | What is inside |
|---|---|
| [`initramfs/`](initramfs) | The manager in RAM (PID 1): menu logic, drives, guests, temperature guard, Wi-Fi, light. POSIX `sh`. |
| [`ui/`](ui) | The graphical menu, plain C with no libraries. |
| [`scripts/`](scripts) | Builds the image, USB drives and multi-system drives. |
| [`host/`](host) | Install, check and report tools for the Linux you already have. |
| [`tests/`](tests) | Tests with simulated hardware and in a virtual PC (QEMU). |
| [`docs/`](docs) | [Build the USB drive](docs/BUILD-USB.md), [full guide](docs/GUIDE.md), [testing](docs/TESTING.md), [help page](docs/ayuda.html). |

## 🤖 Build on it with AI

[`AGENTS.md`](AGENTS.md) explains the project to an AI assistant (Claude, Copilot, Cursor, Codex…): how the pieces fit, the rules that keep the console safe, and how to build and test. Open the repository with your assistant and ask, for example:

- *"Read AGENTS.md and docs/BUILD-USB.md and guide me step by step to build my HyperVenom USB drive."*
- *"Explain how HyperVenom closes a guest when its drive is pulled out."*
- *"Add Italian to the menu, following AGENTS.md."*
- *"Port the temperature guard to my own PS5 project."*

## 🤝 Contributing

The most useful help is a **test report**: [docs/TESTING.md](docs/TESTING.md). `sudo host/report.py > my-report.txt` gathers the logs without serial numbers, addresses or names. Read it before you share it. For code, see [CONTRIBUTING.md](CONTRIBUTING.md).

## 🙏 Credits

HyperVenom builds on the PS5 Linux community's work. Without these people there would be no Linux to start:

- [ps5-linux](https://github.com/ps5-linux): the loader, the kernel patches, the images and the IW620 Wi-Fi driver. The loader's own [credits](https://github.com/ps5-linux/ps5-linux-loader#credits) name everybody behind it, among them theflow, c0w, fail0verflow, flatz, cragson, SpecterDev and john-tornblom (PS5 SDK).
- [gzimbric](https://github.com/gzimbric): the port of the [loader](https://github.com/gzimbric/ps5-linux-loader) to firmware 11.60, which starts the console HyperVenom is made on, its builds for other file sizes, and the [Ubuntu 24.04 image](https://github.com/gzimbric/ps5-linux-image).
- [Sonic (soniciso1)](https://github.com/soniciso1): the high-firmware loader work that the 11.60 port builds on.
- [VivaLaVent](https://github.com/VivaLaVent/ps5-bazzite-deck): PS5 Bazzite Deck, its Bluetooth fixes and its loader patches.
- [ps5-linux-patches](https://github.com/ps5-linux/ps5-linux-patches): the `amdgpu.ps5_cu_unlock` option of the kernel, used by the [GPU unit test](docs/GPU-UNLOCK.md).
- rmuxnet: the Linux 7.3 patches for the PS5 (the GitHub profile was no longer online on 2026-12-14).

The gamepad without a cable stands on:

- [ps5-linux-patches, `bluetooth/ps5-bt-sync`](https://github.com/ps5-linux/ps5-linux-patches/tree/HEAD/bluetooth), contributed by [Slip-Up](https://github.com/Slip-Up): the export of the console's pairings, its file format and the way to hand them to BlueZ. `initramfs/lib/bluetooth` is our own program for that format.
- [BlueZ](https://www.bluez.org) (GPL-2.0-or-later) and [D-Bus](https://www.freedesktop.org/wiki/Software/dbus/) (AFL-2.1 or GPL-2.0-or-later): their unmodified programs are packed into the image.
- [vds](https://github.com/hurryman2212/vds) (MIT) by Jihong Min, with the headphones and microphone contributed by TechAntohere, based on [DS5Dongle](https://github.com/awalol/DS5Dongle): the headphone jack without a cable. Ours are only the two changes in `patches/vds-*.patch` (volume limit and steady pace).
- Sony's `hid-playstation` driver, part of the Linux kernel (GPL-2.0-or-later): the touchpad, the battery and the rumble.

The menu itself uses:

- [DejaVu fonts](https://dejavu-fonts.github.io) ([free license](https://dejavu-fonts.github.io/License.html), based on Bitstream Vera): `ui/make-assets.py` draws their letters into `ui/assets.h`, so the menu needs no font library.
- [Natural Earth](https://www.naturalearthdata.com) 1:110m land (public domain): the world map of the clock, in `assets/world.geojson`.
- The [IANA time zone database](https://www.iana.org/time-zones) (public domain): the cities and rules of the map.

The HyperVenom logo and name are by Riky.ch. Everything else in this repository is our own work under the MIT license; whatever comes from others is listed here, with its license. If we missed you, please open an issue and we will fix it.

## ⚖️ Legal

- This project is not affiliated with, endorsed by or sponsored by Sony Interactive Entertainment. "PlayStation" and "PS5" are trademarks of their respective owner.
- This repository contains **no** Sony binaries, firmware, keys or exploit code. Do not attach any to issues or pull requests.
- The scripts are MIT licensed. The Linux kernel and the tools packed into an initramfs keep their own licenses, so anyone redistributing a built image must comply with them, including the GPL.
- Modifying a console may void its warranty or breach its terms of service. You do so at your own risk.
- **Risks.** HyperVenom runs on top of other projects and inherits their risks: the exploit and the Linux loader that start the console, the PS5 kernel and its drivers, and each system you start. Those belong to their authors; read their warnings too. HyperVenom adds its own experimental parts (it starts kernels with `kexec`, sets the fan to automatic, mounts and ejects drives), and the [status table](docs/GUIDE.md#status) says which of them were tested on a real PS5. It comes without any warranty (MIT license): back up your drives.
