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
# Product shell slot lifecycle. cpm 1 starts the print client. The client
# kills itself, banks reports cold, and a later cpm 1 starts it again.
# rmb 1 clears the slot and another cpm 1 starts it. A second create while
# the slot is held prints busy and this script rejects that text.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD="$REPO/build/images/product"
PROOF="$REPO/build/proofs/lifecycle"

mkdir -p "$PROOF"
make -C "$REPO/src/kernel" product

FAT="$PROOF/fat16.bin"
if [ ! -f "$FAT" ]; then
    dd if=/dev/zero of="$FAT" bs=512 count=2 status=none
fi

set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm 1|banks|cpm 1|rmb 1|cpm 1|banks' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$FAT" \
    z88dk-ticks -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 60000000 "$BUILD/system-raw.bin" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$PROOF/banner.txt" "$PROOF/ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
needles = [
    "Bank 1",
    "client 0",
    "1 cold",
    "Bank 1",
    "client 0",
    "Deleted Bank: 1",
    "Bank 1",
    "client 0",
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
