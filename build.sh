#!/usr/bin/env bash
# Rouster build. Pulls latch first (beside this repo; see below).
#   Fedora: sudo dnf install gtkmm4.0-devel spdlog-devel cmake gcc-c++ ninja-build
#   Ubuntu: sudo apt install libgtkmm-4.0-dev libspdlog-dev cmake g++ ninja-build
# Ninja is used when installed and the build dir is fresh; ccache / mold are
# picked up by CMake if present.
set -e
cd "$(dirname "${BASH_SOURCE[0]}")"

gen=()
if [[ ! -f build/CMakeCache.txt ]] && command -v ninja >/dev/null 2>&1; then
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

cmake -B build "${gen[@]}" "${latch_def[@]}" "${launcher[@]}" "${linker[@]}"
cmake --build build --target rouster rouster_selftest rouster-helper -j"$(nproc)"
echo ""
echo "Built: ./build/rouster, ./build/rouster_selftest, ./build/rouster-helper"
echo "Smoke: ./build/rouster_selftest"
