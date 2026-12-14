#!/usr/bin/env python3
"""Test hvui without touching the real screen or the real mouse.

Feeds it made-up drives and input events, and checks what it decides.
usage: ui.py HVUI OUTPUT_DIR     (pictures of each screen are left in OUTPUT_DIR)
"""
import atexit
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import time

hvui, out = sys.argv[1], pathlib.Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
KEY, REL, ABS, SYN = 1, 2, 3, 0
UP, DOWN, LEFT, RIGHT, ENTER, ESC, CLICK, SOUTH, HAT_X, WHEEL = 103, 108, 105, 106, 28, 1, 0x110, 0x130, 0x10, 8
UBUNTU = "ok\t/dev/sda1\tu1\tUbuntu 24.04.3 LTS\tsda1  ·  120 GB  ·  USB  ·  SSD\tsda\n"
DEBIAN = "ok\t/dev/sdb1\td1\tDebian GNU/Linux 13 (trixie)\tsdb1  ·  64 GB  ·  USB  ·  SanDisk Ultra\tsdb\n"
WINDOWS = "win\t/dev/sdd\tw1\tWindows\t64 GB  ·  USB  ·  SSD  ·  Se inicia con PSWloader, desde el GameOS\tsdd\n"
LIVE = "no\t/dev/sdc\tl1\tUSB instalador\tsdc  ·  Este USB es un instalador (ISO). Todavía no se puede correr.\tsdc\n"
failed = 0
HELP = pathlib.Path(__file__).resolve().parent.parent / "initramfs/lib/help"


