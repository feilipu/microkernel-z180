#!/bin/sh
# Rebuild the ROM twice from a clean tree and compare both results to
# rom/sc131.bin and to docs/rom/rom-layout.md.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../..")
ROM="$REPO/rom"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF="${ROM_PROOF:-$BUILD_ROOT/rom}"

build_once() {
    dest=$1
    sub=$2
    rm -rf "$sub"
    mkdir -p "$sub"
    make -C "$REPO/src/boot" all BUILD_ROOT="$sub"
    make -C "$REPO/src/kernel" all BUILD_ROOT="$sub"
    python3 "$ROM/pack.py" \
        --smoke "$sub/images/boot-smoke/smoke.bin" \
        --loader "$sub/images/boot-loader/loader.bin" \
        --loader-map "$sub/images/boot-loader/loader.map" \
        --system "$sub/images/system/system.bin" \
        --output "$dest"
}

mkdir -p "$PROOF"
echo "rebuild 1"
build_once "$PROOF/sc131-a.bin" "$PROOF/a"
echo "rebuild 2"
build_once "$PROOF/sc131-b.bin" "$PROOF/b"
cmp "$PROOF/sc131-a.bin" "$PROOF/sc131-b.bin"
cmp "$PROOF/sc131-a.bin" "$ROM/sc131.bin"
python3 "$ROM/pack.py" \
    --smoke "$PROOF/b/images/boot-smoke/smoke.bin" \
    --loader "$PROOF/b/images/boot-loader/loader.bin" \
    --loader-map "$PROOF/b/images/boot-loader/loader.map" \
    --system "$PROOF/b/images/system/system.bin" \
    --expect "$ROM/sc131.bin" \
    --doc "$REPO/docs/rom/rom-layout.md"
sha256sum "$PROOF/sc131-a.bin" "$PROOF/sc131-b.bin" "$ROM/sc131.bin"
echo PASS
