#!/bin/sh
# tests/storage/product/check.sh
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
# Build the product image and run the yash shell under z88dk-ticks.
# The shell is the priority 3 client. It blocks on FN_CONIN.
# help, banks, and cpm 0 do not mount the card.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD="$REPO/build/images/product"
PROOF="$REPO/build/proofs/product"
MON="$REPO/build/images/monitor/monitor.bin"

mkdir -p "$PROOF"
make -C "$REPO/src/kernel" product

python3 - "$BUILD/kern.bin" "$BUILD/system.map" "$MON" << 'PY'
import pathlib, sys
img = pathlib.Path(sys.argv[1]).read_bytes()
mon = pathlib.Path(sys.argv[3]).read_bytes()
text = pathlib.Path(sys.argv[2]).read_text()
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

need(img[:0x1000] == mon[:0x1000], "sector 0 differs from the seated shell")
need(img[0x7B:0x85] == bytes.fromhex("afed39f8ed39f9c30000"), "fl_reset moved")
need(img[0x1000] == 0xC3, "entry at 0x1000 is not a jump")
syms = {}
for line in text.splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
        try:
            syms[parts[0]] = int(parts[2][1:], 16)
        except ValueError:
            pass
need(syms.get("shell_main") == 0x1000, f"shell_main {syms.get('shell_main')}")
tail = syms.get("__bss_compiler_tail")
need(tail is not None and tail < 0xC000, f"bank tail {tail}")
common = syms.get("common_code_end")
need(common is not None and common <= 0xFF5D, f"common_code_end {common}")
if fail:
    print("\n".join(fail))
    raise SystemExit(1)
print(f"image ok shell_main=0x1000 bank_tail={tail:#06x} common={common:#06x}")
PY

FAT="$PROOF/fat16.bin"
if [ ! -f "$FAT" ]; then
    # The product disk thread does not mount. The model still opens a file.
    dd if=/dev/zero of="$FAT" bs=512 count=2 status=none
fi

set +e
MK_PRODUCT_SHELL=1 \
MK_DRIVES_CONSOLES_PROOF="$PROOF/host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$FAT" \
    z88dk-ticks -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 100000000 "$BUILD/system-raw.bin" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$PROOF/banner.txt" "$PROOF/ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
needles = [
    "SC131 yash",
    "SC131 yash - SC131 shell",
    "1 cold",
    "Bank 0 refused",
    "1 cold",
    "Bank 0 refused",
    "Bank 0 refused",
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
if "FAIL" in text:
    fail.append("nu_fail text in the banner")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product shell PASS")
PY
