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
# The shell's Ctrl-] (0x1D) moves port 0 onto that client. DIR then runs
# there. A client steps the port with Ctrl-\ then Ctrl-[ or Ctrl-].
# A byte on port 1 is not echoed.
# kern.bin is the linked image. It is not a burn file.
# 0x1ff7e and 0xe367 in targets.md are the built socket.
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
need("0xe367" in doc, "built crc 0xe367 missing from targets.md")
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
need(common is not None and common <= 0xFB80, f"common_code_end {common}")
rst = syms.get("rst_idle")
need(rst is not None and rst >= 0xF000, f"rst_idle {rst}")
need(syms.get("REAP_N") is not None
     and syms.get("REAP_N") == (syms.get("CLIENT_N") or 0) + 1,
     f"REAP_N {syms.get('REAP_N')} CLIENT_N {syms.get('CLIENT_N')}")
need("shell_turn" in syms, "shell_turn missing")
# Detached output is one shared 256-byte pool: eight count bytes, eight
# read indices, eight segment bytes, one allocation byte, then the pool.
for name in ("cout_n", "cout_at", "cout_seg", "cout_alloc", "cout_buf"):
    need(name in syms, f"{name} missing")
if all(name in syms for name in ("cout_n", "cout_buf")):
    need(syms["cout_buf"] - syms["cout_n"] == 25,
         f"output pool header {syms['cout_buf'] - syms['cout_n']} bytes")
need(syms.get("hist_buf") is not None, "hist_buf missing")
need(syms.get("cold_reset") is not None, "cold_reset missing")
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

# F5. The 24-byte initial frame is pushed inside the CCP's own 32-byte
# stack reserve. Pin the symbols so a CCP rebuild fails here first.
ccp_org = syms.get("CCP_ORG")
ccp_stack = syms.get("CCPSTACK")
ccp_tail = syms.get("_cpm_ccp_data_tail")
need(ccp_org is not None and ccp_stack == ccp_org,
     f"CCPSTACK {ccp_stack} CCP_ORG {ccp_org}")
need(ccp_tail == ccp_stack, f"CCP data tail {ccp_tail} stack {ccp_stack}")
need(ccp_org is not None and ccp_org - 24 >= ccp_stack - 32,
     f"initial frame below CCPSTACK-32: {ccp_org - 24} < {ccp_stack - 32}")

# B/D budget and ring heads. The reloader and record helper live below
# the shrunk ASCI0 receive ring.
reload_end = syms.get("ccp_reload_end")
need(reload_end is not None and reload_end <= 0xFB80,
     f"ccp_reload_end {reload_end}")
need(syms.get("dma_rec") is not None, "dma_rec missing")
need(syms.get("dma_span_burst") is not None, "dma_span_burst missing")
for name, addr in (("__data_asci0_rx_head", 0xFB80),
                   ("__data_asci0_tx_head", 0xFC00),
                   ("__data_asci1_rx_head", 0xFD00),
                   ("__data_asci1_tx_head", 0xFE00)):
    need(syms.get(name) == addr, f"{name} {syms.get(name)}")

# E4. Closed allowlist for product-runtime DMA0 bank-byte writers, plus
# the burst order rule. Product-live lines only; boot and the standalone
# monitor build are outside this gate. dma_span and dma_run are the
# cycle-steal helpers; dma_run is linked but its only caller is in the
# proof-only bd_gate region. ldir_window writes no bank bytes.
import re
repo = pathlib.Path(sys.argv[4]).resolve().parents[2]
RUNTIME = [repo / "src/kernel/system.asm",
           repo / "src/disk/disk.asm",
           repo / "src/monitor/monitor.asm",
           repo / "src/monitor/dma.asm"]
BURST = {"ccp_reload": "ccp_reload_end",
         "dma_rec": "dma_rec_end",
         "dma_span_burst": "dma_span_burst_end"}
HELPER = {"dma_span": "dma_span_end", "dma_run": "dma_run_end"}
SPANS = dict(BURST)
SPANS.update(HELPER)

def live_lines(path):
    out = []
    cond = [True]
    kind = []
    for n, line in enumerate(path.read_text().splitlines(), 1):
        raw = line.split(";", 1)[0].strip()
        up = raw.upper()
        if up.startswith("IFNDEF "):
            expr = raw[7:].strip()
            parent = cond[-1]
            cond.append(False if expr == "PRODUCT" else parent)
            kind.append("n" if expr == "PRODUCT" else "u")
        elif up.startswith("IFDEF "):
            expr = raw[6:].strip()
            parent = cond[-1]
            cond.append(False if expr == "PRODUCT" else parent)
            kind.append("u")
        elif up.startswith("IF "):
            expr = raw[3:].strip()
            parent = cond[-1]
            if expr == "PRODUCT":
                cond.append(parent)
                kind.append("p")
            elif expr == "!PRODUCT":
                cond.append(False)
                kind.append("n")
            else:
                cond.append(parent)
                kind.append("u")
        elif up == "ELSE" and len(cond) >= 2:
            parent = cond[-2]
            if kind[-1] == "p":
                cond[-1] = False
                kind[-1] = "n"
            elif kind[-1] == "n":
                cond[-1] = parent
                kind[-1] = "p"
        elif up.startswith("ENDIF") and len(cond) > 1:
            cond.pop()
            kind.pop()
        else:
            out.append((n, line, cond[-1]))
    return out

labels = {}
live = {}
for path in RUNTIME:
    live[path] = live_lines(path)
    for n, line, on in live[path]:
        if not on:
            continue
        code = line.split(";", 1)[0].strip()
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*):", code)
        if m:
            labels[(path, m.group(1))] = n
span_at = {}
for name, end in SPANS.items():
    for path in RUNTIME:
        start = labels.get((path, name))
        stop = labels.get((path, end))
        if start is not None and stop is not None:
            span_at[(path, start, stop)] = name
for path in RUNTIME:
    for n, line, on in live[path]:
        if on and ("out0 (SAR0B)" in line or "out0 (DAR0B)" in line):
            hit = [name for (p, s, e), name in span_at.items()
                   if p == path and s <= n <= e]
            need(len(hit) == 1,
                 f"unlisted DMA bank-byte writer {path.name}:{n}")

for name in BURST:
    path = repo / "src/kernel/system.asm"
    start = labels.get((path, name))
    stop = labels.get((path, SPANS[name]))
    need(start is not None and stop is not None, f"{name} span missing")
    if start is None or stop is None:
        continue
    body = [(n, line.split(";", 1)[0].strip())
            for n, line, on in live[path] if on and start <= n <= stop]
    def first(pred):
        for n, code in body:
            if pred(code):
                return n
        return None
    di = first(lambda c: c == "di")
    bank = first(lambda c: "out0 (SAR0B)" in c or "out0 (DAR0B)" in c)
    dmod = first(lambda c: "DMODE_MMOD" in c)
    dstat = first(lambda c: "out0 (DSTAT)" in c)
    need(di is not None and bank is not None and di < bank,
         f"{name}: bank bytes before di")
    need(dmod is not None and dstat is not None and dmod < dstat,
         f"{name}: DSTAT before burst")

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
(src / "A" / "MATH.H").write_bytes(
    (b"#ifndef _HTC_MATH_H\n#define _HTC_MATH_H\n"
     + b"/* math.h type proof */\n" * 20 + b"#endif\n"))
