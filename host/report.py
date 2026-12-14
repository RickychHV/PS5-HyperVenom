#!/usr/bin/env python3
"""Makes a test report from the logs of HyperVenom, without what identifies you.

    sudo host/report.py [-n SESSIONS] [LOG...]  >  my-report.txt

Takes the newest logs of /var/log/hypervenom (two by default) or the given files. Removes MAC and
IP addresses, serial numbers, UUIDs, the name of the computer and of its users, and the time
zone. Only reads, and sends nothing. READ THE RESULT before you share it: no filter is perfect.
"""
import argparse, glob, ipaddress, os, re, subprocess, sys

GENERIC = {"ps5", "ubuntu", "debian", "root", "user", "linux", "localhost", "deck", "bazzite"}


def run(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=20).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def names():
    """Words of this computer that must not appear, and what replaces them."""
    found = {}
    for column in ("SERIAL", "WWN"):
        for word in run("lsblk", "-dnro", column).split():
            found[word] = "SERIAL"
    for path in glob.glob("/sys/bus/usb/devices/*/serial") + glob.glob("/sys/class/dmi/id/*serial"):
        try:
            found[open(path, errors="replace").read().strip()] = "SERIAL"
        except OSError:
            pass
    found[os.uname().nodename] = "HOST"
    for user in os.listdir("/home") if os.path.isdir("/home") else []:
        found[user] = "USER"
    # USB controllers give their PCI address as serial number: it is useful, and the same in every PS5.
    pci = re.compile(r"[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9a-f]$")
    return {w: r for w, r in found.items() if not pci.match(w) and len(w) >= 4 and w.lower() not in GENERIC and w.strip("0")}


def ip(match):
    text = match.group(0)
    try:
        address = ipaddress.ip_address(text)
    except ValueError:
        return text
    return text if address.is_unspecified or address.is_loopback else "<IP>"


def clean(text, words):
    for word in sorted(words, key=len, reverse=True):
        text = re.sub(r"(?<![A-Za-z0-9])" + re.escape(word) + r"(?![A-Za-z0-9])", f"<{words[word]}>", text)
    # "SerialNumber=3" is only an index; "SerialNumber: ABC" is the serial number itself.
    text = re.sub(r"(?im)(serial ?(?:number)?: *)(?!<)\S+", r"\1<SERIAL>", text)
    text = re.sub(r"hypervenom\.(tz|message|autostart-uuid)=\S+", r"hypervenom.\1=<HIDDEN>", text)
    text = re.sub(r"\b[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\b", "<UUID>", text)
    text = re.sub(r"(?i)(UUID=)(?!<)[0-9a-z-]+", r"\1<UUID>", text)
    text = re.sub(r"(?<![0-9a-fA-F:])(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}(?![0-9a-fA-F:])", "<MAC>", text)
    text = re.sub(r"\b(enx|wlx)[0-9a-fA-F]{12}\b", r"\1<MAC>", text)
    text = re.sub(r"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.])", ip, text)
    text = re.sub(r"(?<![0-9A-Za-z:.])[0-9a-fA-F:]*:[0-9a-fA-F:]*:[0-9a-fA-F:]*(?![0-9A-Za-z:])", ip, text)
    return re.sub(r"(/home|/media)/(?!<)[^/\s]+", r"\1/<USER>", text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("-n", type=int, default=2, help="how many of the newest sessions")
    parser.add_argument("log", nargs="*")
    options = parser.parse_args()
    logs = options.log
    if not logs:
        try:
            found = [e.path for e in os.scandir("/var/log/hypervenom") if re.match(r"\d{8}-\d{6}-", e.name)]
        except PermissionError:
            sys.exit("Run it with sudo")
        except FileNotFoundError:
            found = []
        logs = sorted(found, key=os.path.getmtime)[-max(options.n, 1):]
    if not logs:
        sys.exit("No logs found in /var/log/hypervenom")
    out = ["HyperVenom test report", "kernel now: " + os.uname().release]
    for path in ("/sys/class/dmi/id/product_name", "/sys/class/dmi/id/bios_version"):
        try:
            out.append(os.path.basename(path) + ": " + open(path).read().strip())
        except OSError:
            pass
    for number, path in enumerate(logs, 1):
        out += ["", f"######## session {number} of {len(logs)}", open(path, errors="replace").read()]
    print(clean("\n".join(out), names()))
    print("Read this report before you share it.", file=sys.stderr)


if __name__ == "__main__":
    main()
