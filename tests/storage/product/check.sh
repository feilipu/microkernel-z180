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
# 0x1ff7e and 0xf719 in targets.md are the built socket.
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
need("0xf719" in doc, "built crc 0xf719 missing from targets.md")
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
need(syms.get("REAP_N") is not None
     and syms.get("REAP_N") == (syms.get("CLIENT_N") or 0) + 1,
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

# ------------------------------------------------------------------
# Kernel fault containment and fail-closed coverage.
#
# These scenarios run on the shipped product image and its armed task
# canaries. Symbols come from the linked map so a code change cannot
# leave a stale probe address behind.
# ------------------------------------------------------------------
eval "$(python3 - "$BUILD/system.map" << 'PY'
import pathlib, sys
syms = {}
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
        syms[parts[0]] = int(parts[2][1:], 16)
def phys_common(name):
    return 0xFF000 + (syms[name] & 0xFFF)
for name, var in (
    ("syscall", "K_SYSCALL"),
    ("ccp", "K_CCP"),
    ("TCB_DISK", "K_TCB_DISK"),
    ("TCB_A", "K_TCB_A"),
    ("TCB_B", "K_TCB_B"),
    ("TCB_C", "K_TCB_C"),
    ("TCB_D", "K_TCB_D"),
    ("TCB_E", "K_TCB_E"),
    ("TCB_F", "K_TCB_F"),
    ("TCB_G", "K_TCB_G"),
    ("TCB_SHELL", "K_TCB_SHELL"),
    ("TCB_IDLE", "K_TCB_IDLE"),
):
    print(f"{var}={syms[name]:X}")
for name, var in (("cq0_head", "K_CQ0"),):
    print(f"{var}={0xF0000 + syms[name]:X}")
print(f"K_READY1_INDEX={0xF0000 + syms['READY1'] + 2:X}")
print(f"K_ITEM_A={syms['TCB_A'] + 8:X}")
print(f"K_ITEM_B={syms['TCB_B'] + 8:X}")
for name, var in (("svc_slot", "K_SLOT"), ("pxCurrentTCB", "K_PX"),
                 ("in_kernel", "K_KERN")):
    print(f"{var}={phys_common(name):X}")
PY
)"

# FRGN.COM calls every privileged or unknown syscall from a client bank
# and checks that each one resumes the caller with A = 0xFF. A halt
# anywhere in the list stops the run.
python3 - "$PROOF" "$K_SYSCALL" "$K_CCP" << 'PY'
import pathlib, sys
proof, syscall, ccp = sys.argv[1], sys.argv[2], sys.argv[3]
pathlib.Path(proof, "frgn.asm").write_text(f"""        org 0x100
SYSCALL equ 0x{syscall}
start:
        ld hl, table
next:
        ld a, (hl)
        or a
        jr z, ok
        ld c, a
        inc hl
        ld e, (hl)
        inc hl
        push hl
        ld d, 0
        ld b, 0
        call SYSCALL
        pop hl
        cp 0xFF
        jr nz, bad
        jr next
ok:
        ld c, 9
        ld de, okmsg
        call 5
        ret
bad:
        ld c, 9
        ld de, badmsg
        call 5
        ret
table:
        defb 15, 0
        defb 16, 0
        defb 17, 0xFF
        defb 18, 0
        defb 19, 0
        defb 14, 0
        defb 13, 0
        defb 1, 0
        defb 3, 0
        defb 9, 0
        defb 11, 0
        defb 0x2F, 0
        defb 0, 0
okmsg:  defb "FRGN OK",13,10,'$'
badmsg: defb "FRGN BAD",13,10,'$'
""")
pathlib.Path(proof, "deep.asm").write_text("""        org 0x100
start:
        ld hl, (6)
        ld l, 0
        ld sp, hl
        ld hl, 0
        ld b, 80
burn:
        push hl
        djnz burn
        ld c, 9
        ld de, msg
        call 5
        jp 0
msg:    defb "DEEP OK",13,10,'$'
""")
for name, fn in (("spin1", 5), ("spin2", 8)):
    pathlib.Path(proof, name + ".asm").write_text(f"""        org 0x100
SYSCALL equ 0x{syscall}
start:
        ld bc, 0x8000
burst:
        dec bc
        ld a, b
        or c
        jr nz, burst
        ld c, {fn}
        ld e, 0
        ld d, 0
        ld b, 0
        call SYSCALL
        jr start
""")
PY
( cd "$PROOF" && z88dk-z80asm -b frgn.asm && z88dk-z80asm -b deep.asm && \
  z88dk-z80asm -b spin1.asm && z88dk-z80asm -b spin2.asm )