(src / "A" / "LIMITS.H").write_bytes(
    (b"#ifndef _HTC_LIMITS_H\n#define _HTC_LIMITS_H\n"
     + b"/* limits.h type proof */\n" * 20 + b"#endif\n"))
(src / "A" / "SYS.H").write_bytes(
    (b"#ifndef _HTC_SYS_H\n#define _HTC_SYS_H\n"
     + b"/* sys.h type proof */\n" * 20 + b"#endif\n"))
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
MK_PRODUCT_LINES='ls|cpm . 1|!1:Q|DIR|exit' \
MK_TX1_LOG="$PROOF/dir-tx1.bin" \
MK_DRIVES_CONSOLES_PROOF="$PROOF/dir-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 80000000 "$BUILD/system-raw.bin" >"$PROOF/dir-banner.txt" 2>"$PROOF/dir-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/dir-ticks.err"

python3 - "$PROOF/dir-banner.txt" "$PROOF/dir-ticks.err" "$PROOF/dir-tx1.bin" \
    "$PROOF/progress.txt" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
side = pathlib.Path(sys.argv[3])
prog = pathlib.Path(sys.argv[4]).read_text(errors="replace")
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
counts = {}
for tok in prog.split():
    if "=" in tok:
        key, val = tok.split("=", 1)
        counts[key] = val
if int(counts.get("burst", "0")) <= 0:
    fail.append("no DMA0 burst transfer")
if int(counts.get("dbad", "1")) != 0:
    fail.append("a DMA0 transfer used a non-burst mode")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text)
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product DIR PASS")
PY

# cpm n on a live client binds this port, and a mount enters the new
# client when the shell holds the port. It must not print busy.
set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|^1C1B|cpm . 1|cpm 1' \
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
first_a = text.find("A>", first + 1) if first >= 0 else -1
warm = text.find("warm bank 1")
second = text.find("Bank 1", first + 1) if first >= 0 else -1
if first < 0 or first_a < 0:
    fail.append("auto-entered client did not print A>")
if warm < 0:
    fail.append("live mount did not print warm bank 1")
if second < 0:
    fail.append("live cpm 1 did not report Bank 1")
if first >= 0 and warm >= 0 and not (first < first_a < warm < second):
    fail.append("attach order wrong")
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

# Leaving the client must not stop it. The shell's Ctrl-] attaches;
# Ctrl-\ Ctrl-[ from the client returns the port; banks names it warm.
set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|^1C1B|banks' \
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
MK_PRODUCT_LINES='cpm . 1|exit|cpm . 1|^1C1B|banks' \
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
first_a = text.find("A>", first + 1) if first >= 0 else -1
exiting = text.find("Exiting CP/M")
second = text.find("Bank 1", first + 1) if first >= 0 else -1
second_a = text.find("A>", second + 1) if second >= 0 else -1
if first < 0 or first_a < 0 or exiting < 0 or second < 0 or second_a < 0:
    fail.append("restart markers missing")
elif not (first < first_a < exiting < second < second_a):
    fail.append("restart order wrong")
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

# Auto-enter a mounted client and TYPE a text file with CR LF console
# input. The LF that follows CR must not abort the CCP TYPE loop, and a
# short tail must stop at the CP/M EOF mark. Run the pair twice to catch
# a lifetime bug in the mount, the port, or the open cache.
set +e
MK_PRODUCT_SHELL=1 \
MK_PRODUCT_LINES='cpm . 1|^4449520d0a|^54595045204d4154482e480d0a|^455849540d0a|cpm . 1|^4449520d0a|^54595045204d4154482e480d0a|^455849540d0a' \
MK_DRIVES_CONSOLES_PROOF="$PROOF/type-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$DIRFAT" \
    "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 120000000 "$BUILD/system-raw.bin" >"$PROOF/type-banner.txt" 2>"$PROOF/type-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/type-ticks.err"

python3 - "$PROOF/type-banner.txt" "$PROOF/type-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if text.count("Bank 1") != 2:
    fail.append(f"Bank 1 count {text.count('Bank 1')}")
if text.count("Exiting CP/M") != 2:
    fail.append(f"exit count {text.count('Exiting CP/M')}")
if text.count("MATH     H") < 2:
    fail.append("DIR did not list MATH.H twice")
if text.count("#ifndef _HTC_MATH_H") < 2:
    fail.append("TYPE did not print MATH.H twice")
if "#endif" not in text:
    fail.append("TYPE did not reach the file end")
for at in [i for i in range(len(text)) if text.startswith("TYPE MATH.H", i)]:
    end = text.find("A>", at)
    if end < 0:
        fail.append("TYPE prompt missing")
        continue
    body = text[at:end]
    if "\x00" in body:
        fail.append("TYPE printed a NUL tail")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-4000:])
    print(err)
    print("\n".join(fail))
    raise SystemExit(1)