class Ui:
    files = () # empty files in the state folder
    texts = {} # and some with text
    work = 'echo "Ya puedes desconectar TEST." > message' # what lib/task does, in the state folder

    def __init__(self, drives, size="1920x1080", message=None, language="es", light="menu", extra=()):
        self.dir = pathlib.Path(tempfile.mkdtemp())
        self.size = size
        os.mkfifo(self.dir / "input")
        (self.dir / "scan").write_text(f"cat {self.dir}/drives\n")
        if message:
            (self.dir / "message").write_text(message + "\n")
        if light:
            (self.dir / "light").write_text(light + "\n")
        (self.dir / "temperature").write_text("47\n")
        for name in self.files:
            (self.dir / name).touch()
        for name, words in self.texts.items():
            (self.dir / name).write_text(words + "\n")
        (self.dir / "task.sh").write_text(f'cd {self.dir}; echo "$*" >> task\n{self.work}\n')
        self.plug(drives)
        self.process = subprocess.Popen(
            [hvui, "--stock", "--language", language, "--fb", self.dir / "fb", "--size", size, "--input", self.dir / "input",
             "--state", self.dir, "--scan", self.dir / "scan", "--partitions", self.dir / "drives",
             "--task", self.dir / "task.sh", "--help-dir", HELP, *extra], stderr=open(self.dir / "errors", "w"))
        atexit.register(self.process.kill) # or it would outlive the tests
        time.sleep(1.8)
        self.input = os.open(self.dir / "input", os.O_WRONLY)

    def plug(self, drives):
        (self.dir / "new").write_text(drives)
        (self.dir / "new").rename(self.dir / "drives")

    def send(self, kind, code, value):
        os.write(self.input, struct.pack("llHHi", 0, 0, kind, code, value) + struct.pack("llHHi", 0, 0, SYN, 0, 0))

    def press(self, *codes):
        for code in codes:
            self.send(KEY, code, 1)
            self.send(KEY, code, 0)
        time.sleep(.4)

    def mouse(self, x, y):
        self.send(REL, 0, -5000); self.send(REL, 1, -5000)
        self.send(REL, 0, x); self.send(REL, 1, y)
        time.sleep(.3)

    def picture(self, name):
        from PIL import Image
        w, h = map(int, self.size.split("x"))
        data = (self.dir / "fb").read_bytes().ljust(w * h * 4, b"\0")
        Image.frombytes("RGB", (w, h), data, "raw", "BGRX").save(out / f"{name}.png")

    def task(self):
        """The work that was done without closing the menu."""
        time.sleep(.6)
        file = self.dir / "task"
        return file.read_text().strip() if file.exists() else None

    def action(self):
        try:
            self.process.wait(1.5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            return None
        file = self.dir / "action"
        return file.read_text().strip() if file.exists() else f"exit {self.process.returncode}"


def check(name, got, want):
    global failed
    ok = got == want
    failed += not ok
    print("ok  " if ok else "FAIL", name, "" if ok else f": got {got!r}, want {want!r}")


ui = Ui(UBUNTU)
ui.picture("1-menu")
ui.press(ENTER)
check("Enter starts the first system", ui.action(), "cartridge /dev/sda1")

def pixel(ui, x, y):
    data = (ui.dir / "fb").read_bytes()
    return data[(y * 1920 + x) * 4:][:3]


ui = Ui(UBUNTU, message="Ya puedes desconectar USB (sdb).", light="unplug")
ui.picture("12-light")
lit = pixel(ui, 141, 692)
ui.process.kill()
check("the meaning of the light is shown", lit, bytes((0xfe, 0x6b, 0xa1)))
ui = Ui(UBUNTU, light=None)
unlit = pixel(ui, 141, 692)
ui.process.kill()
check("but not without the light of a PS5", unlit != lit, True)

ui = Ui(UBUNTU + WINDOWS)
ui.picture("16-windows")
ui.press(ENTER)
check("a Windows drive already there does not interrupt", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU)
ui.plug(UBUNTU + WINDOWS); time.sleep(2.5)
ui.picture("17-windows-notice")
ui.press(ENTER)
check("one that is plugged in is explained, not started", ui.process.poll(), None)
ui.press(UP, ENTER)
check("and then the menu goes on", ui.action(), "cartridge /dev/sda1")

# The clock and the map: Mexico City is at 340,271 on the map, Tokyo at 1343,203.
ui = Ui(UBUNTU)
ui.press(UP, UP, ENTER)
ui.picture("13-map")
ui.press(LEFT)
ui.press(RIGHT, ENTER)
ui.picture("14-clock")
zone = lambda ui, name="timezone": (ui.dir / name).read_text().strip() if (ui.dir / name).exists() else None
check("the arrows move on the map", (zone(ui) or "").startswith("America/"), True)
check("the choice is also for the systems", zone(ui, "timezone-chosen"), zone(ui))
check("and the menu is still open", ui.process.poll(), None)
ui.press(ENTER); ui.mouse(204 + 1343, 178 + 203); ui.press(CLICK)
ui.picture("15-map-tokyo")
ui.mouse(960 - 200, 950); ui.press(CLICK)
check("a click on the map picks the closest city", zone(ui), "Asia/Tokyo")
ui.mouse(1200, 100); ui.press(CLICK); ui.press(LEFT, ESC)
check("Esc leaves the map without changes", (zone(ui), ui.process.poll()), ("Asia/Tokyo", None))
ui.process.kill()
ui = Ui(UBUNTU); ui.press(UP, UP, ENTER, ENTER)
check("the map starts at Mexico City", zone(ui), "America/Mexico_City")
ui.process.kill()
for code in ("en", "fr", "de"):
    ui = Ui(UBUNTU, language=code, light="busy")
    ui.picture("light-" + code)
    ui.press(UP, UP, ENTER)
    ui.picture("map-" + code)
    ui.process.kill()

ui = Ui(UBUNTU + DEBIAN + LIVE, message="El cartucho se cerró.")
ui.mouse(1640, 430)
ui.picture("2-mouse")
ui.press(CLICK)
check("a click starts the system under the pointer", ui.action(), "cartridge /dev/sdb1")

ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN); time.sleep(2.5)
ui.picture("3-detected")
ui.press(ENTER)
check("a new drive asks, and yes starts it", ui.action(), "cartridge /dev/sdb1")

ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN); time.sleep(2.5)
ui.press(RIGHT, ENTER)
check("no starts nothing", ui.process.poll(), None)
ui.plug(UBUNTU); time.sleep(2.6)
ui.press(ENTER)
check("after unplugging, Enter starts the one left", ui.action(), "cartridge /dev/sda1")

ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN); time.sleep(2.5)
ui.plug(UBUNTU); time.sleep(2.5)
check("the question closes if its drive goes away", ui.process.poll(), None)
ui.press(ENTER)
check("and Enter cannot start the missing drive", ui.action(), "cartridge /dev/sda1")

ui = Ui(UBUNTU)
ui.plug(UBUNTU + LIVE); time.sleep(2.5)
ui.picture("4-installer")
ui.press(ENTER, ENTER)
time.sleep(.3)
check("an installer USB is explained, not started", ui.process.poll(), None)
ui.process.kill()

ui = Ui("")
ui.picture("5-empty")
ui.press(LEFT, RIGHT, RIGHT, RIGHT, RIGHT, RIGHT, ENTER)
ui.picture("6-power-off")
ui.press(ENTER)
check("power off asks first, with Cancel selected", ui.process.poll(), None)
ui.press(ENTER, LEFT, ENTER)
check("power off after confirming", ui.action(), "poweroff")

