# GPU: 36, 38 or 40 compute units (experimental)

> [!WARNING]
> **This is a test, not a feature.** It turns on parts of the GPU that the factory switched off, maybe for a reason. It can hang the GPU, and every console is different. Do it only if you can force the console off, start the loader again and undo it, as explained below. At your own risk. [En español](GPU-DESBLOQUEO.md).

The GPU of the PS5 has **40 compute units (CU)**, built in pairs called WGPs (one WGP = 2 CU). From the factory only **36** are on: two WGPs are switched off, and **which two changes from one console to another**. The kernel of [ps5-linux](https://github.com/ps5-linux/ps5-linux-patches) has an option, `amdgpu.ps5_cu_unlock`, that turns them back on for testing. HyperVenom only passes the option along: the kernel it keeps in RAM and the systems it starts inherit the same line of `cmdline.txt`.

It depends on luck, like tossing two coins:

| Your console | Result |
|---|---|
| Both extra WGPs are good | **40 of 40** |
| Only one of them is good | **38**: keep the good one, switch the bad one off again |
| Neither is good | Stay at **36** (the normal value) |

## What a bad WGP looks like

The game or desktop freezes, and the kernel log shows:

```
amdgpu: ring gfx_0.0.0 timeout
```

The PS5 kernel does not recover the GPU, so the screen stays frozen. Hold the power button until the console turns off, then start the exploit and the loader again. The system of the PS5 is not touched: the option lives only in the `cmdline.txt` of Linux.

## Before you start: keep a way back

**Never put an untested value in the only place your console starts from.** Put it on a USB drive, and keep the normal files somewhere else:

- **Recommended:** leave `/data/PS5/Linux/` (or your main drive) with the normal `cmdline.txt`, and test on a USB drive that has its own copy of the four loader files. The PS5 Bazzite Deck loader prefers a USB drive when one is plugged in, so to go back you unplug the USB drive and start again.
- Before you change a `cmdline.txt`, keep a copy of it, for example `cmdline-36cu.txt`, next to it.
- If a bad value ends up in `/data/PS5/Linux/`, plug in a USB drive with the normal files, or put the copy back by FTP from the system of the PS5.

Each value is a new start of the loader: to change it, edit `cmdline.txt`, turn the console off completely and start again.

## Step by step

All options go at the end of the one line of `cmdline.txt`.

**1. Try 40.** Add:

```
amdgpu.ps5_cu_unlock=3
```

Start Linux and check:

```sh
sudo dmesg | grep -E 'active_cu_number|ps5-40cu-enable'
```

It should say `active_cu_number 40`. Then play something heavy for **at least 10 minutes**, with this running in a terminal:

```sh
sudo dmesg -w | grep -i 'ring.*timeout'
```

If nothing shows up, you are one of the lucky ones: keep 40. If it freezes, go on.

**2. Find your two extra WGPs.** The `ps5-40cu-enable` lines show, for each part of the GPU (`se`, `sh`), the value it had from the factory (`CC=` before the arrow):

| First `CC=` value | Extra WGP in that part |
|---|---|
| `0xffe00000` | none, it was already full |
| `0xffe10000` | WGP 0 |
| `0xffe20000` | WGP 1 |
| `0xffe40000` | WGP 2 |
| `0xffe80000` | WGP 3 |
| `0xfff00000` | WGP 4 |

You should find two of them. On the test console they were `se=0 sh=1` WGP 4 and `se=1 sh=1` WGP 3.

**3. Try 38, one WGP at a time.** Keep `amdgpu.ps5_cu_unlock=3` and switch off **one** of the two with `amdgpu.disable_cu=SE.SH.WGP` (on this GPU the last number counts WGPs, not single CUs). On the test console:

| Test | Options | Switches off | Keeps |
|---|---|---|---|
| Pair 1 | `amdgpu.ps5_cu_unlock=3 amdgpu.disable_cu=1.1.3` | se 1, sh 1, WGP 3 | se 0, sh 1, WGP 4 |
| Pair 2 | `amdgpu.ps5_cu_unlock=3 amdgpu.disable_cu=0.1.4` | se 0, sh 1, WGP 4 | se 1, sh 1, WGP 3 |

Use your own numbers from step 2. Check for `active_cu_number 38`, and play the same heavy game for 10 minutes with the same terminal open. Try the other one too: if one pair holds and the other freezes, you found the bad WGP.

**4. Keep the result.** When a value holds up, copy that `cmdline.txt` to where your console normally starts from (for example `/data/PS5/Linux/` by FTP), keeping the copy of the old one. If no value holds up, remove the options and stay at 36.

To see the count while a system runs, without the boot log:

```sh
RADV_DEBUG=info vulkaninfo --summary | grep -E 'num_cu|cu_mask'
```

## How it was done, and what it gains

On the test console, step by step:

1. **40 first.** It started fine (`active_cu_number 40`), and light work ran. Titanfall 2 froze the GPU after about 40 seconds, twice, at 57 °C: not heat, a WGP that does not hold up.
2. **Reading the factory values.** The `ps5-40cu-enable` lines showed the two extra WGPs: `se=0 sh=1` WGP 4 and `se=1 sh=1` WGP 3.
3. **Two coins.** Two starts were prepared, each one keeping only one of them. Pair 1 started with `active_cu_number 38`, and the same game ran 10 minutes without a single timeout. The suspect is the other WGP (`se=1 sh=1` WGP 3).
4. **Kept.** The `cmdline.txt` with pair 1 was copied by FTP to `/data/PS5/Linux/`, with the old one kept as a copy. The console now starts with 38, with no USB drive, and the Vulkan driver reports `num_cu = 38`.

**What it gains:** 2 more compute units, 38 instead of 36, about **5.6 % more GPU units** at the same clock. That is the ceiling: frames per second were not measured, and a game limited by the processor, the memory or the clock may gain less, or nothing. Measure your own games before and after.

## Tested on a real PS5

One console only: original PS5, firmware 11.60, Linux 7.3.3 (`linux-ps5`), HyperVenom from `/data/PS5/Linux/`, Ubuntu 24.04 on the M.2, PS5 Bazzite Deck loader 3.4.5.

| Value | Result with Titanfall 2 (Steam, Proton) |
|---|---|
| 40 | **Froze** twice, after about 40 seconds (`ring gfx_0.0.0 timeout`), GPU at 57 °C, so not heat |
| 38, pair 1 | **Held**: 10 minutes without a single timeout, GPU at most 67 °C. Now the normal start of that console |
| 38, pair 2 | Not tried |

That is one console and one game. Yours can give the opposite answer: that is why each console must test its own pairs. Reports are welcome in the issues: your `ps5-40cu-enable` lines, what you tried and what held.

## Credits

`amdgpu.ps5_cu_unlock` and the `ps5-40cu-enable` messages come from the [ps5-linux kernel patches](https://github.com/ps5-linux/ps5-linux-patches). `amdgpu.disable_cu` is an option of the AMD GPU driver of the Linux kernel (GPL-2.0). HyperVenom adds no code for this, only this guide.
