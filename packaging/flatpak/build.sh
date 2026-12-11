#!/usr/bin/env bash
# Build the Flatpak bundle from the release binaries already in build/release.
#   build.sh CHANNEL OUT_FILE      run from the repository root
# No flatpak-builder and no Sdk: nothing compiles, so the tree is laid out
# here and flatpak commits it (build-finish, build-export, build-bundle),
# which needs no runtime installed and downloads nothing. Running the bundle
# needs the runtime named below. Needs flatpak and appstreamcli on PATH;
# LEITA_FLATPAK_STATE moves the working directory (default build/flatpak).
#
# Both binaries go in /app/bin, the window as Leita beside leita, as in the
# release archive. The recorder's unit is left out: a sandbox cannot enable a
# system service. The runtime supplies glibc, all the binaries load; SDL3 is
# linked in and opens libwayland and libX11 at run time; libcurl, opened only
# to activate a licence, comes with the runtime.
#
# CHANNEL, stable or devel, is the bundle's branch, so an installed copy
# updates in place; the justfile's package-channel decides it from the version,
# for this and for the snap's grade.
set -euo pipefail

if [ $# -ne 2 ]; then
    echo "usage: build.sh CHANNEL OUT_FILE (from the repository root)" >&2
    exit 2
fi
branch=$1
out=$2
case "$branch" in
stable | devel) ;;
*) echo "flatpak: CHANNEL is stable or devel, not $branch" >&2; exit 2 ;;
esac
app=dev.mordaunt.Leita
runtime=org.freedesktop.Platform
sdk=org.freedesktop.Sdk
runtime_version=26.08
state=${LEITA_FLATPAK_STATE:-build/flatpak}

for tool in flatpak appstreamcli; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "flatpak: $tool is not on PATH" >&2
        exit 1
    fi
done
for f in build/release/leita build/release/app/Leita packaging/linux/$app.desktop \
    packaging/linux/$app.metainfo.xml branding/mark-light.svg LICENSE.md THIRD_PARTY.md; do
    if [ ! -f "$f" ]; then
        echo "flatpak: $f is missing; run from the repository root after a release build" >&2
        exit 1
    fi
done

# Flatpak's name for the architecture is uname's.
arch=$(uname -m)
case "$arch" in
x86_64 | aarch64) ;;
*) echo "flatpak: no bundle is built for $arch" >&2; exit 1 ;;
esac

dir=$state/app
rm -rf "$dir" "$state/repo"
mkdir -p "$dir/files" "$(dirname "$out")"
# What flatpak build-init writes, which needs the Sdk installed to write it.
cat > "$dir/metadata" <<META
[Application]
name=$app
runtime=$runtime/$arch/$runtime_version
sdk=$sdk/$arch/$runtime_version
META

install -Dm755 build/release/leita "$dir/files/bin/leita"
install -Dm755 build/release/app/Leita "$dir/files/bin/Leita"
install -Dm644 packaging/linux/$app.desktop "$dir/files/share/applications/$app.desktop"
install -Dm644 packaging/linux/$app.metainfo.xml "$dir/files/share/metainfo/$app.metainfo.xml"
install -Dm644 branding/mark-light.svg "$dir/files/share/icons/hicolor/scalable/apps/$app.svg"
install -Dm644 LICENSE.md THIRD_PARTY.md -t "$dir/files/share/doc/leita"

# The catalogue entry software centres read, as flatpak-builder composes it.
appstreamcli compose --prefix=/ --origin="$app" --result-root="$dir/files" \
    --data-dir="$dir/files/share/app-info/xmls" \
    --icons-dir="$dir/files/share/app-info/icons/flatpak" \
    --components="$app" "$dir/files" > "$state/compose.log" 2>&1 || {
    cat "$state/compose.log" >&2
    echo "flatpak: appstreamcli compose failed; it needs its compose addon and, for the SVG icon, librsvg's loader" >&2
    exit 1
}

# What the sandbox is given. The window: Wayland, and X11 only where there
# is no Wayland; ipc is the shared memory X11 needs. Run without the dri
# device on the 26.08 runtime, the window opened and Mesa printed EGL
# failures on stderr. The network is licence activation and webhooks. A disk analyser
# reads the whole disk and deletes from it at the user's request, so a
# portal's one-folder-at-a-time grant would not do; host leaves out the
# host's /tmp, which the sandbox replaces with its own.
flatpak build-finish "$dir" --command=Leita \
    --socket=wayland --socket=fallback-x11 --share=ipc --device=dri \
    --share=network --filesystem=host > /dev/null

flatpak build-export --arch="$arch" "$state/repo" "$dir" "$branch" > /dev/null
rm -f "$out"
flatpak build-bundle --arch="$arch" "$state/repo" "$out" "$app" "$branch" \
    --runtime-repo=https://dl.flathub.org/repo/flathub.flatpakrepo
ls -l "$out"
