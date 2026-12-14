# Guide for testers

HyperVenom is a beta that has only run on **one console**: an original PS5 with firmware 11.60 and Linux 7.3.3. Yours may behave differently, and that is what we want to learn. [En español](PROBAR.md).

## Who should test

You, if you already start Linux on your PS5, can use a terminal and have **a backup of every drive you will connect**.

Please wait if:

- You have a **PS5 Pro**. `kexec`, which starts HyperVenom, is reported to leave its screen off.
- `host/check.sh` says `NOT READY`, above all if the kernel does not control the fan.
- Your system is not on ext4, or is encrypted.
- You need that drive for work tomorrow.

## What can go wrong

| Risk | What to know |
|---|---|
| Black screen | Wait one minute, then hold the power button until the console turns off. You go through your Linux loader again |
| Lost work | The jump closes everything. Save first |
| Damaged files on a drive | Possible if you unplug it while a system runs. Eject it from the menu |
| Heat | HyperVenom warns at 88 °C, closes the system at 92 °C and turns the console off at 97 °C. This guard has only been tested with simulated sensors: **do not leave the console alone** during the first tests |
| Your console | It does not write to the internal storage or to the PS5 system. No one can promise that nothing will happen: you do this at your own risk |

**Stop and turn the console off** if the fan stays silent while the temperature rises, if something smells hot, or if the light breathes orange and does not stop.

## Before you start

1. Back up your drives. Unplug those that you do not need.
2. `sudo host/check.sh`
3. Build, install and check the load, as in the [full guide](GUIDE.md#quick-start).
4. Keep a USB keyboard at hand. Use the DualSense on a cable: do not pair it over Bluetooth.

## The tests

Go in order and stop at the first serious failure: that report is already useful.

**First round, 15 minutes**

- [ ] 1. `hypervenom` shows the menu. Write down how long the screen stays black
- [ ] 2. Touch something before 15 seconds. Picture, colors and text look right
- [ ] 3. Mouse, keyboard and gamepad move through the menu
- [ ] 4. Start your system. Desktop, network, sound and gamepad work
- [ ] 5. Come back with the HyperVenom icon or `hypervenom`. The menu returns
- [ ] 6. Start the same system again
- [ ] 7. Turn the console off from the menu. Your normal start works as before

**Second round, when the first one passes**

- [ ] 8. Restart inside the system, touching nothing: the same system opens again
- [ ] 9. Eject a drive, unplug it, plug it in again
- [ ] 10. Start a system on a second drive
- [ ] 11. Hold both sticks in for 10 seconds: nothing must happen
- [ ] 12. Five returns to the menu in a row
- [ ] 13. Two hours of normal use or games. Write down the highest temperature

**Only with a drive that you can lose**

- [ ] 14. Several systems on one drive (`scripts/make-subcart.sh`)
- [ ] 15. Unplug the drive while its system runs. The menu should return. Run `e2fsck` on that drive afterwards

## Send your report

A failure is worth as much as a success. From your normal Linux:

```sh
sudo host/report.py > my-report.txt
```

It removes serial numbers, MAC and IP addresses, names and your time zone, and sends nothing. **Read it before you share it**: names of disks and games may remain.

Add: PS5 model (the `CFI-` number on the label, never the serial number), firmware, loader, kernel, TV or monitor, the number of the tests that passed and failed, and what you saw. If the screen stayed black, a photo of the light of the console helps.

Never attach built images, firmware, keys or Sony files.

## Leave it as it was

```sh
sudo host/install.sh --uninstall
```

Then turn the console off completely. The logs stay in `/var/log/hypervenom`.

## When is it ready for more people?

When five consoles of at least two models have passed the first round, three of them the second one, and no report of heat or damaged files is open.