ui = Ui(UBUNTU)
ui.press(DOWN)
for _ in range(2):
    ui.send(ABS, HAT_X, 1); ui.send(ABS, HAT_X, 0); time.sleep(.2)
ui.press(SOUTH)
check("gamepad: cross opens the terminal", ui.action(), "shell")

ui = Ui(UBUNTU, extra=("--keyboards", "0"))
ui.press(DOWN)
for _ in range(2):
    ui.send(ABS, HAT_X, 1); ui.send(ABS, HAT_X, 0); time.sleep(.2)
ui.press(SOUTH)
ui.picture("no-keyboard")
check("without a keyboard the terminal does not open", ui.process.poll(), None)

# The automatic start of the known system.
KNOWN = UBUNTU.replace("\tu1\t", "\t/dev/sda1-aaaa-bbbb-1\t")
CLONE = KNOWN.replace("sda", "sdb")
auto = ("--autostart", "4", "--autostart-uuid", "aaaa-bbbb-1")
ui = Ui(KNOWN + DEBIAN, extra=auto)
time.sleep(5)
check("autostart: it waits until the drivers are ready", ui.process.poll(), None)
(ui.dir / "hardware-done").touch()
time.sleep(1.5)
ui.send(ABS, 0, 133) # a worn stick at rest is not a touch
ui.picture("auto")
time.sleep(4)
check("autostart: the known system starts by itself", ui.action(), "cartridge /dev/sda1")
ui = Ui(KNOWN, extra=auto)
(ui.dir / "hardware-done").touch()
time.sleep(1.5)
ui.mouse(900, 100)
ui.picture("auto-stopped")
time.sleep(5)
check("autostart: touching anything stops it", ui.process.poll(), None)
ui.press(ENTER)
check("autostart: and the question can still be answered", ui.action(), "cartridge /dev/sda1")
ui = Ui(KNOWN, extra=auto)
(ui.dir / "hardware-done").touch()
time.sleep(1.5)
ui.plug(DEBIAN)
time.sleep(6)
ui.picture("auto-swapped")
check("autostart: without its drive nothing starts", ui.process.poll(), None)
for name, drives in (("two drives with the same identity", KNOWN + CLONE), ("another drive", DEBIAN)):
    ui = Ui(drives, extra=auto)
    (ui.dir / "hardware-done").touch()
    time.sleep(6.5)
    check(f"autostart: not with {name}", ui.process.poll(), None)

# Twin drives: the same names on two drives. They are listed but never started.
TWIN_A = "twin\t/dev/sda1\tu1\tUbuntu 24.04.3 LTS\tsda1  ·  Comparte nombres con sdb  ·  120 GB\tsda\n"
TWIN_B = "twin\t/dev/sdb1\tu2\tUbuntu 24.04.3 LTS\tsdb1  ·  Comparte nombres con sda  ·  120 GB\tsdb\n"
UBUNTU_B = UBUNTU.replace("sda", "sdb").replace("\tu1\t", "\tu2\t")
ui = Ui(TWIN_A + TWIN_B)
ui.picture("twin-list")
ui.press(ENTER)
ui.picture("twin-notice")
check("twin: Enter explains and starts nothing", ui.process.poll(), None)
ui.press(ENTER)
ui.press(ENTER, ENTER)
check("twin: neither does pressing again", ui.process.poll(), None)
ui.mouse(1640, 280); ui.press(CLICK)
ui.press(ENTER)
ui.mouse(1640, 430); ui.press(CLICK)
ui.press(SOUTH)
check("twin: nor the mouse or the gamepad", ui.process.poll(), None)
ui.press(ESC)
ui.mouse(1770, 280); ui.press(CLICK)
check("twin: the eject button works", ui.task(), "eject sda")
for code in ("en", "fr", "de", "es"):
    ui = Ui(TWIN_A + TWIN_B, language=code)
    ui.press(ENTER)
    ui.picture("twin-notice-" + code)
    ui.process.kill()

ui = Ui(UBUNTU)
ui.plug(TWIN_A + TWIN_B); time.sleep(2.5)
ui.picture("twin-arrives")
ui.press(ENTER)
check("twin: a clone plugged in shows one notice and starts nothing", ui.process.poll(), None)
ui.plug(UBUNTU); time.sleep(2.5)
ui.press(ENTER) # a second notice would still be open and swallow this
check("twin: one notice only, and after ejecting the clone the original starts again", ui.action(), "cartridge /dev/sda1")

