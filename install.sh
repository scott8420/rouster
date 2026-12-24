#!/usr/bin/env bash
# Rouster install.
#
#   ./install.sh                 install to ~/.local (no sudo)
#   ./install.sh --release   build an optimised copy in build-release/, install that
#   ./install.sh --system        install to /usr/local (sudo)
#   ./install.sh --prefix DIR    install to DIR
#   ./install.sh --build         run ./build.sh first
#   ./install.sh --helper        ALSO install the root helper + its polkit
#                                action (sudo; always /usr/local/libexec and
#                                /usr/share/polkit-1 -- s013). Alone it is
#                                the helper only: ./install.sh --helper
#
# Installs the binary, the .desktop file, the scalable + symbolic hicolor icons,
# and share/rouster/install-manifest.txt listing every path written, which
# uninstall.sh removes exactly. sudo is used only if the prefix isn't writable.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# --release (see above) may go anywhere on the line: note it, drop it from the
# options the rest of this script reads.
RELEASE=0
BUILD_TREE=build
rel_args=()
for a in "$@"; do
    if [ "$a" = --release ]; then RELEASE=1; BUILD_TREE=build-release; else rel_args+=("$a"); fi
done
set -- ${rel_args[@]+"${rel_args[@]}"}

# A build-release/ made in another folder (the project moved) makes CMake refuse.
# It is only a build folder: start it fresh.
if [ "$RELEASE" = 1 ] && [ -f build-release/CMakeCache.txt ]; then
    was="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' build-release/CMakeCache.txt)"
    if [ "$(realpath -m "$was")" != "$(realpath .)" ]; then
        echo "build-release/ was made for $was -- starting it fresh"
        rm -rf build-release
    fi
fi

APP=rouster
APP_ID=io.github.scott8420.Rouster
PREFIX="$HOME/.local"
DO_BUILD=0
DO_HELPER=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --system) PREFIX=/usr/local ;;
        --prefix) shift; PREFIX="${1:?--prefix needs a directory}" ;;
        --build)  DO_BUILD=1 ;;
        --helper) DO_HELPER=1 ;;
        -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
        *) echo "install.sh: unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

if [ "$RELEASE" = 1 ]; then
    BUILD_DIR=build-release BUILD_TYPE=Release ./build.sh   # it fetches latch too
else
    [[ $DO_BUILD -eq 1 ]] && ./build.sh
fi

# -- The root helper (s013): fixed paths, because the polkit action names the
# program by its exact path. Owned by root, 0755; its own manifest.
if [[ $DO_HELPER -eq 1 ]]; then
    HELPER=/usr/local/libexec/rouster/rouster-helper
    POLICY=/usr/share/polkit-1/actions/$APP_ID.policy
    HMANIFEST=/usr/local/share/rouster/helper-manifest.txt
    if [[ ! -x $BUILD_TREE/rouster-helper ]]; then
        echo "install.sh: $BUILD_TREE/rouster-helper not found -- run ./build.sh (or pass --build)" >&2
        exit 1
    fi
    sudo install -D -o root -g root -m 755 $BUILD_TREE/rouster-helper "$HELPER"
    sudo install -D -o root -g root -m 644 "data/$APP_ID.policy" "$POLICY"
    hm_tmp="$(mktemp)"
    printf '%s\n' "$HELPER" "$POLICY" "$HMANIFEST" > "$hm_tmp"
    sudo install -D -o root -g root -m 644 "$hm_tmp" "$HMANIFEST"
    rm -f "$hm_tmp"
    echo "Installed Rouster's root helper"
    echo "  $HELPER"
    echo "  $POLICY"
    # --helper alone: the app is not reinstalled.
    [[ -x $BUILD_TREE/$APP && -f "$PREFIX/share/$APP/install-manifest.txt" ]] || exit 0
fi
if [[ ! -x $BUILD_TREE/$APP ]]; then
    echo "install.sh: $BUILD_TREE/$APP not found -- run ./build.sh (or pass --build)" >&2
    exit 1
fi

SUDO=()
probe="$PREFIX"
while [[ ! -e "$probe" ]]; do probe="$(dirname "$probe")"; done
if [[ ! -w "$probe" ]]; then SUDO=(sudo); fi

BINDIR="$PREFIX/bin"
APPDIR="$PREFIX/share/applications"
ICONDIR="$PREFIX/share/icons/hicolor"
SHAREDIR="$PREFIX/share/$APP"
MANIFEST="$SHAREDIR/install-manifest.txt"

written=()
put() {  # put SRC DEST MODE
    "${SUDO[@]}" install -D -m "$3" "$1" "$2"
    written+=("$2")
}

tmp_desktop="$(mktemp)"
trap 'rm -f "$tmp_desktop"' EXIT
sed "s|@BINDIR@|$BINDIR|g" "data/$APP_ID.desktop.in" > "$tmp_desktop"

put "$BUILD_TREE/$APP"                                       "$BINDIR/$APP"                                         755
put "$tmp_desktop"                                     "$APPDIR/$APP_ID.desktop"                              644
put "data/$APP_ID.svg"                                 "$ICONDIR/scalable/apps/$APP_ID.svg"                   644
put "resources/icons/scalable/apps/$APP-logo-symbolic.svg" "$ICONDIR/symbolic/apps/$APP_ID-symbolic.svg"      644

manifest_tmp="$(mktemp)"
printf '%s\n' "${written[@]}" "$MANIFEST" > "$manifest_tmp"
"${SUDO[@]}" install -D -m 644 "$manifest_tmp" "$MANIFEST"
rm -f "$manifest_tmp"

command -v gtk-update-icon-cache   >/dev/null && "${SUDO[@]}" gtk-update-icon-cache -q -t -f "$ICONDIR" || true
command -v update-desktop-database >/dev/null && "${SUDO[@]}" update-desktop-database -q "$APPDIR" || true

echo "Installed Rouster to $PREFIX"
echo "  manifest: $MANIFEST"
case ":$PATH:" in *":$BINDIR:"*) ;; *) echo "  note: $BINDIR is not on your PATH" ;; esac
