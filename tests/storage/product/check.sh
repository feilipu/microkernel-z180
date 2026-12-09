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
# Build the product image and run the shell under z88dk-ticks.
# The shell is the priority 3 task. It blocks on FN_CONIN.
# help, banks, and cpm 0 do not mount the card.
# ls lists the working directory. The fixture root is empty, so the
# check plants directory entries A and B, and ls must show both.
# cpm . 1 mounts that directory on bank 1 and returns.
# Ctrl-] (0x1D) moves port 0 onto that client. DIR then runs there.
# A byte on port 1 is not echoed.
# kern.bin is the linked image. It is not a burn file.
# 0x1ff7e and 0xc350 in targets.md are the built socket.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD="$REPO/build/images/product"
PROOF="$REPO/build/proofs/product"
TICKS=$(sh "$REPO/tests/host/ticks.sh")

mkdir -p "$PROOF"
make -C "$REPO/src/kernel" product

python3 - "$BUILD/system-raw.bin" "$BUILD/kern.bin" "$BUILD/system.map" \
    "$REPO/src/monitor/monitor.asm" "$REPO/docs/architecture/targets.md" << 'PY'
import pathlib, sys
img = pathlib.Path(sys.argv[1]).read_bytes()
kern = pathlib.Path(sys.argv[2]).read_bytes()
text = pathlib.Path(sys.argv[3]).read_text()
doc = pathlib.Path(sys.argv[5]).read_text().lower()
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

need(kern == img, "kern.bin is not the linked image")
need(img[0x1003:0x1007] != b"SCB1", "linked image carries a plan header")
need("0x1ff7e" in doc, "built length 0x1ff7e missing from targets.md")
need("0xc350" in doc, "built crc 0xc350 missing from targets.md")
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
disk = syms.get("DISK_STACK")
need(tail is not None and disk is not None and tail < disk,
     f"bank tail {tail} disk stack {disk}")
common = syms.get("common_code_end")
need(common is not None and common <= 0xFB00, f"common_code_end {common}")
rst = syms.get("rst_idle")
need(rst is not None and rst >= 0xF000, f"rst_idle {rst}")
need(syms.get("REAP_N") is not None and syms.get("REAP_N") == syms.get("CLIENT_N"),
     f"REAP_N {syms.get('REAP_N')} CLIENT_N {syms.get('CLIENT_N')}")
need("shell_turn" in syms, "shell_turn missing")
# Product assembly of the shell. IFNDEF PRODUCT is skipped because this
# build defines PRODUCT. A direct out0 (BBR) in a live line is a miss.
src = pathlib.Path(sys.argv[4]).read_text()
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
             "ccp_patch", "bank_hold", "do_md", "sys_com", "com_image"):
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
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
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
    "0 shell",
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

# DIR uses the letter-directory fixture. The shell run above keeps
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
python3 - "$DIRFAT" << 'PY'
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
rm -f "$PROOF/dir-tx1.bin"
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='ls|cpm . 1|!1:Q|^1D|DIR|exit' \
MK_TX1_LOG="$PROOF/dir-tx1.bin" \
MK_DRIVES_CONSOLES_PROOF="$PROOF/dir-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 80000000 "$BUILD/system-raw.bin" >"$PROOF/dir-banner.txt" 2>"$PROOF/dir-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/dir-ticks.err"

