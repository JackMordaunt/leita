#!/usr/bin/env bash
# Pack the snap from the release build already there, with no snapcraft:
#   packaging/snap/build.sh VERSION CHANNEL OUT_FILE
# Run from the repository root. VERSION is the build's version (v1.2.0, or
# what git describe gives); CHANNEL, stable or devel, is the snap's grade,
# which the justfile's package-channel decides from VERSION, for this and for
# the Flatpak's branch; OUT_FILE is the .snap to write, replaced if it
# exists. Reads build/release/leita and build/release/app/Leita, and needs
# mksquashfs (squashfs-tools) on PATH. SOURCE_DATE_EPOCH, if set, fixes the
# timestamps, as the justfile's package recipes do.
set -euo pipefail

if [ "$#" -ne 3 ]; then
    echo "usage: packaging/snap/build.sh VERSION CHANNEL OUT_FILE" >&2
    exit 2
fi
version=$1
grade=$2
out=$3
case "$grade" in
stable | devel) ;;
*) echo "snap: CHANNEL is stable or devel, not $grade" >&2; exit 2 ;;
esac

if ! command -v mksquashfs >/dev/null 2>&1; then
    echo "snap: mksquashfs not found on PATH; install squashfs-tools" >&2
    exit 1
fi

here=packaging/snap
for f in build/release/leita build/release/app/Leita "$here/snap.yaml" "$here/leita.desktop" \
    branding/mark-light.svg LICENSE.md THIRD_PARTY.md; do
    if [ ! -f "$f" ]; then
        echo "snap: $f not found; run from the repository root, after a release build" >&2
        exit 1
    fi
done

m=$(uname -m)
case "$m" in
x86_64) arch=amd64 ;;
aarch64) arch=arm64 ;;
*) echo "snap: no snap architecture for $m" >&2; exit 1 ;;
esac

# A snap's version is at most 32 characters of [a-zA-Z0-9:.+~-], beginning
# with a letter or digit and ending in one or in + or ~. v1.2.0 is 1.2.0; a
# character outside the set becomes a dot, and the end is trimmed to fit.
# The store keeps a devel grade out of stable and candidate.
snapver=${version#v}
snapver=${snapver//[^a-zA-Z0-9:.+~-]/.}
snapver=${snapver:0:32}
while [[ $snapver =~ [^a-zA-Z0-9+~]$ ]]; do
    snapver=${snapver%?}
done
if ! [[ $snapver =~ ^[a-zA-Z0-9]([a-zA-Z0-9:.+~-]{0,30}[a-zA-Z0-9+~])?$ ]]; then
    echo "snap: version \"$version\" cannot be made a snap version (got \"$snapver\")" >&2
    exit 1
fi

# The snap holds the window and the command and none of their libraries,
# which are the host's, so a binary that loads libstdc++ would start only
# where the system's is new enough.
for b in build/release/leita build/release/app/Leita; do
    if readelf -d "$b" | grep -q 'libstdc++'; then
        echo "snap: $b loads libstdc++, which the snap does not carry; build at the glibc floor (LEITA_GLIBC_FLOOR)" >&2
        exit 1
    fi
done

tree=$(mktemp -d)
trap 'rm -rf "$tree"' EXIT

mkdir -p "$tree/bin" "$tree/meta/gui" "$tree/usr/share/doc/leita"
install -m 755 build/release/leita "$tree/bin/leita"
install -m 755 build/release/app/Leita "$tree/bin/Leita"
sed -e '/^#/d' -e "s|__VERSION__|$snapver|" -e "s|__GRADE__|$grade|" -e "s|__ARCH__|$arch|" \
    "$here/snap.yaml" >"$tree/meta/snap.yaml"
install -m 644 "$here/leita.desktop" "$tree/meta/gui/leita.desktop"
install -m 644 branding/mark-light.svg "$tree/meta/gui/icon.svg"
install -m 644 LICENSE.md "$tree/usr/share/doc/leita/LICENSE.md"
install -m 644 THIRD_PARTY.md "$tree/usr/share/doc/leita/THIRD_PARTY.md"
chmod 755 "$tree" "$tree/bin" "$tree/meta" "$tree/meta/gui" "$tree/usr" "$tree/usr/share" \
    "$tree/usr/share/doc" "$tree/usr/share/doc/leita"

if [ -n "${SOURCE_DATE_EPOCH:-}" ]; then
    find "$tree" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
fi

mkdir -p "$(dirname "$out")"
out=$(cd "$(dirname "$out")" && pwd)/$(basename "$out")
rm -f "$out"

# snap pack's own mksquashfs call (snapd, snap/squashfs/squashfs.go, Build):
# the tree's contents, -noappend -comp xz -no-fragments -no-progress, and for
# an app snap -all-root -no-xattrs, so root owns every file whoever packed it.
(cd "$tree" && mksquashfs . "$out" -noappend -comp xz -no-fragments -no-progress -all-root -no-xattrs >/dev/null)

# snap pack grows a snap under 16384 bytes to that size (MinimumSnapSize).
size=$(stat -c %s "$out")
if [ "$size" -lt 16384 ]; then
    truncate -s 16384 "$out"
fi

echo "snap: $out (version $snapver, grade $grade, $arch)"