FAULTFAT="$PROOF/fault-fat16.bin"
rm -rf "$PROOF/fault-src"
mkdir -p "$PROOF/fault-src/A" "$PROOF/fault-src/B"
cp "$PROOF/frgn.bin" "$PROOF/fault-src/A/FRGN.COM"
cp "$PROOF/deep.bin" "$PROOF/fault-src/A/DEEP.COM"
cp "$PROOF/spin1.bin" "$PROOF/fault-src/A/SPIN1.COM"
cp "$PROOF/spin2.bin" "$PROOF/fault-src/A/SPIN2.COM"
python3 - "$PROOF/fault-src" << 'PY'
import pathlib, sys
src = pathlib.Path(sys.argv[1])
(src / "A" / "SRC_A.TXT").write_bytes(bytes([0x41]) * 128)
(src / "B" / "SRC_B.TXT").write_bytes(bytes([0x42]) * 128)
PY
python3 "$REPO/tests/fixtures/mkfat_system.py" "$FAULTFAT" --src "$PROOF/fault-src"
python3 - "$FAULTFAT" << 'PY'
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

fault_run() {
    name=$1
    lines=$2
    shift 2
    rm -f "$PROOF/$name-banner.txt" "$PROOF/$name-ticks.err"
    set +e
    env MK_PRODUCT_SHELL=1 \
        MK_PRODUCT_LINES="$lines" \
        MK_DRIVES_CONSOLES_PROOF="$PROOF/$name-host-io.txt" \
        MK_DRIVES_CONSOLES_FAT="$FAULTFAT" \
        "$@" \
        "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
        -int 128 -lua "$REPO/tests/models/storage-system.lua" \
        -counter 90000000 "$BUILD/system-raw.bin" \
        >"$PROOF/$name-banner.txt" 2>"$PROOF/$name-ticks.err"
    rc=$?
    set -e
    echo "ticks_exit=$rc" >>"$PROOF/$name-ticks.err"
}

# F4. A client calls FN_LOOK, FN_CLEAR, FN_BIND, the removed hold calls,
# FN_CLIENT, FN_RELEASE, FN_ACCEPT, FN_DONE, FN_PAUSE, FN_COM, and an
# unknown number. Every call must return 0xFF and the machine must live.
fault_run foreign 'cpm . 1|^1D|A:FRGN|exit'
python3 - "$PROOF/foreign-banner.txt" "$PROOF/foreign-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "FRGN OK" not in text:
    fail.append("foreign caller did not get 0xFF from every call")
if "FRGN BAD" in text:
    fail.append("a foreign call was accepted")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if "Exiting CP/M" not in text or "\n> " not in text:
    fail.append("client or shell did not survive the foreign calls")
if "ticks_exit=0" not in err:
    fail.append("run did not finish cleanly:\n" + err[-1200:])
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product foreign PASS")
PY

# F5. A client sets SP at the BDOS page and pushes 160 bytes, through
# the old canary address. TE does this. The client must print, warm-boot,
# and stay warm. The shell still runs.
fault_run deep 'cpm . 1|^1D|A:DEEP|^1B|banks|halt'
python3 - "$PROOF/deep-banner.txt" "$PROOF/deep-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "DEEP OK" not in text:
    fail.append("deep stack program did not print")
at = text.find("DEEP OK")
after = text[at:] if at >= 0 else ""
if "\n1 cold" in after:
    fail.append("client was killed for a TPA stack store")
if "\n1 warm" not in after or "0 shell" not in after:
    fail.append("shell did not see the client still warm")
if "FAIL" in text or "FAIL" in err:
    fail.append("task fault stopped the board")
if "HALT" not in after:
    fail.append("shell did not reach halt")