ui = Ui(UBUNTU + DEBIAN)
ui.plug(TWIN_A + TWIN_B + DEBIAN); time.sleep(2.5)
ui.press(ENTER, UP, ENTER)
check("twin: with another drive around, nothing twin starts", ui.process.poll(), None)
ui.process.kill()

ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN); time.sleep(2.5) # the question about Debian is open
ui.plug(TWIN_A + TWIN_B.replace("sdb1\tu2", "sdb1\td1")); time.sleep(2.5)
ui.press(ENTER)
check("twin: a question about a drive that became twin closes", ui.process.poll(), None)
ui.press(ENTER)
check("twin: and Enter still starts nothing", ui.process.poll(), None)
ui.process.kill()

ui = Ui(KNOWN, extra=auto)
(ui.dir / "hardware-done").touch()
time.sleep(1.5) # the countdown is running
ui.plug(TWIN_A.replace("\tu1\t", "\t/dev/sda1-aaaa-bbbb-1\t") + TWIN_B)
time.sleep(6)
ui.picture("twin-auto")
check("twin: a known drive that becomes twin does not start by itself", ui.process.poll(), None)
ui.press(ENTER, ENTER)
check("twin: and nothing starts afterwards", ui.process.poll(), None)
ui.process.kill()

# Two drives at once: one notice, and then a deliberate press.
ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN + UBUNTU_B.replace("Ubuntu 24.04.3 LTS", "Mint 22")); time.sleep(2.5)
ui.picture("several-notice")
ui.press(ENTER)
ui.picture("several-selected")
check("several: the button of the notice starts nothing", ui.process.poll(), None)
ui.press(ENTER)
check("several: then Enter starts the first new one", ui.action(), "cartridge /dev/sdb1")
for code in ("en", "fr", "de"):
    ui = Ui(UBUNTU, language=code)
    ui.plug(UBUNTU + DEBIAN + UBUNTU_B); time.sleep(2.5)
    ui.picture("several-notice-" + code)
    ui.process.kill()
ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN + UBUNTU_B); time.sleep(2.5)
ui.plug(UBUNTU); time.sleep(2.5)
ui.press(ENTER)
check("several: the notice closes if its drive goes away", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU)
ui.plug(UBUNTU + DEBIAN + WINDOWS); time.sleep(2.5)
ui.press(ENTER)
check("one Linux plus a Windows still asks about the Linux", ui.action(), "cartridge /dev/sdb1")

# The left stick moves the pointer, and then cross clicks where it is.
ui = Ui(UBUNTU)
ui.mouse(960, 600)
ui.send(ABS, 0, 135); ui.send(ABS, 1, 120); time.sleep(.5) # worn stick at rest
check("stick: at rest it does not move the pointer", ui.process.poll(), None)
ui = Ui(UBUNTU)
ui.mouse(1250, 600)
ui.send(ABS, 1, 255); time.sleep(.9); ui.send(ABS, 1, 128); time.sleep(.2)
ui.picture("stick-down")
ui = Ui(UBUNTU)
ui.mouse(1148, 600)
ui.send(ABS, 0, 0); ui.send(ABS, 1, 255); time.sleep(2.5) # bottom left corner, and no further
ui.send(ABS, 0, 128); ui.send(ABS, 1, 128); time.sleep(.2)
ui.press(SOUTH)
check("stick: cross on nothing does nothing", ui.process.poll(), None)
ui.send(REL, 0, 1148); ui.send(REL, 1, -149); time.sleep(.2) # over Terminal
ui.send(ABS, 1, 190); time.sleep(.1); ui.send(ABS, 1, 128); time.sleep(.2)
ui.press(SOUTH)
check("stick: cross clicks what is under the pointer", ui.action(), "shell")
ui = Ui(UBUNTU)
ui.mouse(1148, 860)
ui.send(ABS, 1, 190); time.sleep(.2); ui.send(ABS, 1, 128); time.sleep(.2) # now over Terminal
ui.picture("stick-terminal")
ui.send(ABS, 0x11, -1); ui.send(ABS, 0x11, 0)
ui.press(SOUTH)
check("stick: after the d-pad, cross uses the selection", ui.action(), "cartridge /dev/sda1")

for code in ("es", "en", "fr", "de"):
    ui = Ui(UBUNTU, language=code, extra=("--ps5-pads", "1"))
    ui.picture(f"pad-{code}")
    ui.press(SOUTH)
    check(f"PS5 gamepad shown, and cross starts the system ({code})", ui.action(), "cartridge /dev/sda1")