print("product TYPE PASS")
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
    ("bdos_rec", "K_BDOS_REC"),
    ("bdos_dpb", "K_BDOS_DPB"),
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
python3 - "$PROOF" "$K_SYSCALL" "$K_CCP" "$K_BDOS_REC" "$K_BDOS_DPB" << 'PY'
import pathlib, sys
proof, syscall, ccp, bdos_rec, bdos_dpb = (
    sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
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
pathlib.Path(proof, "canary.asm").write_text("""        org 0x100
        ld a, (0xE87F)
        cp 0xA5
        jr z, a5
        ld c, 9
        ld de, ok
        call 5
        ret
a5:     ld c, 9
        ld de, bad
        call 5
        ret
ok:     defb "CANARY=NO",13,10,'$'
bad:    defb "CANARY=A5",13,10,'$'
""")
pathlib.Path(proof, "spfail.asm").write_text(f"""        org 0x100
SYSCALL equ 0x{syscall}
        ld sp, 0xF100
        ld c, 5
        ld e, 0
        ld d, 0
        ld b, 0
        jp SYSCALL
""")
pathlib.Path(proof, "alv.asm").write_text(f"""        org 0x100
BDOS_REC equ 0x{bdos_rec}
BDOS_DPB equ 0x{bdos_dpb}
        ; A TPA sentinel that function 27 must not touch. 0xE6FE is the
        ; CCP stack top and stays out of the probe.
        ld hl, 0x8000
        ld de, 0x8001
        ld bc, 0x00FF
        ld (hl), 0xAA
        ldir
        xor a
        call test_drive
        ld a, 1
        call test_drive
        ld a, 3
        call test_empty
        ; A holds the fixture's files, so its vector must mark more used
        ; 8 KB blocks than B. An empty D marks none.
        ld hl, (used_a)
        ld de, (used_b)
        or a
        sbc hl, de
        jp z, bad
        jp c, bad
        ld a, (used_b)
        or a
        jp z, bad
        xor a
        call select_drive
        ld hl, 0x8000
        ld bc, 0x0100
sent:   ld a, (hl)
        cp 0xAA
        jr nz, clob
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, sent
        ld a, (failed)
        or a
        jr nz, alv_end
        ld c, 9
        ld de, ok
        call 5
alv_end:
        ret
clob:   ld a, 1
        ld (failed), a
        ld c, 9
        ld de, cl
        call 5
        ret
badh:   ld a, 1
        ld (failed), a
        ld c, 9
        ld de, badhmsg
        call 5
        ret
bad:    ld a, 1
        ld (failed), a
        ld c, 9
        ld de, badmsg
        call 5
        ret
; A = drive. Select it, call 31 and 27, check the fixed 8 MB DPB, count
; the used bits in the 128-byte vector, and print both.
test_drive:
        ld (curdrv), a
        call select_drive
        ld a, (curdrv)
        add a, 'A'
        call putc
        ld a, ':'
        call putc
        ld c, 31
        ld de, 0
        call 5
        ld de, BDOS_DPB
        or a
        sbc hl, de
        jp nz, badh
        ld hl, (BDOS_DPB+5)
        ld de, 0x03FF
        or a
        sbc hl, de
        jp nz, bad
        ld a, (BDOS_DPB+2)
        cp 6
        jp nz, bad
        ld a, (BDOS_DPB+3)
        cp 63
        jp nz, bad
        ld a, (BDOS_DPB+4)
        or a
        jp nz, bad
        ld hl, (BDOS_DPB+7)
        ld de, 0x01FF
        or a
        sbc hl, de
        jp nz, bad
        ld c, 27
        ld de, 0
        call 5
        ld de, BDOS_REC
        or a
        sbc hl, de
        jp nz, badh
        ld hl, BDOS_REC
        ld de, 0
        ld b, 128
vbyte:  ld a, (hl)
        ld c, 8
vbit:   rla
        jr nc, vnext
        inc de
vnext:  dec c
        jr nz, vbit
        inc hl
        djnz vbyte
        ld a, (curdrv)
        or a
        jr nz, store_b
        ld (used_a), de
        jr show
store_b:
        ld (used_b), de
show:   push de
        ld hl, fld_dsm
        call puts
        ld hl, (BDOS_DPB+5)
        call hex16
        ld hl, fld_bsh
        call puts
        ld a, (BDOS_DPB+2)
        call hex8
        ld hl, fld_blm
        call puts
        ld a, (BDOS_DPB+3)
        call hex8
        ld hl, fld_len
        call puts
        ld a, 128
        call hex8
        ld hl, fld_used
        call puts
        pop hl
        call hex16
        ld hl, crlf
        call puts
        ret
; Drive D is empty. It gets the same fixed DPB and a vector with every
; one of the 1024 bits free.
test_empty:
        ld a, 3
        call select_drive
        ld c, 31
        ld de, 0
        call 5
        ld de, BDOS_DPB
        or a
        sbc hl, de
        jp nz, badh
        ld hl, (BDOS_DPB+5)
        ld de, 0x03FF
        or a
        sbc hl, de
        jp nz, bad
        ld a, (BDOS_DPB+2)
        cp 6
        jp nz, bad
        ld a, (BDOS_DPB+3)
        cp 63
        jp nz, bad
        ld c, 27
        ld de, 0
        call 5
        ld de, BDOS_REC
        or a
        sbc hl, de
        jp nz, badh
        ld hl, BDOS_REC
        ld b, 128
eloop:  ld a, (hl)
        or a
        jp nz, bad
        inc hl
        djnz eloop
        ld c, 9
        ld de, empty_ok
        call 5
        ret

select_drive:
        ld e, a
        ld c, 14
        call 5
        ret
putc:   push af
        ld c, 2
        ld e, a
        call 5
        pop af
        ret
puts:   ld a, (hl)
        or a
        ret z
        push hl
        call putc
        pop hl
        inc hl
        jr puts
hex16:  push hl
        ld a, h
        call hex8
        pop hl
        ld a, l
        call hex8
        ret
hex8:   push af
        rrca
        rrca
        rrca
        rrca
        call hex1
        pop af
hex1:   and 0x0F
        add a, 0x90
        daa
        adc a, 0x40
        daa
        jp putc
curdrv: defb 0
failed: defb 0
used_a: defw 0
used_b: defw 0
fld_dsm: defb " DSM=",0
fld_bsh: defb " BSH=",0
fld_blm: defb " BLM=",0
fld_len: defb " LEN=",0
fld_used: defb " USED=",0
crlf:   defb 13,10,0
ok:     defb "ALV=OK",13,10,'$'
empty_ok: defb "EMPTY=OK",13,10,'$'
badmsg: defb "ALV=BAD",13,10,'$'
badhmsg: defb "ALV=BADHL",13,10,'$'
cl:     defb "ALV=CLOBBERED",13,10,'$'
""")
for pat, name in ((0, "rawread"), (1, "rawrd2")):
    pathlib.Path(proof, name + ".asm").write_text(f"""        org 0x100
BUF equ 0x2000
defc PAT = {pat}
        ld c, 9
        ld de, prompt
        call 5
        ld hl, BUF
        ld (wptr), hl
        ld b, 128
        call read_bios
        ld b, 128
        call read_bdos
        ld hl, BUF
        ld (ptr), hl
        ld hl, 0
        ld (idx), hl
        ld hl, 256
        ld (cnt), hl
        xor a
        ld (c1c), a
chk:    ld hl, (ptr)
        ld c, (hl)
        inc hl
        ld (ptr), hl
        ld a, c
        cp 0x1C
        jr nz, no1c
        ld hl, c1c
        inc (hl)
no1c:   ld hl, (idx)
        ld a, l
        IF PAT = 0
        cp c
        jr nz, bad
        ELSE
        and 7
        ld hl, pattab
        ld e, a
        ld d, 0
        add hl, de
        ld a, (hl)
        cp c
        jr nz, bad
        ENDIF
        ld hl, (idx)
        inc hl
        ld (idx), hl
        ld hl, (cnt)
        dec hl
        ld (cnt), hl
        ld a, h
        or l
        jr nz, chk
        ld c, 9
        ld de, cmsg
        call 5
        ld a, (c1c)
        call hex8
        ld c, 9
        ld de, crlf
        call 5
        ld c, 9
        ld de, ok
        call 5
        ret
bad:    ld c, 9
        ld de, bmsg
        call 5
        ret
read_bios:
        push bc
        call bios_reader
        ld hl, (wptr)
        ld (hl), a
        inc hl
        ld (wptr), hl
        pop bc
        djnz read_bios
        ret
read_bdos:
        push bc
        ld c, 3
        call 5
        ld hl, (wptr)
        ld (hl), a
        inc hl
        ld (wptr), hl
        pop bc
        djnz read_bdos
        ret
bios_reader:
        ld a, 0x15
        jp callbios
callbios:
        ld hl, (0x0001)
        ld l, a
        jp (hl)
putc:   push af
        ld c, 2
        ld e, a
        call 5
        pop af
        ret
hex8:   push af
        rrca
        rrca
        rrca
        rrca
        call hex1
        pop af
hex1:   and 0x0F
        add a, 0x90
        daa
        adc a, 0x40
        daa
        jp putc
wptr:   defw 0
ptr:    defw 0
idx:    defw 0
cnt:    defw 0
c1c:    defb 0
pattab: defb 0x1C,0x1B,0x1C,0x1D,0x1C,0x1C,0x00,0xFF
prompt: defb "A>$"
cmsg:   defb "C1C=$"
crlf:   defb 13,10,'$'
ok:     defb "RAW=OK",13,10,'$'
bmsg:   defb "RAW=BAD",13,10,'$'
""")

pathlib.Path(proof, "punch.asm").write_text("""        org 0x100
        ld hl, msg
pl:     ld a, (hl)
        or a
        ret z
        push hl
        ld c, a
        ld a, 0x12
        ld hl, (0x0001)
        ld l, a
        call jphl
        pop hl
        inc hl
        jr pl
jphl:   jp (hl)
msg:    defb "PUNCH=OK",13,10,0
""")

pathlib.Path(proof, "ret.asm").write_text("""        org 0x100
        ld hl, 0xE000
        ld de, 0xE001
        ld bc, 0x0759
        ld (hl), 0
        ldir
        ld hl, 0xE75D
        ld de, 0xE75E
        ld bc, 0x01A2
        ld (hl), 0
        ldir
        ld c, 9
        ld de, msg
        call 5
        jp 0xE751
msg:    defb "RET=OK",13,10,'$'
""")
pathlib.Path(proof, "wboot.asm").write_text("""        org 0x100
        ld hl, 0xE000
        ld de, 0xE001
        ld bc, 0x08FF
        ld (hl), 0
        ldir
        ld c, 9
        ld de, msg
        call 5
        ld c, 0
        call 5
msg:    defb "WBOOT=OK",13,10,'$'
""")
pathlib.Path(proof, "jp0.asm").write_text("""        org 0x100
        ld hl, 0xE000
        ld de, 0xE001
        ld bc, 0x08FF
        ld (hl), 0
        ldir
        ld c, 9
        ld de, msg
        call 5
        jp 0
msg:    defb "JP0=OK",13,10,'$'
""")
for name, ch, tail in (("stream1", "a", "        ret\n"),
                       ("stream2", "b", "        jp 0\n")):
    marker = "RET=OK" if name == "stream1" else "JP0=OK"
    pathlib.Path(proof, name + ".asm").write_text(f"""        org 0x100
        ld b, 255
lp:     push bc
        ld e, '{ch}'
        ld c, 2
        call 5
        pop bc
        djnz lp
        ld c, 9
        ld de, msg
        call 5
{tail}msg:    defb "{marker}",13,10,'$'
""")
for name, size in (("capok", 0xDE00), ("capno", 0xE706)):
    pathlib.Path(proof, name + ".asm").write_text(f"""        org 0x100
        ld c, 9
        ld de, msg
        call 5
        ret
msg:    defb "CAP=OK",13,10,'$'
        defs 0x{size - 0x100:04X} - ($ - 0x100), 0
""")
pathlib.Path(proof, "bios.asm").write_text("""        org 0x100
        ld de, 0x0080
        call 0xFF24
        ld bc, 0
        call 0xFF1B
        call 0xFF27
        cp 1
        jr nz, bad
        ld c, 9
        ld de, ok
        call 5
        ret
bad:    ld c, 9
        ld de, badm
        call 5
        ret
ok:     defb "BIOS=OK",13,10,'$'
badm:   defb "BIOS=BAD",13,10,'$'
""")
pathlib.Path(proof, "rand.asm").write_text("""        org 0x100
        ld c, 19
        ld de, fcb
        call 5
        ld c, 22
        ld de, fcb
        call 5
        inc a
        jp z, bad
        ld hl, 0x0080
        ld de, 0x0081
        ld bc, 0x007F
        ld (hl), 0x11
        ldir
        ld c, 21
        ld de, fcb
        call 5
        or a
        jp nz, bad
        ld hl, 10
        ld (fcb+33), hl
        xor a
        ld (fcb+35), a
        ld hl, 0x0080
        ld de, 0x0081
        ld bc, 0x007F
        ld (hl), 0x22
        ldir
        ld c, 40
        ld de, fcb
        call 5
        or a
        jp nz, bad
        ld c, 16
        ld de, fcb
        call 5
        ld c, 15
        ld de, fcb
        call 5
        inc a
        jp z, bad
        ld a, 2
        ld (fcb+12), a
        ld a, 3
        ld (fcb+32), a
        xor a
        ld (fcb+14), a
        ld c, 36
        ld de, fcb
        call 5
        ld a, (fcb+33)
        cp 3
        jp nz, bad
        ld a, (fcb+34)
        cp 1
        jp nz, bad
        ld hl, 5
        ld (fcb+33), hl
        xor a
        ld (fcb+35), a
        ld hl, 0x0080
        ld de, 0x0081
        ld bc, 0x007F
        ld (hl), 0x55
        ldir
        ld c, 33
        ld de, fcb
        call 5
        or a
        jp nz, bad
        ld hl, 0x0080
        ld bc, 0x0080
chkz:   ld a, (hl)
        or a
        jp nz, bad
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, chkz
        ld hl, 10
        ld (fcb+33), hl
        xor a
        ld (fcb+35), a
        ld c, 33
        ld de, fcb
        call 5
        or a
        jp nz, bad
        ld a, (0x0080)
        cp 0x22
        jp nz, bad
        ld c, 9
        ld de, ok
        call 5
        ret
bad:    ld c, 9
        ld de, badm
        call 5
        ret
fcb:    defb 0, "RAND    DAT", 0, 0, 0, 0
        defs 20, 0
ok:     defb "RAND=OK",13,10,'$'
badm:   defb "RAND=BAD",13,10,'$'
""")
pathlib.Path(proof, "rov.asm").write_text("""        org 0x100
        ld c, 19
        ld de, fcb
        call 5
        ld c, 22
        ld de, fcb
        call 5
        inc a
        jp z, bad
        ld hl, 0x0080
        ld de, 0x0081
        ld bc, 0x007F
        ld (hl), 0x33
        ldir
        ld c, 21
        ld de, fcb
        call 5
        or a
        jp nz, bad
        ld c, 16
        ld de, fcb
        call 5
        ld c, 28
        ld de, fcb
        call 5
        inc a
        jp z, bad
        ld c, 29
        ld de, fcb
        call 5
        ld a, h
        or l
        jp z, bad
        ld a, l
        and 1
        jp z, bad
        ld a, h
        cp 0xFF
        jr nz, rov_ok
        ld a, l
        cp 0xFF
        jp z, bad
rov_ok: ld a, (fcb+1)
        or 0x80
        ld (fcb+1), a
        ld c, 30
        ld de, fcb
        call 5
        inc a
        jp z, bad
        ld c, 9
        ld de, ok
        call 5
        ret
bad:    ld c, 9
        ld de, badm
        call 5
        ret
fcb:    defb 0, "ROV     DAT", 0, 0, 0, 0
        defs 20, 0
ok:     defb "ROV=OK",13,10,'$'
badm:   defb "ROV=BAD",13,10,'$'
""")
PY
python3 - "$PROOF" "$BUILD/system.map" << 'PY'
import pathlib, sys
proof = pathlib.Path(sys.argv[1])
syms = {}
for line in pathlib.Path(sys.argv[2]).read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
        syms[parts[0]] = int(parts[2][1:], 16)
prtflag = syms["prtflag"]
# CKEY. BDOS function 6 input, then RX=hh. The key path is cooked, so
# the Ctrl-\ prefix still steps the client. BIOS CONIN is raw for XMODEM
# /X0 and is covered by the XMODEM packet proof instead.
pathlib.Path(proof, "ckey.asm").write_text("""        org 0x100
loop:   ld hl, kmsg
        call puts
        ld c, 6
        ld e, 0xFF
        call 5
        push af
        ld hl, rmsg
        call puts
        pop af
        call hex
        ld hl, nl
        call puts
        jr loop
puts:   ld a, (hl)
        or a
        ret z
        push hl
        ld c, a
        call 0xFF0C
        pop hl
        inc hl
        jr puts
hex:    push af
        rrca
        rrca
        rrca
        rrca
        call hex1
        pop af
hex1:   and 0x0F
        add a, 0x90
        daa
        adc a, 0x40
        daa
        ld c, a
        call 0xFF0C
        ret
kmsg:   defb "K> ", 0
rmsg:   defb "RX=", 0
nl:     defb 13, 10, 0
""")
# FN1. BDOS function 1. Prints the list flag before and after, and
# RX=hh for the returned byte. CTRL-P must flip the flag and CTRL-S
# must take its resume key; neither may come back as a byte.
pathlib.Path(proof, "fn1.asm").write_text(f"""        org 0x100
PRTFLAG equ 0x{prtflag:04X}
loop:   ld hl, pmsg
        call puts
        ld a, (PRTFLAG)
        call hex
        ld hl, kmsg
        call puts
        ld c, 1
        call 5
        push af
        ld hl, rmsg
        call puts
        pop af
        push af
        call hex
        ld hl, pmsg
        call puts
        ld a, (PRTFLAG)
        call hex
        ld hl, nl
        call puts
        jr loop
puts:   ld a, (hl)
        or a
        ret z
        push hl
        ld c, a
        call 0xFF0C
        pop hl
        inc hl
        jr puts
hex:    push af
        rrca
        rrca
        rrca
        rrca
        call hex1
        pop af
hex1:   and 0x0F
        add a, 0x90
        daa
        adc a, 0x40
        daa
        ld c, a
        call 0xFF0C
        ret
pmsg:   defb "P=", 0
kmsg:   defb " K> ", 0
rmsg:   defb " RX=", 0
nl:     defb 13, 10, 0
""")
PY
( cd "$PROOF" && z88dk-z80asm -b frgn.asm && z88dk-z80asm -b deep.asm && \
  z88dk-z80asm -b spin1.asm && z88dk-z80asm -b spin2.asm && \
  z88dk-z80asm -b canary.asm && z88dk-z80asm -b spfail.asm && \
  z88dk-z80asm -b alv.asm && z88dk-z80asm -b ret.asm && \
  z88dk-z80asm -b wboot.asm && z88dk-z80asm -b jp0.asm && \
  z88dk-z80asm -b rand.asm && z88dk-z80asm -b rov.asm && \
  z88dk-z80asm -b stream1.asm && z88dk-z80asm -b stream2.asm && \
  z88dk-z80asm -b bios.asm && z88dk-z80asm -b capok.asm && \
  z88dk-z80asm -b capno.asm && z88dk-z80asm -b ckey.asm && \
  z88dk-z80asm -b fn1.asm && z88dk-z80asm -b rawread.asm && \
  z88dk-z80asm -b rawrd2.asm && z88dk-z80asm -b punch.asm )

: "${CPM_IDE:?Set CPM_IDE to a checkout of https://github.com/feilipu/CPM-IDE}"
CPMIDE=$CPM_IDE
FAULTFAT="$PROOF/fault-fat16.bin"
rm -rf "$PROOF/fault-src"
mkdir -p "$PROOF/fault-src/A" "$PROOF/fault-src/B" "$PROOF/fault-src/D"
for name in frgn deep spin1 spin2 canary spfail alv ret wboot jp0 rand rov \
            stream1 stream2 bios; do
    cp "$PROOF/$name.bin" "$PROOF/fault-src/A/$(printf '%s' "$name" | tr 'a-z' 'A-Z').COM"
done
for name in ckey fn1 rawread rawrd2 punch; do
    cp "$PROOF/$name.bin" "$PROOF/fault-src/B/$(printf '%s' "$name" | tr 'a-z' 'A-Z').COM"
done
cp "$CPMIDE/CPM Drives/DRI-CPM22/XMODEM.COM" "$PROOF/fault-src/B/XMODEM.COM"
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
plant(root + 64, "D", 11)
path.write_bytes(image)
PY

# The loader-cap probes use a separate volume so their large files do not
# change the free-space and directory shape the other faults run against.
CAPFAT="$PROOF/cap-fat16.bin"
rm -rf "$PROOF/cap-src"
cp -r "$PROOF/fault-src" "$PROOF/cap-src"
cp "$PROOF/capok.bin" "$PROOF/cap-src/A/CAPOK.COM"
cp "$PROOF/capno.bin" "$PROOF/cap-src/A/CAPNO.COM"
python3 "$REPO/tests/fixtures/mkfat_system.py" "$CAPFAT" --src "$PROOF/cap-src"
python3 - "$CAPFAT" << 'PY'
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

# The three real CP/M space tools run against one dedicated volume so
# their file sizes do not change the fault fixtures. The DPB they read
# is the fixed 8 MB block.
TOOLFAT="$PROOF/tool-fat16.bin"
rm -rf "$PROOF/tool-src"
mkdir -p "$PROOF/tool-src/A"
cp "$CPMIDE/CPM Drives/DRI-CPM22/STAT.COM" "$PROOF/tool-src/A/STAT.COM"
cp "$CPMIDE/CPM Drives/DRI-CPM22/sd.com" "$PROOF/tool-src/A/SD.COM"
cp "$CPMIDE/CPM Drives/DRI-CPM22/survey.com" "$PROOF/tool-src/A/SURVEY.COM"
cp "$PROOF/alv.bin" "$PROOF/tool-src/A/ALV.COM"
python3 "$REPO/tests/fixtures/mkfat_system.py" "$TOOLFAT" --src "$PROOF/tool-src"
python3 - "$TOOLFAT" << 'PY'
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
    counter=${MK_COUNTER:-90000000}
    set +e
    env MK_PRODUCT_SHELL=1 \
        MK_PRODUCT_LINES="$lines" \
        MK_FIFO_MAX="${MK_FIFO_MAX:-4}" \
        MK_STREAM_CHUNK="${MK_STREAM_CHUNK:-134}" \
        MK_STREAM_GAP="${MK_STREAM_GAP:-0}" \
        MK_DRIVES_CONSOLES_PROOF="$PROOF/$name-host-io.txt" \
        MK_DRIVES_CONSOLES_FAT="$FAULTFAT" \
        "$@" \
        "$TICKS" -mz180 -x "$BUILD/system.map" -end proof_done \
        -int 128 -lua "$REPO/tests/models/storage-system.lua" \
        -counter "$counter" "$BUILD/system-raw.bin" \
        >"$PROOF/$name-banner.txt" 2>"$PROOF/$name-ticks.err"
    rc=$?
    set -e
    echo "ticks_exit=$rc" >>"$PROOF/$name-ticks.err"
}

