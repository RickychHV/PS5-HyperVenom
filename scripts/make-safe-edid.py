#!/usr/bin/env python3
"""Make initramfs/lib/safe-1080p.edid: the identity of a plain HDMI screen.

It only knows 1920x1080 at 60 Hz with 8 bits per color and stereo sound. The menu
gives it to the kernel in place of the one of the real screen (see lib/screen),
so no desktop can choose a mode that stays black.
usage: make-safe-edid.py OUTPUT
"""
import sys


def block(data):
    data = data.ljust(127, b"\0")
    assert len(data) == 127
    return data + bytes([-sum(data) % 256])


def text(kind, value):
    return bytes((0, 0, 0, kind, 0)) + (value + "\n").ljust(13).encode()


vendor = sum((ord(c) - 64) << s for c, s in zip("HVM", (10, 5, 0)))
base = bytes.fromhex("00ffffffffffff00") + vendor.to_bytes(2, "big") + (1080).to_bytes(2, "little") + bytes(4)
base += bytes((1, 36, 1, 3))                    # week, year 2026, EDID 1.3
base += bytes((0x80, 52, 29, 0x78, 0x0A))       # digital, 52 x 29 cm, gamma 2.2, RGB, preferred mode first
base += bytes.fromhex("ee91a3544c99260f5054")   # sRGB
base += bytes((0x20, 0, 0)) + bytes((1, 1)) * 8 # 640x480 is compulsory; no other standard modes
base += bytes.fromhex("023a801871382d40582c450008222100001e") # 1080p60, 148.5 MHz, +h +v
base += text(0xFC, "HyperVenom")
base += bytes((0, 0, 0, 0xFD, 0, 50, 61, 30, 80, 15, 0)) + b"\n      "
base += bytes((0, 0, 0, 0x10)) + bytes(14)
base += bytes((1,))                             # one extension
video = bytes((0x41, 0x90))                     # mode 16: 1080p60
audio = bytes((0x23, 0x09, 0x07, 0x07))         # PCM, 2 channels, 32-48 kHz, 16-24 bits
speakers = bytes((0x83, 1, 0, 0))
hdmi = bytes((0x67, 0x03, 0x0C, 0x00, 0x10, 0x00, 0x00, 30)) # HDMI, up to 150 MHz, no deep color
blocks = video + audio + speakers + hdmi
extension = bytes((2, 3, 4 + len(blocks), 0x41)) + blocks
edid = block(base) + block(extension)
open(sys.argv[1], "wb").write(edid)
