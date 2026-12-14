#!/usr/bin/env python3
"""Downloads a system published as a container image (Bazzite and other "atomic" ones)
and puts its files in a folder, as a normal Linux tree:

    sudo scripts/fetch-image.py ghcr.io/ublue-os/bazzite:stable FOLDER

Each layer is checked against its SHA-256 before it is opened. An interrupted download
goes on where it stopped. Needs root, to keep owners and capabilities."""
import hashlib, json, os, shutil, subprocess, sys, time, urllib.request
from pathlib import Path

if len(sys.argv) != 3 or os.geteuid():
    sys.exit(__doc__)
host, _, rest = sys.argv[1].partition("/")
repo, _, tag = rest.rpartition(":")
root = Path(sys.argv[2]).resolve()
if not root.is_dir() or root == Path("/"):
    sys.exit("error: FOLDER must exist, and not be /")
TYPES = ", ".join("application/vnd." + t for t in ("oci.image.index.v1+json", "oci.image.manifest.v1+json",
        "docker.distribution.manifest.v2+json", "docker.distribution.manifest.list.v2+json"))
token, token_time = "", 0

def ask(path, retries=6):
    global token, token_time
    for attempt in range(retries):
        try:
            if time.time() - token_time > 200:
                with urllib.request.urlopen(f"https://{host}/token?scope=repository:{repo}:pull", timeout=60) as r:
                    token, token_time = json.load(r)["token"], time.time()
            return urllib.request.urlopen(urllib.request.Request(f"https://{host}/v2/{repo}/{path}",
                   headers={"Authorization": "Bearer " + token, "Accept": TYPES}), timeout=60)
        except OSError as error:
            if attempt == retries - 1: raise
            print("retrying:", error, flush=True); token_time = 0; time.sleep(5 * (attempt + 1))

def checked(digest):
    data = ask("manifests/" + digest).read()
    if digest.startswith("sha256:") and hashlib.sha256(data).hexdigest() != digest[7:]:
        sys.exit("error: damaged manifest")
    return json.loads(data)

def inside(path):
    """A path of a layer, with its folder's links followed, but never out of the root."""
    parent = (root / path).parent
    if not parent.resolve().is_relative_to(root):
        sys.exit(f"error: {path} leaves the folder")
    return root / path

state = root / ".layers-done"
done = state.read_text().split() if state.exists() else []
manifest = checked(tag)
if "manifests" in manifest:
    manifest = checked(next(m["digest"] for m in manifest["manifests"] if m["platform"]["architecture"] == "amd64"))
layers = manifest["layers"]
if done != [l["digest"] for l in layers[:len(done)]]:
    sys.exit("error: FOLDER has another version, half done")
total = sum(l["size"] for l in layers) / 1e9
print(f"{len(layers)} layers, {total:.2f} GB to download", flush=True)
work = root / ".layer"
for n, layer in enumerate(layers, 1):
    if n <= len(done): continue
    for attempt in range(6):
        sha = hashlib.sha256()
        try:
            with ask("blobs/" + layer["digest"]) as r, open(work, "wb") as f:
                while block := r.read(1 << 20):
                    sha.update(block); f.write(block)
        except OSError as error:
            print("retrying:", error, flush=True); time.sleep(5); continue
        if "sha256:" + sha.hexdigest() == layer["digest"]: break
    else:
        sys.exit("error: a layer does not match its SHA-256")
    pack = {"zstd": ["--zstd"], "gzip": ["-z"]}.get(layer["mediaType"].rsplit("+", 1)[-1].rsplit(".", 1)[-1], ["-a"])
    names = subprocess.run(["tar", *pack, "--quoting-style=literal", "-tf", work], check=True, capture_output=True, text=True).stdout.splitlines()
    for name in names: # files that this layer deletes from the ones before
        folder, _, last = name.rstrip("/").rpartition("/")
        if last == ".wh..wh..opq":
            for old in inside(name).parent.iterdir():
                shutil.rmtree(old) if old.is_dir() and not old.is_symlink() else old.unlink()
        elif last.startswith(".wh."):
            old = inside(f"{folder}/{last[4:]}" if folder else last[4:])
            if old.is_dir() and not old.is_symlink(): shutil.rmtree(old)
            elif old.is_symlink() or old.exists(): old.unlink()
    subprocess.run(["tar", *pack, "-xpf", work, "-C", root, "--numeric-owner", "--keep-directory-symlink", "--exclude=.wh.*",
                    "--xattrs", "--xattrs-include=security.capability", "--xattrs-include=user.*", "--warning=no-timestamp"], check=True)
    with open(state, "a") as f: f.write(layer["digest"] + "\n")
    if n % 16 == 0 or n == len(layers): print(f"layer {n} of {len(layers)}", flush=True)
work.unlink(missing_ok=True); state.unlink()
print("IMAGE READY")
