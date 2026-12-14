# Start here 👋

New to this? This page explains, without jargon, **what HyperVenom is for and how to use it**. [En español](EMPIEZA-AQUI.md).

## What is it for?

If you already run Linux on your PS5, this has probably happened to you:

- 😩 **The USB cable moved** and the console froze. Power off, run the whole exploit again.
- 😩 **You want to switch systems** (Ubuntu to Bazzite, say) and have to power off and run the exploit again.

HyperVenom puts a **menu in the PS5's RAM**, not on the drive. So:

- ✅ If the cable moves, the console **does not crash**: you are back in the menu, plug it in again.
- ✅ To switch systems, **power one off and pick another** in the menu. No exploit again.
- ✅ It watches the **temperature** and keeps the fan on automatic.
- ✅ **Your PC's Ubuntu works on the PS5** as it is: the PS5 drivers come from RAM.
- ✅ **Run the loader once** and switch systems as often as you like.
- ✅ **Everything fits on one USB drive**: HyperVenom and all your systems.

Think of the PS5 as a cartridge console: **HyperVenom is the console, each Linux drive is a cartridge.**

## What do I need?

- [ ] A PS5 that already boots Linux. Only tested on an **original PS5** (firmware 11.60); the Slim is untested and the Pro does not work yet.
- [ ] A USB drive with Ubuntu or Debian that already works on your PS5.
- [ ] A **backup** of that drive. Always.
- [ ] A USB keyboard and a DualSense on a cable.
- [ ] 30 minutes and some patience.

## How do I use it? Step by step

Everything happens **on the PS5, inside your Ubuntu**, in a **Terminal** (find it in the applications menu). Copy each line, paste it with `Ctrl+Shift+V` and press Enter.

**1. Download HyperVenom**

```sh
git clone https://github.com/RickychHV/PS5-HyperVenom.git
cd PS5-HyperVenom
```

**2. Check that your console is ready.** It only reads:

```sh
sudo host/check.sh
```

If it says `NOT READY`, stop and read what it explains.

**3. Build your image.** It takes a few minutes:

```sh
scripts/build-ramhost-initramfs.sh --base "/boot/initrd.img-$(uname -r)" --output build/hypervenom.img
```

**4. Install it.** Nothing of your system is deleted:

```sh
sudo host/install.sh build/hypervenom.img
```

**5. Save your work and start the menu:**

```sh
hypervenom
```

Your Ubuntu closes and the HyperVenom menu appears. 🎉

## In the menu

| I want to… | I do… |
|---|---|
| Open a system | Pick it and press **Start** (or ✕ on the gamepad) |
| Go back to the menu | Power the system off as usual, or open its HyperVenom icon |
| Take a drive out | **Eject** ⏏ and wait for the orange light |
| Change language or time | Top right |
| Turn the PS5 off | **Power off** |

**The PS5 light tells you what is going on:** purple = menu · blue breathing = wait, do not unplug · white = a system is running · orange = you can unplug the drive · pink, fast = something failed, look at the screen.

## If something goes wrong

- **Black screen:** wait one minute, then hold the power button until it turns off. Start Linux as usual.
- **I want it gone:** `sudo host/install.sh --uninstall` and everything is as before.
- **Hot smell, or a silent fan:** turn the console off right away.

## Stuck? Ask an AI 🤖

Open this folder with your AI assistant (Claude Code, Copilot, Cursor…) and write:

> *Read AGENTS.md and guide me step by step to install HyperVenom on my PS5. I know very little about Linux.*

[`AGENTS.md`](../AGENTS.md) explains the project and its safety rules to the assistant, so it helps you without putting your console at risk.

## Strange words, explained

| Word | What it is |
|---|---|
| **Exploit / loader** | What lets the PS5 start Linux. Not part of HyperVenom: get it from its authors |
| **Kernel** | The heart of Linux, the part that talks to the PS5 hardware |
| **RAM** | The fast memory of the console. What lives there does not depend on the drive |
| **Image (initramfs)** | The package with HyperVenom that is loaded into RAM. You build it in step 3 |
| **Guest / cartridge** | Each Linux you open from the menu |
| **Subcartridge** | A system kept as an `.img` file, to have several on one drive (a bit slower) |

Want every detail? Read the [full guide](GUIDE.md).