if fail:
    print(after[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product deep PASS")
PY

# F15. A READY non-owner node sits at the head of the console chain.
# wake_port must unlink it and reach the blocked shell behind it instead
# of spinning on the same node.
fault_run chain-ready 'banks|halt' \
    MK_CHAIN_MODE=ready MK_CHAIN_AT=1 \
    MK_CHAIN_CQ0="$K_CQ0" MK_CHAIN_HEAD="$K_TCB_G" \
    MK_CHAIN_TAIL="$K_TCB_SHELL" MK_CHAIN_LINK=0xA \
    MK_CHAIN_PX="$K_PX" MK_CHAIN_KERN="$K_KERN"
python3 - "$PROOF/chain-ready-banner.txt" "$PROOF/chain-ready-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "\n0 shell\n" not in text:
    fail.append("shell did not run banks behind the READY chain node")
if "FAIL" in text or "FAIL" in err:
    fail.append("wake_port stopped the board")
if "HALT" not in text:
    fail.append("run did not reach halt")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product chain ready PASS")
PY

# F9. An absent kill search over a cyclic chain. The six cold client
# TCBs have never been on a ready list. The disk TCB is not in the
# chain: it may still be ready while rmb runs, and the chain link is
# the ready-list link. The bounded search must return absent.
fault_run chain-kill 'cpm . 7|rmb 7|banks|halt' \
    MK_CHAIN_MODE=kill MK_CHAIN_CQ0="$K_CQ0" \
    MK_CHAIN_HEAD="$K_TCB_A" \
    MK_CHAIN_LIST="$K_TCB_B,$K_TCB_C,$K_TCB_D,$K_TCB_E,$K_TCB_F,$K_TCB_A" \
    MK_CHAIN_LINK=0xA MK_CHAIN_SLOT="$K_SLOT"
python3 - "$PROOF/chain-kill-banner.txt" "$PROOF/chain-kill-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "Deleted Bank: 7" not in text:
    fail.append("kill did not complete")
if "\n0 shell\n" not in text:
    fail.append("shell did not survive the full-chain kill search")
if "FAIL" in text or "FAIL" in err:
    fail.append("absent chain search stopped the board")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product chain kill PASS")
PY

# F8. Fill the reap table with all seven client banks, kill them, then
# run a disk request. The eight-slot table must take every bank and the
# disk thread must release them without losing the shell.
fault_run reap 'cpm . 1|cpm . 2|cpm . 3|cpm . 4|cpm . 5|cpm . 6|cpm . 7|rmb 1|rmb 2|rmb 3|rmb 4|rmb 5|rmb 6|rmb 7|banks|ls|halt'
python3 - "$PROOF/reap-banner.txt" "$PROOF/reap-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if text.count("Deleted Bank:") != 7:
    fail.append("not every client bank was recorded and cleared")
if "\n0 shell\n" not in text:
    fail.append("shell did not survive the reap run")
if "D---- 0  A" not in text:
    fail.append("disk thread did not answer after the reaps")
if "FAIL" in text or "FAIL" in err:
    fail.append("reap table stopped the board")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product reap PASS")
PY

# F10. Sustained compute-bound fairness on the shipped kernel. Two
# clients run a long compute burst between syscalls: client 1 calls
# FN_CONIN (port-less after the handoff, so it returns at once and the
# task stays ready) and client 2 calls FN_YIELD. The model counts every
# write to the READY1 round-robin index, which is one count per
# select_next selection. This is the index-write measure from the
# review, not the aliasing per-tick pxCurrentTCB sample.
#
# `^413A5350494E310D1D` is "A:SPIN1" + CR + Ctrl-]. The Ctrl-] is read
# by SPIN1's first FN_CONIN and moves port 0 to client 2, which then
# runs A:SPIN2. The shell keeps no port and stays parked.
rm -f "$PROOF/fair.txt"
fault_run fair 'cpm . 1|cpm . 2|^1D|^413A5350494E310D1D|A:SPIN2' \
    MK_FAIR_LOG="$PROOF/fair.txt" MK_FAIR_INDEX="$K_READY1_INDEX" \
    MK_FAIR_ITEMS="$K_ITEM_A,$K_ITEM_B" MK_FAIR_ARM=5
python3 - "$PROOF/fair.txt" "$PROOF/fair-banner.txt" << 'PY'
import pathlib, sys
log = pathlib.Path(sys.argv[1])
text = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
counts = {}
if log.is_file():
    for line in log.read_text().splitlines():
        if "=" in line:
            key, val = line.split("=", 1)
            counts[key] = int(val)
a = counts.get("0242")
b = counts.get("0254")
if a is None or b is None:
    fail.append("READY1 selection counts missing")
    a = b = 0
total = a + b
if total < 1000:
    fail.append(f"fairness run too short: {a}+{b}")
elif abs(a - b) > max(2, total // 50):
    fail.append(f"round robin unequal: {a} vs {b}")
if "A:SPIN1" not in text or "A:SPIN2" not in text:
    fail.append("compute-bound clients did not both start")
if "FAIL" in text:
    fail.append("fail text")
if fail:
    print(log.read_text() if log.is_file() else "missing fair log")
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print(f"product fair PASS client1={a} client2={b} total={total}")
PY

# F11. Stack high-water on the armed product kernel. The model records
# the lowest byte each task writes in its own stack window while that
# task is current. mkcpm, ls, and format are the deepest monitor and
# disk paths the shipped image reaches without a card image.
rm -f "$PROOF/stack.txt"
fault_run stack 'ls|mkcpm M|ls|format yes|halt' \
    MK_STACK_LOG="$PROOF/stack.txt" MK_STACK_PX="$K_PX" \
    MK_STACK_CFG="shell:$K_TCB_SHELL:E900;disk:$K_TCB_DISK:E100;idle:$K_TCB_IDLE:E500"
python3 - "$PROOF/stack.txt" "$PROOF/stack-banner.txt" << 'PY'
import pathlib, sys
log = pathlib.Path(sys.argv[1])
text = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
used = {}
if log.is_file():
    for line in log.read_text().splitlines():
        part = line.split()
        if part and "=" in part[0]:
            used[part[0].split("=", 1)[0]] = int(part[0].split("=", 1)[1])
for name in ("shell", "disk", "idle"):
    if name not in used:
        fail.append(f"{name} stack was not measured")
    elif not 22 < used[name] < 128:
        fail.append(f"{name} stack high-water {used[name]} outside the budget")
if "FAIL" in text:
    fail.append("fail text")
if fail:
    print(log.read_text() if log.is_file() else "missing stack log")
    print("\n".join(fail))
    raise SystemExit(1)
print("product stack PASS shell={shell} disk={disk} idle={idle}".format(**used))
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
