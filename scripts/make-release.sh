#!/bin/bash
# Packs the committed source for testers, in dist/. Sends nothing.
#     scripts/make-release.sh TAG
# Stops if the package has something that must not be shared. There are no built images in it:
# they contain firmware that may not be redistributable.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=${1:?usage: scripts/make-release.sh TAG}
[ -z "$(git status --porcelain)" ] || { echo "error: commit the changes first" >&2; exit 1; }
[ "$(git rev-parse "$tag^{commit}")" = "$(git rev-parse HEAD)" ] || { echo "error: $tag is not the current version" >&2; exit 1; }
name=PS5-HyperVenom-$tag work=$(mktemp -d); trap 'find "$work" -delete' EXIT
git archive --prefix="$name/" "$tag" | tar -x -C "$work"
problems=$(cd "$work/$name"
    find . -type f -size +3M
    find . -type f \( -name '*.img' -o -name '*.ko' -o -name '*.elf' -o -name 'vmlinuz*' -o -name 'bzImage*' -o -name '*.squashfs' -o -name '*.log' \)
    grep -rnIE '[A-Za-z0-9._%+-]+@(gmail|hotmail|outlook|yahoo|icloud)\.|/home/ps5/|BEGIN [A-Z ]*PRIVATE KEY|sk-ant-|gh[pousr]_[A-Za-z0-9]{20}' . --exclude=make-release.sh | cut -c1-160
    # Words of this computer: its drives and its name.
    { lsblk -dnro SERIAL; uname -n; } | grep -E '.{6}' | sort -u | while read -r word; do grep -rlIF -- "$word" . || true; done) || true
[ -z "$problems" ] || { echo "error: this must not be shared:" >&2; echo "$problems" >&2; exit 1; }
mkdir -p dist
git archive --format=tar.gz --prefix="$name/" -o "dist/$name.tar.gz" "$tag"
(cd dist && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256" && sha256sum -c "$name.tar.gz.sha256")
echo "$(tar -tzf "dist/$name.tar.gz" | grep -vc '/$') files, $(du -h "dist/$name.tar.gz" | cut -f1): dist/$name.tar.gz"
