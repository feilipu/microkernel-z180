#!/bin/sh
# tests/storage/lifecycle/check.sh
#
# Copyright (c) December 2026 Phillip Stevens (feilipu)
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
# Product shell slot lifecycle. cpm . 1 mounts bank 1 and returns.
# Ctrl-] moves port 0 onto that client. DIR lists the fixture.
# exit returns the port to the shell. banks reports cold.
# rmb 1 clears the slot. A later cpm . 1 starts the CCP again.
# The fixture root is empty, so directory entries A and B are planted.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD="$REPO/build/images/product"
PROOF="$REPO/build/proofs/lifecycle"

TICKS=$(sh "$REPO/tests/host/ticks.sh")

mkdir -p "$PROOF"
make -C "$REPO/src/kernel" product

FAT="$PROOF/fat16.bin"
mkdir -p "$PROOF/cpm-src/A" "$PROOF/cpm-src/B"
python3 - "$PROOF/cpm-src" << 'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
(src / "A" / "SRC_A.TXT").write_bytes(bytes([0x41]) * 128)
(src / "B" / "SRC_B.TXT").write_bytes(bytes([0x42]) * 128)
PY
python3 "$REPO/tests/fixtures/mkfat_system.py" "$FAT" --src "$PROOF/cpm-src"
python3 - "$FAT" << 'PY'
import struct, sys
from pathlib import Path
path = Path(sys.argv[1])
image = bytearray(path.read_bytes())
bps = struct.unpack_from("<H", image, 11)[0]
reserved = struct.unpack_from("<H", image, 14)[0]
fats = image[16]
spf = struct.unpack_from("<H", image, 22)[0]
root = (reserved + fats * spf) * bps

def plant(off, letter, cluster):
    image[off:off + 11] = letter.encode() + b" " * 10
    image[off + 11] = 0x10
    for i in range(12, 32):
        image[off + i] = 0
    struct.pack_into("<H", image, off + 26, cluster & 0xFFFF)
    struct.pack_into("<H", image, off + 20, (cluster >> 16) & 0xFFFF)

plant(root, "A", 2)
plant(root + 32, "B", 6)
path.write_bytes(image)
PY

set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|^1D|DIR|exit|banks|rmb 1|cpm . 1|^1D|DIR|exit|banks' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$FAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 80000000 "$BUILD/system-raw.bin" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$PROOF/banner.txt" "$PROOF/ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
needles = [
    "Bank 1",
    "A>",
    "SRC_A",
    "Exiting CP/M",
    "1 cold",
    "Deleted Bank: 1",
    "Bank 1",
    "A>",
    "SRC_A",
    "Exiting CP/M",
    "1 cold",
]
fail = []
pos = 0
for needle in needles:
    at = text.find(needle, pos)
    if at < 0:
        fail.append(f"missing {needle!r} after {pos}")
    else:
        pos = at + len(needle)
if "client 0" in text:
    fail.append("print client ran")
if "busy" in text:
    fail.append("held slot was not refused")
if "no drives" in text:
    fail.append("cpm 1 did not enter the client")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("lifecycle PASS")
PY
