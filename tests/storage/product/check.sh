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
# A second run mounts the system fixture and asks bank 1 for DIR.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD="$REPO/build/images/product"
PROOF="$REPO/build/proofs/product"
BOOT="$REPO/build/images/boot-rom/bootrom_code_boot.bin"

mkdir -p "$PROOF"
make -C "$REPO/src/kernel" product
make -C "$REPO/src/kernel" plan
python3 "$REPO/tools/stitch_sector0.py" "$BUILD/kern.bin" "$BOOT"

python3 - "$BUILD/kern.bin" "$BUILD/system.map" "$REPO/src/monitor/monitor.asm" \
    "$REPO/build/images/plan/socket.bin" "$REPO/docs/architecture/targets.md" << 'PY'
import pathlib, sys
img = pathlib.Path(sys.argv[1]).read_bytes()
text = pathlib.Path(sys.argv[2]).read_text()
socket = pathlib.Path(sys.argv[4]).read_bytes()
doc = pathlib.Path(sys.argv[5]).read_text().lower()
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

need(img[0x7B:0x85] == bytes.fromhex("afed39f8ed39f9c30000"), "fl_reset moved")
need(img[0x1000] == 0xC3, "entry at 0x1000 is not a jump")
need(len(socket) == 524288, f"plan socket {len(socket)}")
length = socket[0x1007] + socket[0x1008] * 256 + socket[0x1009] * 65536
crc = socket[0x100A] + socket[0x100B] * 256
need(f"{length:#x}" in doc, f"plan length {length:#x} missing from the board file")
need(f"{crc:#06x}" in doc, f"plan crc {crc:#06x} missing from the board file")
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
need(common is not None and common <= 0xFB00, f"common_code_end {common}")
# Product assembly of the shell. IFNDEF PRODUCT is skipped because this
# build defines PRODUCT. A direct out0 (BBR) in a live line is a miss.
src = pathlib.Path(sys.argv[3]).read_text()
stack = [True]
kind = [None]
live = []
for lineno, line in enumerate(src.splitlines(), 1):
    raw = line.split(";", 1)[0].strip()
    if raw.startswith("IFNDEF "):
        parent = stack[-1]
        expr = raw[7:].strip()
        stack.append(False if expr == "PRODUCT" else parent)
        kind.append("n" if expr == "PRODUCT" else "u")
    elif raw.startswith("IF "):
        parent = stack[-1]
        expr = raw[3:].strip()
        if expr == "PRODUCT":
            stack.append(parent)
            kind.append("p")
        elif expr == "!PRODUCT":
            stack.append(False)
            kind.append("n")
        else:
            stack.append(parent)
            kind.append("u")
    elif raw == "ELSE" and len(stack) >= 2:
        parent = stack[-2]
        if kind[-1] == "p":
            stack[-1] = False
            kind[-1] = "n"
        elif kind[-1] == "n":
            stack[-1] = parent
            kind[-1] = "p"
    elif raw == "ENDIF" and len(stack) > 1:
        stack.pop()
        kind.pop()
    elif "out0 (BBR)" in raw and stack[-1]:
        live.append(lineno)
need(not live, f"product shell writes BBR at {live}")
for gone in ("bank_walk", "bank_go", "bd_gate", "mon_break", "bank_key",
             "ccp_patch", "bank_hold", "do_md"):
    need(gone not in syms, f"{gone} still in the product image")
need("copy_to_bank" in syms, "copy_to_bank missing")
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

# DIR uses the letter-directory fixture. The shell smoke above keeps
# the zero-length fat so a missing card still reaches the prompt.
DIRFAT="$PROOF/dir-fat16.bin"
mkdir -p "$PROOF/cpm-src/A" "$PROOF/cpm-src/B"
python3 - "$PROOF/cpm-src" << 'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
(src / "A" / "SRC_A.TXT").write_bytes(bytes([0x41]) * 128)
(src / "B" / "SRC_B.TXT").write_bytes(bytes([0x42]) * 128)
PY
python3 "$REPO/tests/fixtures/mkfat_system.py" "$DIRFAT" --src "$PROOF/cpm-src"

set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm 1|DIR|exit' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/dir-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    z88dk-ticks -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 20000000 "$BUILD/system-raw.bin" >"$PROOF/dir-banner.txt" 2>"$PROOF/dir-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/dir-ticks.err"

python3 - "$PROOF/dir-banner.txt" "$PROOF/dir-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
needles = [
    "Bank 1",
    "A>",
    "SRC_A",
    "Exiting CP/M",
    "\n> ",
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
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product DIR PASS")
PY