python3 - "$PROOF/dir-banner.txt" "$PROOF/dir-ticks.err" "$PROOF/dir-tx1.bin" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
side = pathlib.Path(sys.argv[3])
needles = [
    "D---- 0  A",
    "D---- 0  B",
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
if side.exists() and b"Q" in side.read_bytes():
    fail.append("port 1 echoed the unbound probe")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product DIR PASS")
PY

# cpm n on a live client binds this port. It must not print busy.
set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|cpm 1' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/attach-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 80000000 "$BUILD/system-raw.bin" >"$PROOF/attach-banner.txt" 2>"$PROOF/attach-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/attach-ticks.err"

python3 - "$PROOF/attach-banner.txt" "$PROOF/attach-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
first = text.find("Bank 1")
second = text.find("Bank 1", first + 1) if first >= 0 else -1
if first < 0 or second < 0:
    fail.append("two Bank 1 lines missing")
elif "A>" not in text[second:]:
    fail.append("attached client did not print A>")
if "busy" in text:
    fail.append("live cpm 1 printed busy")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product attach PASS")
PY

# Leaving the client must not stop it. Ctrl-] attaches, Ctrl-[ returns
# the port to the shell, and banks names that client warm.
set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|^1D|^1B|banks' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/warm-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 80000000 "$BUILD/system-raw.bin" >"$PROOF/warm-banner.txt" 2>"$PROOF/warm-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/warm-ticks.err"

python3 - "$PROOF/warm-banner.txt" "$PROOF/warm-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
at = text.rfind("\n1 ")
row = text[at:text.find("\n", at + 1)] if at >= 0 else ""
if row != "\n1 warm /":
    fail.append(f"bank 1 row {row!r}")
if "1 stopped" in text:
    fail.append("detached client printed stopped")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product warm PASS")
PY

# A live client keeps its drives. Exit clears the warm lock, so the
# same mount starts the bank again and banks names it warm.
set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|cpm . 1|^1D|exit|cpm . 1|banks' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/restart-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 80000000 "$BUILD/system-raw.bin" >"$PROOF/restart-banner.txt" 2>"$PROOF/restart-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/restart-ticks.err"

python3 - "$PROOF/restart-banner.txt" "$PROOF/restart-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
first = text.find("Bank 1")
warm = text.find("warm bank 1")
exiting = text.find("Exiting CP/M")
second = text.find("Bank 1", first + 1) if first >= 0 else -1
if first < 0 or warm < 0 or exiting < 0 or second < 0:
    fail.append("restart markers missing")
elif not (first < warm < exiting < second):
    fail.append("restart order wrong")
elif text.find("Bank 1", second + 1) >= 0:
    fail.append("third Bank 1")
at = text.rfind("\n1 ")
row = text[at:text.find("\n", at + 1)] if at >= 0 else ""
if row != "\n1 warm /":
    fail.append(f"bank 1 row {row!r}")
if "busy" in text:
    fail.append("restart printed busy")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product restart PASS")
PY

# A file past 64 KB. Each 512-byte chunk programs one byte. The rest
# stays 0xFF, which the streamer leaves erased. Offset 0x10000 is
# outside the running image and outside the shell bank.
FLASHFAT="$PROOF/flash-fat32.bin"
FLASHBIN="$PROOF/flash.bin"
python3 - "$FLASHFAT" "$FLASHBIN" << 'PY'
import pathlib, struct, sys
fat_path, file_path = sys.argv[1:]
size = 66048
data = bytearray([0xFF]) * size
for chunk in range(size // 512):
    data[chunk * 512] = (chunk & 0x7F) | 1
pathlib.Path(file_path).write_bytes(data)

def sector():
    return bytearray(512)

img = []
mbr = sector()
mbr[450] = 0x0C
mbr[454:458] = struct.pack("<I", 1)
mbr[510] = 0x55
mbr[511] = 0xAA
img.append(mbr)

vbr = sector()
vbr[11] = 0x00
vbr[12] = 0x02
vbr[13] = 1
vbr[14] = 1
vbr[16] = 1
struct.pack_into("<I", vbr, 36, 2)
struct.pack_into("<I", vbr, 44, 2)
vbr[82:90] = b"FAT32   "
vbr[510] = 0x55
vbr[511] = 0xAA
img.append(vbr)

clusters = size // 512
first = 3
last = first + clusters - 1
fat = bytearray(1024)
def put_ent(n, value):
    struct.pack_into("<I", fat, n * 4, value & 0x0FFFFFFF)
put_ent(0, 0x0FFFFFF8)
put_ent(1, 0x0FFFFFFF)
put_ent(2, 0x0FFFFFFF)
for n in range(first, last):
    put_ent(n, n + 1)
put_ent(last, 0x0FFFFFFF)
img.append(fat[0:512])
img.append(fat[512:1024])

root = sector()
name = b"FLASH   BIN"
root[0:11] = name
root[11] = 0x20
struct.pack_into("<H", root, 20, 0)
struct.pack_into("<H", root, 26, first)
struct.pack_into("<I", root, 28, size)
img.append(root)

for n in range(clusters):
    img.append(data[n * 512:(n + 1) * 512])
raw = b"".join(img)
pathlib.Path(fat_path).write_bytes(raw)
if len(img) != 5 + clusters:
    raise SystemExit(f"sector count {len(img)}")
PY

eval "$(python3 - "$BUILD/system.map" << 'PY'
import pathlib, sys
syms = {}
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
        syms[parts[0]] = int(parts[2][1:], 16)
base = 0xF0000
print(f"PORT_TASK0_PHYS={base + syms['PORT_TASK0']:X}")
print(f"PORT_TASK1_PHYS={base + syms['PORT_TASK1']:X}")
print(f"TCB_SHELL_VAL={syms['TCB_SHELL']:X}")
PY
)"

flash_run() {
    name=$1
    lines=$2
    end=${3:-proof_done}
    bind=0
    if [ "$name" = port ]; then
        bind=1
    fi
    rm -f "$PROOF/flash-$name-banner.txt" "$PROOF/flash-$name-ticks.err" \
        "$PROOF/flash-$name-tx1.bin"
    set +e
    MK_PRODUCT_SHELL=1 \
    MK_FLASH_PROOF=1 \
    MK_FLASH_BIND="$bind" \
    MK_FLASH_BIND_P0="$PORT_TASK0_PHYS" \
    MK_FLASH_BIND_P1="$PORT_TASK1_PHYS" \
    MK_FLASH_BIND_SHELL="$TCB_SHELL_VAL" \
    MK_TX1_LOG="$PROOF/flash-$name-tx1.bin" \
    MK_PRODUCT_LINES="$lines" \
    MK_FLASH_IMAGE="$FLASHFAT" \
    MK_FLASH_DUMP="$PROOF/flash-$name-dump.bin" \
    MK_DRIVES_CONSOLES_PROOF="$PROOF/flash-$name-host-io.txt" \
    MK_DRIVES_CONSOLES_FAT="$FAT" \
        "$TICKS" -mz180 -x "$BUILD/system.map" -end "$end" \
        -int 128 -lua "$REPO/tests/models/storage-system.lua" \
        -counter 20000000 "$BUILD/system-raw.bin" \
        >"$PROOF/flash-$name-banner.txt" 2>"$PROOF/flash-$name-ticks.err"
    rc=$?
    set -e
    echo "ticks_exit=$rc" >>"$PROOF/flash-$name-ticks.err"
}

# Positive: the bare command asks for the retype, the shell accepts it,
# and only then jumps to ROM 0x0003. The model stops at that jump, so
# the command has to have reached the shell first.
flash_run positive 'flash|yes'
# Negative: a documented standalone form is refused before any prompt
# or ROM entry, then the shell still runs a later command.
flash_run negative 'flash FLASH.BIN 10000'
# Console on ASCI1: the shell refuses the burner, which only talks on
# ASCI0. The model redirects shell_bind's PORT_TASK0 write.
flash_run port '@1flash'

python3 - "$PROOF/flash-positive-banner.txt" "$PROOF/flash-positive-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "rom flash entry" not in err:
    fail.append("flash did not jump to ROM 0x0003")
for need in ("> flash", "Retype yes to program the chip."):
    if need not in text:
        fail.append(f"banner missing {need!r}")
if "takes no argument" in text:
    fail.append("bare command was refused")
if "Programmed " in text or "Programmed " in err:
    fail.append("kernel programmer still ran")
if "program aborted" in text:
    fail.append("retype was not accepted")
if fail:
    print(text[-4000:])
    print(err[-2000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product flash positive PASS")
PY

python3 - "$PROOF/flash-negative-banner.txt" "$PROOF/flash-negative-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "rom flash entry" in err:
    fail.append("argument form still jumped to ROM")
for need in ("> flash FLASH.BIN 10000", "flash takes no argument", "\n> "):
    if need not in text:
        fail.append(f"banner missing {need!r}")
if "Retype yes" in text:
    fail.append("argument form asked for a retype")
if "ticks_exit=0" not in err:
    fail.append("negative run did not finish cleanly:\n" + err)
if fail:
    print(text[-4000:])
    print(err[-2000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product flash negative PASS")
PY

python3 - "$PROOF/flash-port-tx1.bin" "$PROOF/flash-port-banner.txt" "$PROOF/flash-port-ticks.err" << 'PY'
import pathlib, sys
tx1, banner, err = map(pathlib.Path, sys.argv[1:])
side = tx1.read_text(errors="replace") if tx1.exists() else ""
text = banner.read_text(errors="replace")
errtext = err.read_text(errors="replace")
fail = []
if "flash needs ASCI0; Ctrl-[ to return the shell" not in side:
    fail.append("port refusal missing from ASCI1")
if "\n> " not in side:
    fail.append("port run did not return to the prompt")
if "rom flash entry" in errtext:
    fail.append("port form still jumped to ROM")
if "flash needs ASCI0" in text:
    fail.append("refusal printed on ASCI0")
if "ticks_exit=0" not in errtext:
    fail.append("port run did not finish cleanly:\n" + errtext)
if fail:
    print(side[-4000:])
    print(text[-4000:])
    print(errtext[-2000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product flash port PASS")
PY