# F4. A client calls FN_LOOK, FN_CLEAR, FN_BIND, the removed hold calls,
# FN_CLIENT, FN_RELEASE, FN_ACCEPT, FN_DONE, FN_PAUSE, FN_COM, and an
# unknown number. Every call must return 0xFF and the machine must live.
fault_run foreign 'cpm . 1|A:FRGN|exit'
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

# F5. The client TPA has no kernel canary. CANARY.COM reads 0xE87F and
# must not find 0xA5; DEEP is a legal TPA stack user and must stay warm;
# SPFAIL enters common RAM and must still die in fail_sp.
fault_run canary 'cpm . 1|A:CANARY|^1C1B|banks|halt'
python3 - "$PROOF/canary-banner.txt" "$PROOF/canary-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "CANARY=NO" not in text:
    fail.append("client TPA still carries the kernel canary")
if "CANARY=A5" in text:
    fail.append("0xE87F still holds 0xA5")
after = text[text.find("CANARY=NO"):] if "CANARY=NO" in text else ""
if "\n1 warm" not in after or "0 shell" not in after:
    fail.append("client did not stay warm after returning through the CCP door")
if "FAIL" in text or "FAIL" in err:
    fail.append("task fault stopped the board")
if "HALT" not in after:
    fail.append("shell did not reach halt")