# The safe screen: it goes back by itself unless somebody says that it is fine.
ui = Ui(UBUNTU)
ui.press(DOWN, RIGHT, RIGHT, RIGHT)
ui.picture("screen-button")
ui.press(ENTER)
check("screen: the button asks for the safe mode", ui.action(), "screen")
ui = Ui(UBUNTU, extra=("--trial", "5"))
ui.picture("screen-trial")
time.sleep(4)
check("screen: without an answer it goes back", ui.action(), "screen undo")
ui = Ui(UBUNTU, extra=("--trial", "9")); ui.press(SOUTH)
check("screen: a blind press goes back", ui.action(), "screen undo")
ui = Ui(UBUNTU, extra=("--trial", "9")); ui.press(ESC)
check("screen: so does leaving the question", ui.action(), "screen undo")
ui = Ui(UBUNTU, extra=("--trial", "9")); ui.press(LEFT, SOUTH)
check("screen: yes keeps it", ui.action(), "screen keep")
for code in ("en", "fr", "de"):
    ui = Ui(UBUNTU, language=code, extra=("--trial", "9")); ui.picture("screen-" + code); ui.press(ESC); ui.action()
# A buffer bigger than the screen: draw only on the part that is seen.
Ui.files = ("safe-screen",)
ui = Ui(UBUNTU, "2560x1440")
ui.picture("screen-small")
data = (ui.dir / "fb").read_bytes().ljust(2560 * 1440 * 4, b"\0")
check("screen: the whole menu fits in 1080p", any(data[(900 * 2560 + 1700) * 4:][:400]) and not any(data[1081 * 2560 * 4:]) and not any(data[(500 * 2560 + 1921) * 4:][:2000]), True)
ui.process.kill()
Ui.files = ()

ui = Ui("")
ui.press(ENTER)
check("without drives, Enter looks for USB drives", ui.task(), "detect")

ui = Ui(UBUNTU, message="No hay discos USB nuevos. Si falta alguno, vuelve a conectarlo o prueba otro puerto.")
ui.press(DOWN)
ui.picture("11-detect-usb")
ui.press(ENTER)
check("down and Enter look for USB drives", ui.task(), "detect")

ui = Ui(UBUNTU + DEBIAN)
ui.press(RIGHT, DOWN)
ui.picture("8-eject")
ui.press(ENTER)
check("right and Enter eject the drive", ui.task(), "eject sdb")

ui = Ui(UBUNTU + DEBIAN)
ui.mouse(900, 430); ui.press(CLICK)
check("a click on the card starts nothing", ui.process.poll(), None)
ui.mouse(1770, 280); ui.press(CLICK)
check("a click on the eject button ejects", ui.task(), "eject sda")

ui = Ui(UBUNTU)
ui.plug(UBUNTU + "disk\t/dev/sdb\tp1\tDisco USB\tsdb  ·  32 GB  ·  USB  ·  No es booteable\tsdb\n"); time.sleep(2)
ui.picture("9-plain-drive")
ui.press(ENTER)
check("a drive that cannot boot is explained", ui.process.poll(), None)
ui.press(UP, ENTER)
check("and then the menu goes on as well", ui.action(), "cartridge /dev/sda1")

ui = Ui(UBUNTU)
ui.press(UP, ENTER)
time.sleep(1)
check("the language can be changed", (ui.dir / "language").read_text().strip(), "en")
ui.press(LEFT)
check("and changed back", (ui.dir / "language").read_text().strip(), "es")
ui.mouse(1780, 100); ui.press(CLICK)
time.sleep(1)
ui.picture("10-german")
check("also with the mouse", (ui.dir / "language").read_text().strip(), "de")
ui.press(DOWN, ENTER)
check("down goes back to the systems", ui.action(), "cartridge /dev/sda1")

many = "".join(f"ok\t/dev/sd{c}1\t{c}\tLinux {c}\tsd{c}1\t-\n" for c in "abcdefg")
ui = Ui(many)
ui.press(*[DOWN] * 6)
ui.picture("7-many")
ui.press(ENTER)
check("long lists scroll", ui.action(), "cartridge /dev/sdg1")

ui = Ui("ok\tbad line\nok\t/dev/sda1\tk\t\xff\xfe" + "x" * 5000 + "\tdetail\t-\n")
ui.press(ENTER)
check("odd drive names do no harm", ui.action(), "cartridge /dev/sda1")

for size in ("1280x720", "3840x2160", "1024x768"):
    ui = Ui(UBUNTU + DEBIAN, size)
    ui.mouse(900, 430); time.sleep(.2)
    ui.picture(size)
    ui.press(ENTER)
    check(f"screen of {size}", ui.action(), "cartridge /dev/sdb1")

