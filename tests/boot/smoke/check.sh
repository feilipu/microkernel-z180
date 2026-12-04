#!/bin/sh
# tests/boot/smoke/check.sh
#
# Copyright (c) November 2026 Phillip Stevens (feilipu)
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# Assemble the smoke image, run it under z88dk-ticks, and check the banner.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$REPO/src/boot"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/boot-smoke"
PROOF="$PROOF_ROOT/boot-smoke"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/host-io.txt" "$PROOF/banner.txt" "$PROOF/ticks.err" "$BUILD/asm.err"

# Source path stays relative so -O does not mirror an absolute prefix.
# The helper list matches src/boot/Makefile. +scz180's config_private.inc
# selects l_z180_mulu_32_32x32, l_small_divu_32_32x32, and l_small_lsr_dehl.
Z88DK=/home/phillip/src/z88dk
rm -f "$BUILD"/smoke.bin "$BUILD"/smoke_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. \
    -I"$Z88DK/libsrc/target/scz180/obj" -O"$BUILD" \
    smoke.asm \
    "$Z88DK/libsrc/math/integer/l_mulu_32_32x32.asm" \
    "$Z88DK/libsrc/math/integer/z180/l_z180_mulu_32_32x32.asm" \
    "$Z88DK/libsrc/math/integer/z180/l_z180_mulu_32_16x16.asm" \
    "$Z88DK/libsrc/math/integer/l_divu_32_32x32.asm" \
    "$Z88DK/libsrc/math/integer/small/l_small_divu_32_32x32.asm" \
    "$Z88DK/libsrc/math/integer/l_divu_32_32x16.asm" \
    "$Z88DK/libsrc/math/integer/small/l_small_divu_32_32x16.asm" \
    "$Z88DK/libsrc/l/util/5-z80/long/l_lsr_dehl.asm" \
    "$Z88DK/libsrc/l/util/5-z80/long/small/l_small_lsr_dehl.asm" \
    "$Z88DK/libsrc/error/z80/error_divide_by_zero_mc.asm" \
    "$Z88DK/libsrc/error/z80/error_edom_mc.asm" \
    "$Z88DK/libsrc/error/z80/errno_mc.asm" \
    "$Z88DK/libsrc/error/z80/error_mc.asm" \
    "$Z88DK/libsrc/error/z80/_errno.asm" \
    "$Z88DK/libsrc/error/z80/error_lznc.asm" \
    "$Z88DK/libsrc/error/z80/error_znc.asm" \
    ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem smoke --length 65536 \
    --at code_boot=0 --before code_boot=0xEFFF \
    --at bss_common=0xF000 \
    --at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

BIN="$BUILD/smoke.bin"
MAP="$BUILD/smoke.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    ls -l "$BUILD" >&2
    exit 1
fi

export MK_STARTUP_PROOF="$PROOF/host-io.txt"
set +e
"$TICKS" -mz180 -x "$MAP" -end smoke_done -int 800 -lua "$REPO/tests/models/boot-smoke.lua" \
    -no-cycles -counter 40000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$PROOF/banner.txt" "$PROOF/host-io.txt" "$PROOF/ticks.err" << 'PY'
import pathlib, sys
bin_path, map_path, banner_path, host_path, err_path = map(pathlib.Path, sys.argv[1:])
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
host = host_path.read_text() if host_path.exists() else ""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

syms = {}
for line in map_path.read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=":
        raw = parts[2]
        if raw.startswith("$"):
            raw = raw[1:]
        try:
            syms[parts[0]] = int(raw, 16)
        except ValueError:
            pass

need(syms.get("ca1_base") == 0xF000, f"ca1_base {syms.get('ca1_base')}")
need(syms.get("vec_base") == 0xFFE0, f"vec_base {syms.get('vec_base')}")
need(syms.get("code_end", 0x10000) < 0xF000, f"code_end {syms.get('code_end')}")
need(syms.get("__code_boot_head") == 0, f"code_boot {syms.get('__code_boot_head')}")
need(syms.get("__bss_common_head") == 0xF000, f"bss_common {syms.get('__bss_common_head')}")
need(syms.get("__code_vectors_head") == 0xFFE0, f"code_vectors {syms.get('__code_vectors_head')}")
need(syms.get("__code_vectors_tail") == 0xFFF2, f"vectors tail {syms.get('__code_vectors_tail')}")
end = syms.get("ca1_data_end")
need(end is not None, "ca1_data_end missing")
free = None
if end is not None:
    free = 0xFFDE - 128 - end
    need(0 < free < 4096, f"free {free}")

need(blob.count(bytes([0x3E, 0xF0, 0xED, 0x39, 0xFA])) == 1, "CBAR write is not the single 0xF0")
need(bytes([0x3E, 0xE0, 0xED, 0x39, 0xFA]) not in blob, "CBAR 0xE0 is present")
need(bytes([0x3E, 0x80, 0xED, 0x39, 0xF9]) not in blob, "BBR 0x80 is present")
need(bytes([0xAF, 0xED, 0x39, 0xF9]) in blob, "BBR 0x00 write missing")
need(b"+scz180" not in blob, "stock startup name linked")

need("counter limit" not in err, "ticks hit the cycle counter")
need("CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 " in banner, "register banner mismatch:\n" + banner)
need(" HZ=256 " in banner, "tick rate is not 256:\n" + banner)
if free is not None:
    need(f" FREE={free} " in banner, f"FREE is not {free}:\n" + banner)
need(" LED=1 " in banner, "LED toggle count is not 1:\n" + banner)
need("OVRN=0 RX=64 SUM=2016\n" in banner, "flood line mismatch:\n" + banner)

def field(name):
    for line in host.splitlines():
        if line.startswith(name + "="):
            return line.split("=", 1)[1]
    return ""

need(field("ICR") == "C0", "ICR " + field("ICR"))
need(field("RCR") == "00", "RCR " + field("RCR"))
need(field("DCNTL") == "60", "DCNTL " + field("DCNTL"))
need(field("CMR") == "80", "CMR " + field("CMR"))
need(field("CCR") == "80", "CCR " + field("CCR"))
need(field("IL") == "E0", "IL " + field("IL"))
need(field("RLDR") == "7199", "RLDR " + field("RLDR"))
need(field("TCR") == "11", "TCR " + field("TCR"))
need(field("CNTLA") == "65", "CNTLA " + field("CNTLA"))
need(field("CNTLB") == "01", "CNTLB " + field("CNTLB"))
need(field("HOST_OVRN") == "0", "HOST_OVRN " + field("HOST_OVRN"))
need(field("FLOOD_SENT") == "64", "FLOOD_SENT " + field("FLOOD_SENT"))
need(field("LED_WRITES") == "1", "LED_WRITES " + field("LED_WRITES"))
need(field("LED0") == "04", "LED0 " + field("LED0"))
need("bad=0" in host.split("CBAR=", 1)[-1].split("\n", 1)[0], "CBAR bad write")
need("bad=0" in host.split("BBR=", 1)[-1].split("\n", 1)[0], "BBR bad write")

print("BANNER")
print(banner, end="" if banner.endswith("\n") else "\n")
print(f"FREE_BYTES={free}")
print(f"CA1_DATA_END={end:#06x}" if end is not None else "CA1_DATA_END=?")
print(f"CODE_END={syms.get('code_end'):#06x}" if "code_end" in syms else "CODE_END=?")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
