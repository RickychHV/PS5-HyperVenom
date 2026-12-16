# Changes

## Not released yet

- `docs/GPU-UNLOCK.md` (`docs/GPU-DESBLOQUEO.md`, in Spanish): how to test 38 or 40 GPU units instead of 36 with the `amdgpu.ps5_cu_unlock` option of the ps5-linux kernel, one pair at a time, always keeping a way back. Experimental: it depends on each console.
- The terminal of the menu no longer starts an AI assistant from the drive. HyperVenom does not read or copy any account or sign-in of an assistant.

## 3.9.2-beta.1 (first public version)

- The internal Wi-Fi driver is loaded again at each change of system, because its firmware can hang. Reviving it by hand worked on a real PS5; the automatic way is tested in a virtual PC only.
- `docs/BUILD-USB.md` (`docs/ARMAR-USB.md`, in Spanish): a USB drive step by step, written for AI assistants too. `AGENTS.md`, beginner guides and `CONTRIBUTING.md`.
- A system in a file shows a notice that it is slower than one on its own partition.
- `scripts/boot-first.sh` no longer needs a file that `build-usb-direct.py` does not make.

- `hypervenom.wifi-test=1` turns on the internal Wi-Fi at the first start, and the systems find the card ready. It works on a real PS5 (11.60).
- `hypervenom.keep-kernel=1`: no new kernel after each system. HyperVenom tidies up the known leftovers instead, so that the internal Wi-Fi stays.
- `scripts/boot-first.sh`: HyperVenom first on a drive that already starts Ubuntu from the loader, with a way back.
- Holding both sticks no longer closes a system. Power it off, or open its HyperVenom icon.
- `scripts/build-usb-direct.py`: a HyperVenom-only drive that the loader starts without the bridge. It starts on a real PS5 (11.60).
- The DualSense gamepads of the console work without a cable, in the menu and in each system, and keep their link with the console. Needs a loader that exports the pairings.
- The headphone jack of a wireless DualSense, with a volume limit. Off unless the image is built with `--vds` and started with `hypervenom.pad-audio=1`.
- The touchpad of the DualSense works as the one of a laptop: pointer, tap to choose, two fingers to scroll.
- The menu shows the battery of the gamepad.
- A wireless DualSense that nobody touches for 10 minutes turns itself off. `hypervenom.pad-sleep=MINUTES` changes it, 0 never does it.
- Credits for the loader, kernel and image authors.

## 3.6.1-beta.1 (first version for testers)

- `host/check.sh`: says if a console is ready, without changing anything.
- `host/report.py`: a test report without serial numbers, addresses or names.
- `host/install.sh --uninstall`. The installer also writes down the kernel of the image, and refuses files that are not one.
- `ps5-hypervenom` no longer depends on the disk name and kernel of the first console. If the kernel changed since the image was built, it stops.
- The internal Wi-Fi, which has no power under the Linux loader, stays off in every guest.
- Guide for testers, in English and Spanish.

## 3.6

- Several systems on one drive, as files. Help screen in four languages.

## 3.5

- A new kernel at every return to the menu, so that nothing is left from the system before.
- The temperature is checked before each jump.