# Ejecting: the menu stays, the drive goes away, and so does the message.
Ui.work = 'sleep 1.5; echo unplug > light; echo "Ya puedes desconectar TEST." > message'
ui = Ui(UBUNTU + DEBIAN + UBUNTU_B.replace("sdb", "sdc").replace("u2", "u3"))
ui.press(RIGHT, ENTER)
ui.picture("eject-working")
ui.press(LEFT, ENTER, DOWN, ENTER)
check("eject: nothing starts meanwhile", (ui.process.poll(), (ui.dir / "action").exists()), (None, False))
ui.press(UP)
time.sleep(1.5)
ui.picture("eject-done")
ui.plug(DEBIAN); time.sleep(2)
check("eject: the menu is still open", (ui.process.poll(), ui.task()), (None, "eject sda"))
time.sleep(14)
ui.picture("eject-forgotten")
ui.press(ENTER)
check("eject: then the next system can start", ui.action(), "cartridge /dev/sdb1")
Ui.work = 'echo "TEST sigue en uso." > message; exit 1'
ui = Ui(UBUNTU)
ui.press(RIGHT, ENTER); time.sleep(1)
ui.picture("eject-failed")
ui.press(LEFT, ENTER)
check("eject: a drive in use stays on the list", ui.action(), "cartridge /dev/sda1")
Ui.work = 'echo "Ya puedes desconectar TEST." > message'

# The drive that HyperVenom started from is ejected by itself, once.
PLAIN = "disk\t/dev/sdb\tp1\tDisco USB\tsdb  ·  320 GB  ·  USB  ·  No es booteable\tsdb\t-\n"
Ui.texts = {"own-drive": "sdb"}
ui = Ui(UBUNTU + PLAIN)
check("own drive: it waits until everything is in RAM", ui.task(), None)
(ui.dir / "hardware-done").touch(); time.sleep(2)
ui.picture("own-drive")
check("own drive: then it is ejected", ui.task(), "eject sdb --own")
ui.plug(UBUNTU); time.sleep(2.6)
ui.picture("own-once")
check("own drive: only once", ui.task(), "eject sdb --own")
ui.press(ENTER)
check("own drive: and the menu goes on", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU)
ui.plug(UBUNTU + PLAIN); time.sleep(2)
ui.press(ENTER)
check("own drive: no notice about it", ui.action(), "cartridge /dev/sda1")
Ui.files = ("hardware-done",)
ui = Ui(UBUNTU + DEBIAN); time.sleep(1.5)
check("own drive: not if there is a system on it", ui.task(), None)
ui.process.kill()
Ui.texts = {"own-drive": "sdb", "own-ejected": ""}
ui = Ui(UBUNTU + PLAIN); time.sleep(1.5)
check("own drive: not again if the user plugs it in later", ui.task(), None)
ui.process.kill()
Ui.texts = {"own-drive": "sdb"}
ui = Ui(KNOWN + PLAIN, extra=auto); time.sleep(6)
check("own drive: ejected, and the countdown goes on", (ui.action(), ui.task()), ("cartridge /dev/sda1", "eject sdb --own"))
Ui.texts = {}; Ui.files = ()

# A system with its own PS5 kernel.
OWN = UBUNTU.replace("\tsda\n", "\tsda\t7.3.3\n")
ui = Ui(OWN)
ui.press(ENTER)
ui.picture("own-kernel")
check("own kernel: Enter asks first", ui.process.poll(), None)
ui.press(ENTER)
check("own kernel: HyperVenom is the first choice", ui.action(), "cartridge /dev/sda1")
ui = Ui(OWN); ui.press(ENTER, RIGHT, ENTER)
check("own kernel: the second one is its own", ui.action(), "ownkernel /dev/sda1")
ui = Ui(OWN); ui.press(ENTER, RIGHT, RIGHT, ENTER)
check("own kernel: the third one cancels", ui.process.poll(), None)
ui.process.kill()
for code in ("es", "en", "fr", "de"):
    ui = Ui(DEBIAN, language=code)
    ui.plug(DEBIAN + OWN); time.sleep(2.5)
    ui.picture("own-kernel-" + code)
    ui.press(RIGHT, ENTER)
    check(f"own kernel: it also asks when it is plugged in ({code})", ui.action(), "ownkernel /dev/sda1")
ui = Ui(OWN); ui.press(ENTER, RIGHT)
ui.plug(DEBIAN); time.sleep(2.5); ui.press(ENTER)
check("own kernel: the question closes if its drive goes away", ui.action(), "cartridge /dev/sdb1")

