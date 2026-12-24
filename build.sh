#!/usr/bin/env bash
# Rouster build. Pulls latch first (beside this repo; see below).
#   Fedora: sudo dnf install gtkmm4.0-devel spdlog-devel cmake gcc-c++ ninja-build
#   Ubuntu: sudo apt install libgtkmm-4.0-dev libspdlog-dev cmake g++ ninja-build
# Ninja is used when installed and the build dir is fresh; ccache / mold are
# picked up by CMake if present.
set -e
cd "$(dirname "${BASH_SOURCE[0]}")"

# ── Dependencies ──────────────────────────────────────────────────────────────
# If something the build needs is missing, say what it is and print the line
# that installs it. This never installs anything itself.
#   ./build.sh --deps        only check; lists the optional extras too
#   SKIP_DEPS=1 ./build.sh   build without checking
# req/opt | test (any one passing will do) | what it is | Fedora | Debian/Ubuntu | Arch
DEPS=(
    "req|cmd:cmake|cmake (runs the build)|cmake|cmake|cmake"
    "req|cmd:c++|a C++ compiler|gcc-c++|g++|gcc"
    "req|cmd:make,cmd:ninja|make|make|make|make"
    "req|cmd:pkg-config|pkg-config (finds libraries)|pkgconf-pkg-config|pkg-config|pkgconf"
    "req|cmd:glib-compile-resources|GLib tools (pack the icons)|glib2-devel|libglib2.0-dev-bin|glib2-devel"
    "req|pc:gtkmm-4.0|gtkmm 4 (the windows and buttons)|gtkmm4.0-devel|libgtkmm-4.0-dev|gtkmm-4.0"
    "req|pc:spdlog,hdr:spdlog/spdlog.h|spdlog (logging)|spdlog-devel|libspdlog-dev|spdlog"
    "req|cmd:git|git (fetches the latch library)|git|git|git"
)

dep_found() {   # dep_found "kind:name,kind:name" -- true if any one is here
    local t m IFS=,
    for t in $1; do
        case $t in
            cmd:*)  if command -v "${t#cmd:}" >/dev/null 2>&1; then return 0; fi ;;
            pc:*)   if pkg-config --exists "${t#pc:}" >/dev/null 2>&1; then return 0; fi ;;
            hdr:*)  if echo "#include <${t#hdr:}>" | "${CXX:-c++}" -E -x c++ - >/dev/null 2>&1; then return 0; fi ;;
            perl:*) m="${t#perl:}"
                    if perl -e "use ${m// /; use };" >/dev/null 2>&1; then return 0; fi ;;
        esac
    done
    return 1
}