if fail:
    print(after[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product canary PASS")
PY

fault_run deep 'cpm . 1|A:DEEP|^1C1B|banks|halt'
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

fault_run spfail 'cpm . 1|A:SPFAIL|banks|halt'
python3 - "$PROOF/spfail-banner.txt" "$PROOF/spfail-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "\n1 warm" in text:
    fail.append("common-stack client was not killed")
if "1 stopped" not in text and "1 cold" not in text:
    fail.append("banks did not name the killed client stopped or cold")
if "0 shell" not in text:
    fail.append("shell did not survive the common-stack kill")
if " FAIL" in text or "FAIL" in err:
    fail.append("task fault stopped the board")
if "HALT" not in text:
    fail.append("shell did not reach halt")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product spfail PASS")
PY

# B. The three CCP doors. Each program overwrites the CCP range, prints
# a marker, and leaves through its door. The common reloader must copy
# the CCP back, and the bank must stay warm.
for pair in ret:RET=OK wboot:WBOOT=OK jp0:JP0=OK; do
    door=${pair%%:*}
    marker=${pair#*:}
    fault_run "$door" "cpm . 1|A:$(printf '%s' "$door" | tr 'a-z' 'A-Z')|^1C1B|banks|halt"
    python3 - "$PROOF/$door-banner.txt" "$PROOF/$door-ticks.err" "$marker" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
marker = sys.argv[3]
fail = []
if marker not in text:
    fail.append(f"marker {marker} missing")
after = text[text.find(marker):] if marker in text else text
if "A>" not in after:
    fail.append("CCP prompt missing after the reload")
if "\n1 warm" not in after or "0 shell" not in after:
    fail.append("bank did not stay warm after the reload")
if "FAIL" in text or "FAIL" in err:
    fail.append("task fault stopped the board")
if "HALT" not in after:
    fail.append("shell did not reach halt")
if fail:
    print(after[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print(f"product {marker} PASS")
PY
done

# B. Two clients, both streaming, returning through different doors while
# the other bank's console interrupt is live. Both must reach A> and stay
# warm; this is the case that stresses the parked SP in ccp_reload.
fault_run twoclient 'cpm . 1|^1C1B|cpm . 2|^1C1B413A53545245414D310D|^1C1D413A53545245414D320D|^1C1B1C1B|banks|halt'
python3 - "$PROOF/twoclient-banner.txt" "$PROOF/twoclient-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
ret = text.find("RET=OK")
jp0 = text.find("JP0=OK")
if ret < 0 or jp0 < 0:
    fail.append("streaming return markers missing")
if ret >= 0 and "A>" not in text[ret:]:
    fail.append("client 1 did not reach the CCP prompt")
if jp0 >= 0 and "A>" not in text[jp0:]:
    fail.append("client 2 did not reach the CCP prompt")
if "\n1 warm" not in text or "\n2 warm" not in text:
    fail.append("banks did not name both clients warm")
if "0 shell" not in text:
    fail.append("shell did not survive the two-client reloads")
if "FAIL" in text or "FAIL" in err:
    fail.append("task fault stopped the board")
if "HALT" not in text:
    fail.append("shell did not reach halt")
if fail:
    print(text[-4000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product twoclient PASS")
PY

# F4. BIOS disk entries stay on BDOS. A direct BIOS READ returns A = 1
# and the machine lives.
fault_run bios 'cpm . 1|A:BIOS|exit|halt'
python3 - "$PROOF/bios-banner.txt" "$PROOF/bios-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "BIOS=OK" not in text:
    fail.append("BIOS READ did not return A = 1")
if "BIOS=BAD" in text:
    fail.append("BIOS READ returned a different status")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product BIOS PASS")
PY

# F1. The vendored CCP loader refuses a COM whose end reaches CBASE
# (0xE000). A COM ending just below that cap loads; a COM that would reach
# 0xE806 is refused with a normal error and does not run.
CAP_SAVE=$FAULTFAT
FAULTFAT=$CAPFAT
fault_run capok 'cpm . 1|A:CAPOK|exit|halt'
python3 - "$PROOF/capok-banner.txt" "$PROOF/capok-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "CAP=OK" not in text:
    fail.append("COM ending just below the loader cap did not run")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product CAP-OK PASS")
PY

fault_run capno 'cpm . 1|A:CAPNO|exit|halt'
python3 - "$PROOF/capno-banner.txt" "$PROOF/capno-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "CAP=OK" in text:
    fail.append("COM past the loader cap ran")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if "\n> " not in text and "A>" not in text:
    fail.append("loader refusal did not return to a prompt")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product CAP-NO PASS")
PY

FAULTFAT=$CAP_SAVE

# C2. Function 31 and function 27 must agree on the fixed 8 MB
# capacity: BSH 6, BLM 63, DSM 1023, and a 128-byte vector in bdos_rec
# (SD and SURVEY scale free space by BSH-3). Only the used 8 KB blocks
# are set. The probe fills 0x8000; 0xE6FE is the CCP stack top and is
# deliberately not touched.
fault_run alv 'cpm . 1|A:ALV|exit|halt'
python3 - "$PROOF/alv-banner.txt" "$PROOF/alv-ticks.err" "$PROOF/fault-src" << 'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
src = pathlib.Path(sys.argv[3])
fail = []
if "ALV=OK" not in text:
    fail.append("function 27/31 probe failed")
if "EMPTY=OK" not in text:
    fail.append("empty-drive vector was not all free / fixed DSM")
for bad in ("ALV=BAD", "ALV=BADHL", "ALV=CLOBBERED"):
    if bad in text:
        fail.append(f"{bad} in the allocation-vector probe")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
rows = {}
for m in re.finditer(r"([AB]): DSM=([0-9A-F]{4}) BSH=([0-9A-F]{2}) "
                     r"BLM=([0-9A-F]{2}) LEN=([0-9A-F]{2}) "
                     r"USED=([0-9A-F]{4})", text):
    rows[m.group(1)] = (int(m.group(2), 16), int(m.group(3), 16),
                        int(m.group(4), 16), int(m.group(5), 16),
                        int(m.group(6), 16))
if set(rows) != {"A", "B"}:
    fail.append(f"DPB rows {rows}")
else:
    for letter, (dsm, bsh, blm, vlen, used) in rows.items():
        if (dsm, bsh, blm, vlen) != (0x03FF, 6, 63, 128):
            fail.append(f"{letter}: DPB {dsm:X} {bsh:X} {blm:X} {vlen:X}")
        if not 0 < used <= 1024:
            fail.append(f"{letter}: USED {used}")
    if not (rows["A"][4] > rows["B"][4] > 0):
        fail.append(f"used bits do not follow the files: {rows}")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product ALV PASS")
PY

# F2. Random record 36/40 and random read 33: the zero-filled gap reads
# back as zeros, the written record reads back, and fn 36 computes r0..r2.
fault_run rand 'cpm . 1|A:RAND|exit|halt'
python3 - "$PROOF/rand-banner.txt" "$PROOF/rand-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "RAND=OK" not in text:
    fail.append("random I/O probe failed")
if "RAND=BAD" in text:
    fail.append("random I/O returned an error or wrong data")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product RAND PASS")
PY

# F3. Functions 28/29/30: fn 28 sets the drive R/O bit, fn 29 returns it,
# fn 30 applies the file attributes. The vector must not be 0x00FF.
fault_run rov 'cpm . 1|A:ROV|exit|halt'
python3 - "$PROOF/rov-banner.txt" "$PROOF/rov-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "ROV=OK" not in text:
    fail.append("R/O vector or attribute probe failed")
if "ROV=BAD" in text:
    fail.append("fn 28/29/30 returned an error")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product ROV PASS")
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
fault_run chain-kill 'cpm . 7|^1C1D|rmb 7|banks|halt' \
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
fault_run reap 'cpm . 1|^1C1D|cpm . 2|^1C1D|cpm . 3|^1C1D|cpm . 4|^1C1D|cpm . 5|^1C1D|cpm . 6|^1C1D|cpm . 7|^1C1D|rmb 1|rmb 2|rmb 3|rmb 4|rmb 5|rmb 6|rmb 7|banks|ls|halt'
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
# `^413A5350494E310D1C1D` is "A:SPIN1" + CR + Ctrl-\ Ctrl-]. The
# Ctrl-\ prefix and Ctrl-] are read by SPIN1's first FN_CONIN and move
# port 0 to client 2, which then runs A:SPIN2. The shell keeps no port
# and stays parked.
rm -f "$PROOF/fair.txt"
fault_run fair 'cpm . 1|^1C1B|cpm . 2|^413A5350494E310D1C1B413A5350494E320D' \
    MK_FAIR_LOG="$PROOF/fair.txt" MK_FAIR_INDEX="$K_READY1_INDEX" \
    MK_FAIR_ITEMS="$K_ITEM_A,$K_ITEM_B" MK_FAIR_ARM=4
python3 - "$PROOF/fair.txt" "$PROOF/fair-banner.txt" "$K_ITEM_A" "$K_ITEM_B" << 'PY'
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
# The model logs the two item addresses the check arms, as %04X.
a_key = f"{int(sys.argv[3], 16):04X}"
b_key = f"{int(sys.argv[4], 16):04X}"
a = counts.get(a_key)
b = counts.get(b_key)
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

# Console key contract. A client owner receives ESC (0x1B) and GS
# (0x1D) as data. From a client, Ctrl-\ (0x1C) is the port-step prefix:
# Ctrl-\ Ctrl-[ steps down and Ctrl-\ Ctrl-] steps up. A lone prefix is
# consumed and the byte after it is delivered. The shell keeps the
# single-key Ctrl-[ / Ctrl-] step.
fault_run ckey 'cpm . 1|B:CKEY|^1B|^42|^1C1D|banks|halt'
python3 - "$PROOF/ckey-banner.txt" "$PROOF/ckey-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "RX=1B" not in text:
    fail.append("client did not receive ESC")
escat = text.find("RX=1B")
ret = text.find("Returned", escat) if escat >= 0 else -1
rx42 = text.find("RX=42", escat) if escat >= 0 else -1
if escat < 0 or rx42 < 0 or (ret >= 0 and ret < rx42):
    fail.append("ESC moved the port before the next client byte")
if ret < 0:
    fail.append("Ctrl-\\ Ctrl-] did not return the port to the shell")
after = text[ret:] if ret >= 0 else ""
if "\n1 warm" not in after or "0 shell" not in after:
    fail.append("bank 1 was not warm after the prefix step")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product ckey PASS")
PY

fault_run gs 'cpm . 1|B:CKEY|^1D|^43|^1C1B|banks|halt'
python3 - "$PROOF/gs-banner.txt" "$PROOF/gs-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "RX=1D" not in text:
    fail.append("client did not receive GS")
gsi = text.find("RX=1D")
rx43 = text.find("RX=43", gsi) if gsi >= 0 else -1
ret = text.find("Returned", gsi) if gsi >= 0 else -1
if gsi < 0 or rx43 < 0 or (ret >= 0 and ret < rx43):
    fail.append("GS moved the port before the next client byte")
if ret < 0 or "\n1 warm" not in text[ret:]:
    fail.append("bank 1 was not warm after the prefix step")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product gs PASS")
PY

fault_run prefix 'cpm . 1|B:CKEY|^1C41|^1C1B|banks|halt'
python3 - "$PROOF/prefix-banner.txt" "$PROOF/prefix-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "RX=41" not in text:
    fail.append("the byte after a lone prefix was not delivered")
if "RX=1C" in text:
    fail.append("the lone prefix was delivered to the client")
if "\n1 warm" not in text or "0 shell" not in text:
    fail.append("the shell did not take the port back")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product prefix PASS")
PY

# Shell single-key step still works, and a client keeps only the prefix.
fault_run shellstep 'cpm . 1|^1C1B|^1D0D|B:CKEY|^41|^1C1B|banks|halt'
python3 - "$PROOF/shellstep-banner.txt" "$PROOF/shellstep-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if text.count("Returned") < 2:
    fail.append("a prefix step did not return to the shell")
if "RX=41" not in text:
    fail.append("the second shell Ctrl-] did not reach the client")
if "\n1 warm" not in text:
    fail.append("bank 1 was not warm")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product shellstep PASS")
PY

# Reader device. XMODEM /X0 reads BIOS CONIN, and /X1 reads BIOS READER
# and writes BIOS PUNCH. BDOS 3 is the same reader. All must be blocking
# and prefix-free, so every byte (including 0x1C and the 0x1C 0x1B /
# 0x1C 0x1D / 0x1C 0x1C pairs) reaches the program unchanged. The two
# runs split the 256-byte stream between BIOS READER and BDOS 3; the
# packet test below covers BIOS CONIN.
RAW0=$(python3 -c 'print("".join(format(i, "02X") for i in range(256)))')
RAW1=$(python3 -c 'print("1C1B1C1D1C1C00FF" * 32)')
fault_run raw0 "cpm . 1|B:RAWREAD|^$RAW0|exit|halt"
python3 - "$PROOF/raw0-banner.txt" "$PROOF/raw0-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "RAW=OK" not in text:
    fail.append("all-values reader stream was not delivered")
if "C1C=01" not in text:
    fail.append("the 0x1C count is not 1")
if "RAW=BAD" in text:
    fail.append("a reader byte was lost or changed")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product raw all-values PASS")
PY

fault_run raw1 "cpm . 1|B:RAWRD2|^$RAW1|exit|halt"
python3 - "$PROOF/raw1-banner.txt" "$PROOF/raw1-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "RAW=OK" not in text:
    fail.append("0x1C pair stream was not delivered")
if "C1C=80" not in text:
    fail.append("the 0x1C pair count is not 128")
if "RAW=BAD" in text:
    fail.append("a reader byte was lost or changed")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product raw 0x1C pairs PASS")
PY

# BIOS PUNCH is the XMODEM /X1 output direction. It must reach the
# console unchanged.
fault_run punch 'cpm . 1|B:PUNCH|exit|halt'
python3 - "$PROOF/punch-banner.txt" "$PROOF/punch-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if "PUNCH=OK" not in text:
    fail.append("BIOS PUNCH did not reach the console")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product punch PASS")
PY

# XMODEM /X0. The transfer port is BIOS CONIN, which is now a raw read:
# the packet's 0x1C/0x1B/0x1D bytes are data, not the port-step prefix.
# A complete one-block hostile file must land, and the console must show
# only text. The sender waits for the C poll after the 10-second purge;
# the model's ~ trigger matches "with CRCsC" and then streams the packet.
XMPACKET=$(python3 - << 'PY'
def crc16(data):
    crc = 0
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 \
                  else (crc << 1) & 0xFFFF
    return crc
packet = b""
for block in range(1, 15):
    data = bytes([0x1C, 0x1B, 0x1C, 0x1D, 0x1C, 0x1C, 0x1B, 0x1D]) * 16
    data = bytes([(b + block) & 0xFF for b in data])
    c = crc16(data)
    packet += bytes([0x01, block, 0xFF - block]) + data
    packet += bytes([c >> 8, c & 0xFF])
packet += bytes([0x04])
print(packet.hex().upper())
PY
)
MK_FIFO_MAX=256 MK_STREAM_CHUNK=133 MK_STREAM_GAP=4000000 MK_COUNTER=700000000 \
fault_run xmodem "cpm . 1|B:XMODEM B:HOSTILE.BIN /R /X0|~with CRCsC:^$XMPACKET|DIR B:|exit|halt"
python3 - "$PROOF/xmodem-banner.txt" "$PROOF/xmodem-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
for needle in ("Receiving via CON", "Received 14 blocks", "HOSTILE  BIN"):
    if needle not in text:
        fail.append(f"missing {needle!r}")
recv = text.find("Received 14 blocks")
early = text.find("Returned")
if recv < 0:
    recv = len(text)
if early >= 0 and early < recv:
    fail.append("the port moved during the XMODEM receive")
for bad in ("timeout", "Can,t sync", "bad block", "Cancelled"):
    if bad in text:
        fail.append(f"{bad!r} in the XMODEM run")
for ch in ("\x1b", "\x1c", "\x1d", "\x00"):
    if ch in text:
        fail.append("binary byte echoed to the console")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if "HALT" not in text:
    fail.append("shell did not reach halt")
if fail:
    print(text[-5000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product XMODEM /X0 PASS")
PY

# The real space tools. Function 31 gives every letter the fixed 8 MB
# DPB and function 27 marks only the used 8 KB blocks. STAT, SD, and
# SURVEY must all report the same free figure, and that figure plus the
# used blocks must be the 8192K capacity.
TOOL_SAVE=$FAULTFAT
FAULTFAT=$TOOLFAT
MK_COUNTER=130000000 fault_run tools 'cpm . 1|A:ALV|A:STAT|A:SD|A:SURVEY|exit|halt'
FAULTFAT=$TOOL_SAVE
python3 - "$PROOF/tools-banner.txt" "$PROOF/tools-ticks.err" << 'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
m = re.search(r"A: DSM=([0-9A-F]{4}) BSH=([0-9A-F]{2}) "
              r"BLM=([0-9A-F]{2}) LEN=([0-9A-F]{2}) "
              r"USED=([0-9A-F]{4})", text)
if not m:
    fail.append("tool-fixture ALV row missing")
    used = None
else:
    dsm, bsh, blm, vlen, used = (int(m.group(i), 16) for i in range(1, 6))
    if (dsm, bsh, blm, vlen) != (0x03FF, 6, 63, 128):
        fail.append(f"tool DPB {dsm:X} {bsh:X} {blm:X} {vlen:X}")
space = re.search(r"A: R/W, Space: (\d+)k", text)
free = re.search(r"Free: (\d+)k", text)
remain = re.search(r"with (\d+)K bytes remaining", text)
if not space:
    fail.append("STAT space line missing")
if not free:
    fail.append("SD free line missing")
if not remain:
    fail.append("SURVEY remaining line missing")
if space and free and remain:
    values = (int(space.group(1)), int(free.group(1)), int(remain.group(1)))
    if len(set(values)) != 1:
        fail.append(f"the three space tools disagree: {values}")
    elif used is not None and values[0] + used * 8 != 8192:
        fail.append(f"free {values[0]} + used {used}*8 is not 8192K")
for needle in ("Drive A:", "bytes in", "BDOS at E906",
               "59654 Bytes in TPA"):
    if needle not in text:
        fail.append(f"missing {needle!r}")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-4000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product tools PASS")
PY

# BDOS function 1 checks CTRL-P and CTRL-S on input (manual 5-11).
# P=00 before and P=01 after the first read: the CTRL-P toggled the
# list echo and was not returned. The second CTRL-P toggles it back.
# CTRL-S takes its next key. CTRL-S CTRL-C warm-boots instead of
# returning a byte.
fault_run fn1 'cpm . 1|B:FN1|^1041|^1042|^135A43|^1303|^1C1B|banks|halt'
python3 - "$PROOF/fn1-banner.txt" "$PROOF/fn1-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
for bad in ("RX=10", "RX=13", "RX=03"):
    if bad in text:
        fail.append(f"function 1 returned {bad}")
first = text.find("P=00 K> A RX=41P=01")
second = text.find("P=01 K> B RX=42P=00")
third = text.find("P=00 K> C RX=43P=00")
if first < 0:
    fail.append("CTRL-P did not toggle 0 to 1 around the returned 41")
if second < 0:
    fail.append("the second CTRL-P did not toggle 1 to 0")
if third < 0:
    fail.append("CTRL-S did not take its pair before the returned 43")
boot = text.find("RX=43")
if boot >= 0 and "\nA>" not in text[boot:]:
    fail.append("CTRL-S CTRL-C did not warm-boot the CCP")
if "\n1 warm" not in text:
    fail.append("bank 1 was not warm")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product fn1 PASS")
PY

# Shell minimum controls. Ctrl-P recalls the newest replay line, Ctrl-C
# abandons a line, Ctrl-U erases one, and DEL cold-restarts the machine
# (Ctrl-Alt-Backspace). The banner appears twice: once at boot and once
# after the cold restart.
fault_run shellctrl 'help|^100D|^61626303|^61626315|banks|^7F|banks|halt'
python3 - "$PROOF/shellctrl-banner.txt" "$PROOF/shellctrl-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
if text.count("SC131 yash - SC131 shell") != 2:
    fail.append("Ctrl-P did not recall the help line")
if "^C" not in text:
    fail.append("Ctrl-C did not abandon the line")
if text.count("\b") < 6:
    fail.append("Ctrl-U did not erase the line")
if text.count("SC131 yash\n") != 2:
    fail.append("DEL did not cold-restart the machine")
if "\n0 shell\n" not in text:
    fail.append("shell did not return after the cold restart")
if "FAIL" in text or "FAIL" in err:
    fail.append("fail text")
if fail:
    print(text[-3000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("product shellctrl PASS")
PY

# F11. Stack high-water on the armed product kernel. The model records
# the lowest byte each task writes in its own stack window while that
# task is current. mkcpm, ls, and format are the deepest monitor and
# disk paths the shipped image reaches without a card image. The kernel
# frame lives in the TCB slot, so the floor is the 2-byte return PC.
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
        # The entry frame lives in the TCB slot, so a task stack only
        # takes the 2-byte return PC. This scenario can stay in the
        # shell/disk path and never schedule idle; that is not a stack
        # budget failure. The shell and disk rows stay required.
        if name != "idle":
            fail.append(f"{name} stack was not measured")
    elif not 2 <= used[name] < 128:
        fail.append(f"{name} stack high-water {used[name]} outside the budget")
if "FAIL" in text:
    fail.append("fail text")
if fail:
    print(log.read_text() if log.is_file() else "missing stack log")
    print("\n".join(fail))
    raise SystemExit(1)
print("product stack PASS shell={shell} disk={disk} idle={idle}".format(
    shell=used.get("shell", 0), disk=used.get("disk", 0), idle=used.get("idle", "not-run")))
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