# Several systems inside one drive: a button after eject opens a screen with them.
BOX = "box\t/dev/sdb1\t/dev/sdb1-box\tDisco con sistemas\t2 sistemas  ·  sdb1  ·  256 GB  ·  USB  ·  SSD\tsdb\t-\n"
ONE = "sub\t/dev/sdb1#aaaa-1111\t/dev/sdb1-sub-aaaa-1111\tUbuntu 26\tUbuntu 26.04.1 LTS  ·  ocupa 13.2 GB\tsdb\t-\n"
TWO = "sub\t/dev/sdb1#bbbb-2222\t/dev/sdb1-sub-bbbb-2222\tJuegos\tDebian GNU/Linux 13 (trixie)  ·  ocupa 42.0 GB\tsdb\t-\n"
BAD = "subno\t/dev/sdb1#roto.img\t/dev/sdb1-sub-roto.img\troto\tNo es un subcartucho\tsdb\t-\n"
INSIDE = BOX + ONE + TWO + BAD
BOTH = DEBIAN + INSIDE # the same drive also starts by itself
ui = Ui(UBUNTU + INSIDE); ui.picture("20-drive-with-systems")
ui.press(ENTER)
check("inside: the normal drives work as always", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU + INSIDE); ui.press(DOWN, ENTER); ui.picture("21-systems")
check("inside: opening the drive starts nothing", ui.process.poll(), None)
ui.press(DOWN, ENTER)
check("inside: the chosen system starts", ui.action(), "cartridge /dev/sdb1#bbbb-2222")
ui = Ui(UBUNTU + INSIDE); ui.press(DOWN, ENTER); ui.press(DOWN, DOWN, ENTER); ui.picture("22-bad-file")
check("inside: a file that is no system is explained", ui.process.poll(), None)
ui.press(ENTER); ui.press(ESC); ui.press(UP, ENTER)
check("inside: Esc goes back to the drives", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU + INSIDE); ui.press(DOWN, ENTER); ui.press(DOWN, DOWN, DOWN, ENTER); ui.press(LEFT, ENTER)
check("inside: so does the button, and the drive can be ejected", (ui.process.poll(), ui.task()), (None, "eject sdb"))
ui.process.kill()
ui = Ui(BOTH); ui.picture("23-both")
ui.press(RIGHT, ENTER)
check("inside: with a system of its own, eject is in the middle", ui.task(), "eject sdb")
ui.process.kill()
ui = Ui(BOTH); ui.press(RIGHT, RIGHT, ENTER); ui.press(ENTER)
check("inside: and the button is right after it", ui.action(), "cartridge /dev/sdb1#aaaa-1111")
ui = Ui(BOTH); ui.press(ENTER)
check("inside: start still starts the drive itself", ui.action(), "cartridge /dev/sdb1")
ui = Ui(UBUNTU + INSIDE); ui.mouse(1700, 426); ui.press(CLICK); ui.mouse(1716, 280); ui.press(CLICK)
check("inside: with the mouse too", ui.action(), "cartridge /dev/sdb1#aaaa-1111")
ui = Ui(UBUNTU); ui.plug(UBUNTU + INSIDE); time.sleep(2.5); ui.picture("24-drive-detected")
ui.press(ENTER); time.sleep(.4); ui.press(ENTER)
check("inside: plugged in, it offers to open the list", ui.action(), "cartridge /dev/sdb1#aaaa-1111")
ui = Ui(UBUNTU + INSIDE); ui.press(DOWN, ENTER); ui.plug(UBUNTU); time.sleep(2.5); ui.press(ENTER)
check("inside: if the drive goes away, the others come back", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU + INSIDE, extra=("--autostart", "2", "--autostart-uuid", "bbbb-2222")); (ui.dir / "hardware-done").touch()
time.sleep(3.5)
check("inside: restart opens the same system by itself", ui.action(), "cartridge /dev/sdb1#bbbb-2222")
ui = Ui(UBUNTU, extra=("--autostart", "2", "--autostart-uuid", "bbbb-2222")); (ui.dir / "hardware-done").touch()
ui.plug(UBUNTU + INSIDE); time.sleep(5.5)
check("inside: also if its drive takes longer to appear", ui.action(), "cartridge /dev/sdb1#bbbb-2222")
MANY = BOX + "".join(f"sub\t/dev/sdb1#cccc-{i:04}\t/dev/sdb1-sub-cccc-{i:04}\tSistema {i}\tLinux  ·  ocupa {i}.0 GB\tsdb\t-\n" for i in range(12))
ui = Ui(MANY); ui.press(ENTER); ui.press(*[DOWN] * 9); ui.picture("25-many"); ui.press(ENTER)
check("inside: long lists scroll", ui.action(), "cartridge /dev/sdb1#cccc-0009")
def battery(name, *pads):
    power = pathlib.Path(tempfile.mkdtemp())
    for i, (left, status) in enumerate(pads):
        d = power / f"ps-controller-battery-{i}"; d.mkdir()
        (d / "capacity").write_text(f"{left}\n"); (d / "status").write_text(status + "\n")
    for code in ("es", "en", "fr", "de"):
        ui = Ui(UBUNTU, language=code, extra=("--ps5-pads", "1", "--power-dir", power)); ui.picture(f"27-battery-{name}-{code}")
        check(f"battery: {name} ({code})", (ui.process.poll(), (ui.dir / "errors").read_text()), (None, "")); ui.process.kill()
    return (out / f"27-battery-{name}-es.png").read_bytes()