check_deps() {   # check_deps req|opt -- lists what's missing; true if nothing is
    local want=$1 col=0 tool="" ids="" row need test what fed deb arch pkg
    local lacking=() pkgs=()
    if [ -r /etc/os-release ]; then ids=" $(. /etc/os-release; echo "${ID:-} ${ID_LIKE:-}") "; fi
    case $ids in
        *" fedora "*|*" rhel "*)   tool="sudo dnf install"; col=1 ;;
        *" debian "*|*" ubuntu "*) tool="sudo apt install"; col=2 ;;
        *" arch "*)                tool="sudo pacman -S --needed"; col=3 ;;
    esac
    for row in "${DEPS[@]}"; do
        IFS='|' read -r need test what fed deb arch <<< "$row"
        if [ "$need" != "$want" ] || dep_found "$test"; then continue; fi
        case $col in 1) pkg=$fed ;; 2) pkg=$deb ;; 3) pkg=$arch ;; *) pkg="-" ;; esac
        if [ $col != 0 ] && [ "$pkg" = "-" ]; then what="$what -- not packaged for this system"; fi
        lacking+=("$what")
        if [ "$pkg" != "-" ] && [[ " ${pkgs[*]-} " != *" $pkg "* ]]; then pkgs+=("$pkg"); fi
    done
    if [ ${#lacking[@]} -eq 0 ]; then return 0; fi
    echo ""
    if [ "$want" = req ]; then echo "Rouster needs these before it can build:"
    else echo "Optional -- Rouster builds without these, but does more with them:"; fi
    echo ""
    printf '    %s\n' "${lacking[@]}"
    echo ""
    if [ ${#pkgs[@]} -gt 0 ]; then
        echo "To install:"
        echo ""
        echo "    $tool ${pkgs[*]}"
        echo ""
    elif [ $col = 0 ]; then
        echo "Install the development packages for these with your system's package manager."
        echo ""
    fi
    return 1
}

if [ "${1:-}" = "--deps" ]; then
    ok=0
    if check_deps req; then echo "Rouster: everything needed to build is installed."; else ok=1; fi
    check_deps opt || true
    exit $ok
elif [ "${SKIP_DEPS:-0}" != 1 ] && ! check_deps req; then
    echo "Then run this again. (Nothing was installed or built."
    echo "To build without this check: SKIP_DEPS=1 ./build.sh)"
    exit 1
fi
# ──────────────────────────────────────────────────────────────────────────────


# install.sh --release sets these; on its own this builds build/ as always.
BUILD_DIR="${BUILD_DIR:-build}"
type=()
if [[ -n "${BUILD_TYPE:-}" ]]; then type=(-DCMAKE_BUILD_TYPE="$BUILD_TYPE"); fi

gen=()
if [[ ! -f "$BUILD_DIR/CMakeCache.txt" ]] && command -v ninja >/dev/null 2>&1; then
    gen=(-G Ninja)
fi
launcher=()
if command -v ccache >/dev/null 2>&1; then
    launcher=(-DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_C_COMPILER_LAUNCHER=ccache)
fi
linker=()
if command -v mold >/dev/null 2>&1; then
    linker=(-DCMAKE_LINKER_TYPE=MOLD)
fi

# latch (s021, Scott): the shared door's source lives beside this repo
# (<dir>/latch-project/latch). Clone it there if it's missing; pull it if it's
# there. Fast-forward only, and never over local changes -- a latch you're
# editing is left exactly as it is. Offline or any git error: say so and build
# with what's there (or the installed latch). ROUSTER_NO_PULL=1 skips this;
# LATCH_DIR=... points somewhere else.
latch_dir="${LATCH_DIR:-$PWD/../../latch-project/latch}"
latch_url="https://github.com/scott8420/latch.git"
latch_def=()
[[ -n "${LATCH_DIR:-}" ]] && latch_def=(-DLATCH_DIR="$LATCH_DIR")
if [[ "${ROUSTER_NO_PULL:-}" == 1 ]]; then
    echo "latch: not pulled (ROUSTER_NO_PULL=1)"
elif ! command -v git >/dev/null 2>&1; then
    echo "latch: git not found -- not pulled"
elif [[ -d "$latch_dir/.git" ]]; then
    if [[ -n "$(git -C "$latch_dir" status --porcelain 2>/dev/null)" ]]; then
        echo "latch: $latch_dir has local changes -- not pulled"
    elif git -C "$latch_dir" pull --ff-only -q; then
        echo "latch: up to date, $(git -C "$latch_dir" log --oneline -1)"
    else
        echo "latch: pull failed -- building with $(git -C "$latch_dir" log --oneline -1)"
    fi
elif [[ ! -e "$latch_dir" ]]; then
    mkdir -p "$(dirname "$latch_dir")"
    if git clone -q "$latch_url" "$latch_dir"; then
        echo "latch: cloned to $latch_dir, $(git -C "$latch_dir" log --oneline -1)"
    else
        rm -rf "$latch_dir"
        echo "latch: clone failed -- using the installed latch if there is one"
    fi
else
    echo "latch: $latch_dir isn't a git clone -- not pulled"
fi

cmake -B "$BUILD_DIR" "${type[@]}" "${gen[@]}" "${latch_def[@]}" "${launcher[@]}" "${linker[@]}"
cmake --build "$BUILD_DIR" --target rouster rouster_selftest rouster-helper -j"$(nproc)"
echo ""
echo "Built: ./$BUILD_DIR/rouster, ./$BUILD_DIR/rouster_selftest, ./$BUILD_DIR/rouster-helper"
echo "Smoke: ./$BUILD_DIR/rouster_selftest"
