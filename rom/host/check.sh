#!/bin/sh
# Rebuild the ROM twice from a clean tree and compare both results to
# rom/sc131.bin and to docs/rom-layout.md. Scratch stays under ROM_PROOF
# when that variable is set, otherwise under rom/build/check.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
ROM=$(dirname "$HERE")
REPO=$(dirname "$ROM")
PROOF="${ROM_PROOF:-$ROM/build/check}"

build_once() {
    dest=$1
    proof=$2
    make -C "$REPO/startup" clean
    make -C "$REPO/bank-loader" clean
    rm -rf "$proof"
    mkdir -p "$proof"
    make -C "$REPO/startup"
    make -C "$REPO/bank-loader"
    make -C "$REPO/drives-consoles" PROOF_ROOT="$proof"
    python3 "$ROM/pack.py" \
        --smoke "$REPO/startup/build/smoke.bin" \
        --loader "$REPO/bank-loader/build/loader.bin" \
        --loader-map "$REPO/bank-loader/build/loader.map" \
        --system "$proof/drives-consoles/build/proof.bin" \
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
    --smoke "$REPO/startup/build/smoke.bin" \
    --loader "$REPO/bank-loader/build/loader.bin" \
    --loader-map "$REPO/bank-loader/build/loader.map" \
    --system "$PROOF/b/drives-consoles/build/proof.bin" \
    --expect "$ROM/sc131.bin" \
    --doc "$REPO/docs/rom-layout.md"
sha256sum "$PROOF/sc131-a.bin" "$PROOF/sc131-b.bin" "$ROM/sc131.bin"
echo PASS