check("battery: each state looks different", len({battery("none"), battery("good", (95, "Discharging")),
      battery("low", (15, "Discharging")), battery("charging", (15, "Charging")), battery("two", (95, "Discharging"), (40, "Discharging"))}), 5)
SIX = "".join(f"ok\t/dev/sd{c}1\tu{c}\tSistema {c}\tsd{c}1  ·  120 GB\tsd{c}\n" for c in "abcdef")
TOUCH, TWO = 0x14a, 0x14d
def drag(ui, *points, two=False):
    ui.send(KEY, TOUCH, 1)
    if two: ui.send(KEY, TWO, 1)
    for x, y in points: ui.send(ABS, 0, x); ui.send(ABS, 1, y)
    if two: ui.send(KEY, TWO, 0)
    ui.send(KEY, TOUCH, 0); time.sleep(.5)
PAD = ("--touchpad", "1")
shots = {}
for name, moves in (("rest", ()), ("up", ((900, 100),)), ("back", ((900, 100), (100, 900)))):
    ui = Ui(SIX, extra=PAD)
    for a, b in moves: drag(ui, (900, a), (900, (a + b) // 2), (900, b), two=True)
    ui.picture(f"26-touch-{name}")
    from PIL import Image
    shots[name] = Image.open(out / f"26-touch-{name}.png").crop((660, 200, 1880, 850)).tobytes() # the list, without the clock
    check(f"touchpad: {name} starts nothing", ui.process.poll(), None); ui.process.kill()
check("touchpad: two fingers up scroll the list", shots["up"] != shots["rest"], True)
check("touchpad: two fingers down bring it back", shots["back"] == shots["rest"], True)
def to_start(ui): # from the corner to the button that starts the first drive
    for _ in range(3): drag(ui, (1900, 1000), (1000, 500), (0, 0))
    drag(ui, (0, 0), (20, 20), (1630, 282))
ui = Ui(UBUNTU, extra=PAD); to_start(ui); ui.picture("26-touch-pointer")
check("touchpad: moving the pointer starts nothing", ui.process.poll(), None)
drag(ui, (500, 500))
check("touchpad: a tap clicks", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU, extra=PAD); to_start(ui); ui.send(KEY, CLICK, 1); ui.send(KEY, CLICK, 0); time.sleep(.4)
check("touchpad: pressing it clicks too", ui.action(), "cartridge /dev/sda1")
NVME = INSIDE.replace("sdb1", "nvme0n1p2").replace("\tsdb\t", "\t-\t")
ui = Ui(NVME); ui.press(ENTER); ui.press(ENTER)
check("inside: a drive that is not USB opens too", ui.action(), "cartridge /dev/nvme0n1p2#aaaa-1111")

# The help: the last button. Every topic must fit, in every language.
for code in ("es", "en", "fr", "de"):
    topics = (HELP / f"{code}.txt").read_text().count("# ")
    ui = Ui(UBUNTU, language=code); ui.press(DOWN, *[RIGHT] * 6, ENTER)
    ui.picture(f"30-help-{code}")
    for i in range(1, topics):
        ui.press(DOWN); ui.picture(f"30-help-{code}-{i}")
    ui.press(DOWN, ENTER)
    check(f"help: every topic fits ({code})", (topics, (ui.dir / "errors").read_text()), (8, ""))
    ui.press(UP, ENTER)
    check(f"help: and its button goes back ({code})", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU); ui.press(DOWN, *[RIGHT] * 6, ENTER); ui.mouse(300, 500); ui.press(CLICK); ui.picture("31-help-mouse"); ui.press(ESC, UP, ENTER)
check("help: Esc leaves it, and it starts nothing", ui.action(), "cartridge /dev/sda1")
ui = Ui(UBUNTU); ui.press(DOWN, *[RIGHT] * 6, ENTER); ui.plug(UBUNTU + DEBIAN); time.sleep(2.5); ui.press(ENTER)
check("help: a new drive still asks", ui.action(), "cartridge /dev/sdb1")

sys.exit(failed > 0)
