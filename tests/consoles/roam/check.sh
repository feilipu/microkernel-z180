#!/bin/sh
# tests/consoles/roam/check.sh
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
# Assemble the roam image and run it under z88dk-ticks.
# -mz180 selects the Z180. model.lua owns memory, both ASCI ports, DMA,
# and the FAT16 RAM disk. A zero-length assembler diagnostic is required.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/consoles-roam"
PROOF="$PROOF_ROOT/consoles-roam"
TICKS=z88dk-ticks
ADAPT="$REPO/tools/adapt/drives_consoles.py"
ORG="$REPO/tools/bank_org.py"

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" \
    "$PROOF/tx0.bin" "$PROOF/tx1.bin" \
    "$PROOF/progress.txt" "$BUILD/asm.err" "$BUILD/size.err"

python3 "$REPO/tests/fixtures/mkfat_bank_switch.py" "$PROOF/fat16.bin"
python3 "$ADAPT" "$BUILD"
python3 "$REPO/tools/rx_order.py" "$BUILD"
if [ -e "$BUILD/fatfs.inc" ] || [ -e "$BUILD/fatbss.inc" ] || \
   [ -e "$BUILD/sdio.inc" ] || [ -e "$BUILD/diskio_sd.c" ] || \
   [ -e "$BUILD/sdconst.inc" ]; then
    echo "adapt wrote a copied fat or sd fragment" >&2
    exit 1
fi
rm -f "$BUILD"/size.bin "$BUILD"/size_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -I"$BUILD" -O"$BUILD" size.asm ) 2>"$BUILD/size.err"
if [ -s "$BUILD/size.err" ]; then
    echo "size assembler warnings or errors:" >&2
    cat "$BUILD/size.err" >&2
    exit 1
fi
python3 "$ORG" --profile system "$BUILD/size.map" "$BUILD/bank.inc"
python3 "$REPO/tools/z88dk_link.py" --set drives --here "$ROOT" --build "$BUILD" \
    --ceiling-file "$BUILD/bank.inc" --ceiling-minus 0x800 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi

BIN="$BUILD/proof.bin"
MAP="$BUILD/proof.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    exit 1
fi

set +e
MK_ROAM_PROOF="$PROOF/host-io.txt" \
MK_ROAM_FAT="$PROOF/fat16.bin" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/consoles-roam.lua" \
    -counter 400000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$ROOT" "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$PROOF/tx0.bin" "$REPO" << 'PY'
import pathlib, re, sys
bin_path, map_path, root, banner_path, err_path, io_path, tx_path, repo = map(pathlib.Path, sys.argv[1:9])
root = pathlib.Path(root)
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
tx = tx_path.read_bytes() if tx_path.exists() else b""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

sources = []
for name in ("nucleus.asm", "proof.asm", "disk.asm", "policy.asm",
             "ramdisk.asm", "tasks.asm", "bdos.asm", "z180.inc"):
    sources.append((root / name).read_text())
text = "\n".join(sources)
ei_lines = re.findall(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*:)?[ \t]*ei[ \t]*(?:;.*)?$", text)
need(len(ei_lines) > 0, "no enable sites")
need((repo / "docs" / "architecture" / "ei-landing.md").is_file(), "docs/architecture/ei-landing.md missing")
need(text.count("out0 (BBR), a") >= 2, "scheduler BBR writes missing")
need("task_bbr_system" in text and "task_bbr_task" in text, "BBR sites unnamed")
rule = "The operational rule is one writer per file until an MP/M lock layer exists."
need(rule in text, "one-writer rule missing")
need("Ctrl-^" in (root / "policy.asm").read_text() or "0x1E" in text, "switch lead-in missing")

syms = {}
for line in map_path.read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
        try:
            syms[parts[0]] = int(parts[2][1:], 16)
        except ValueError:
            pass

def at(name):
    need(name in syms, f"missing {name}")
    return syms.get(name)

for name, addr in (
    ("__code_reset_head", 0),
    ("__bss_bank0_head", 0x200),
    ("__bss_bank0_tail", 0x400),
    ("__code_bank0_head", 0x400),
    ("__data_asci0_rx_head", 0xF000),
    ("__data_asci0_tx_head", 0xF100),
    ("__data_asci1_rx_head", 0xF200),
    ("__data_asci1_tx_head", 0xF300),
    ("__code_common_head", 0xF380),
    ("__data_canary_head", 0xFF5D),
    ("__code_vectors_head", 0xFFE0),
    ("__code_vectors_tail", 0x10000),
    ("__code_bdos_tail", 0xF000),
):
    got = syms.get(name)
    need(got == addr, f"{name} {got}")
need(syms.get("__code_bdos_head") == syms.get("ccp"),
     f"code_bdos {syms.get('__code_bdos_head')} ccp {syms.get('ccp')}")
cursor = syms.get("__code_bank0_tail")
for name in ("code_lib", "bss_compiler"):
    head = syms.get(f"__{name}_head")
    tail = syms.get(f"__{name}_tail")
    need(head == cursor, f"{name} head {head} cursor {cursor}")
    cursor = tail
ccp = syms.get("ccp") or 0
need(cursor is not None and cursor <= ccp - 0x800, f"packed library ends {cursor}")
need(syms.get("__code_common_tail", 0x10000) <= 0xFF5D, "code_common past the canary")

for name in ("install_ei", "kmode_ei", "task_resume_ei", "resume_iret_ei",
             "idle_ei", "flush_ei", "flush_ei1", "apply_ei", "relog_ei"):
    addr = at(name)
    if addr is not None:
        need(blob[addr] == 0xFB, f"{name} is {blob[addr]:#04x}, not ei")

for name, pat in (
    ("task_bbr_system", bytes([0x3E, 0x80, 0xED, 0x39, 0xF9, 0x31, 0xDE, 0xFF])),
    ("task_bbr_task", bytes([0x79, 0xED, 0x39, 0xF9, 0xF9])),
):
    addr = at(name)
    if addr is not None:
        got = blob[addr:addr + len(pat)]
        need(got == pat, f"{name} {got.hex()}")

need(len(blob) == 65536, f"image {len(blob)} bytes")
need(blob[0xFF5D] == 0x5A, f"kernel canary {blob[0xFF5D]:#04x}")

common = at("common_code_end")
if common is not None:
    need(common <= 0xFF5D, f"common_code_end {common:#06x} past the canary")
for name in ("disk_thread", "task_a", "task_b", "task_shell",
               "guest_task", "fat_mount", "serve_port", "relog_now",
               "drives_install", "sys_start"):
    addr = at(name)
    if addr is not None:
        need(addr < 0xF000, f"{name} {addr:#06x} is not in the bank window")
entry = at("proof_main")
if entry is not None:
    need(entry >= 0xF000, f"proof_main {entry:#06x} is not in common")
for name, addr_expect in (
    ("asci0RxBuffer", 0xF000),
    ("asci0TxBuffer", 0xF100),
    ("asci1RxBuffer", 0xF200),
    ("asci1TxBuffer", 0xF300),
):
    addr = at(name)
    if addr is not None:
        need(addr == addr_expect, f"{name} {addr:#06x}")

need("counter limit" not in err.lower(), "ticks hit the cycle counter")
need("ticks_exit=0" in err, "ticks stderr:\n" + err[-2000:])

io = {}
for line in io_text.splitlines():
    if "=" in line:
        k, v = line.split("=", 1)
        io[k] = v

def ioint(key):
    try:
        return int(io.get(key, "-1"))
    except ValueError:
        need(False, f"{key}={io.get(key)}")
        return -1

need(io.get("RLDR") == "7199", f"RLDR {io.get('RLDR')}")
need(ioint("HOST_OVRN0") == 0, f"host overrun0 {io.get('HOST_OVRN0')}")
need(ioint("HOST_OVRN1") == 0, f"host overrun1 {io.get('HOST_OVRN1')}")
need(ioint("DMODE") == 0, f"DMODE {io.get('DMODE')}")
need(ioint("DMODE_BAD") == 0, f"DMODE_BAD {io.get('DMODE_BAD')}")
need(ioint("DMA_RUNS") >= 4, f"DMA_RUNS {io.get('DMA_RUNS')}")
need(ioint("DMA_BYTES") >= 4 * 0xF000, f"DMA_BYTES {io.get('DMA_BYTES')}")
need(ioint("DISK_READS") > 0, f"DISK_READS {io.get('DISK_READS')}")
need(ioint("EVT_AWAY") == 2, f"EVT_AWAY {io.get('EVT_AWAY')}")
need(ioint("EVT_BACK") == 1, f"EVT_BACK {io.get('EVT_BACK')}")
need(ioint("SHELL") == 1, f"SHELL {io.get('SHELL')}")
need(ioint("STARTED") == 5, f"STARTED {io.get('STARTED')}")
need(ioint("G_READY") == 1, f"G_READY {io.get('G_READY')}")
need(ioint("G_COUNT") == 32, f"G_COUNT {io.get('G_COUNT')}")
need(io.get("EVTS") == "2,1,4,5", f"EVTS {io.get('EVTS')}")
away_as = ioint("SNAP_AWAY_AS")
back_as = ioint("SNAP_BACK_AS")
need(back_as - away_as >= 4, f"bank 1 advanced {away_as} -> {back_as}")
away_tx = ioint("SNAP_AWAY_TX")
back_tx = ioint("SNAP_BACK_TX")
need(0 <= away_tx <= back_tx <= len(tx), f"tx window {away_tx}..{back_tx} of {len(tx)}")
if 0 <= away_tx <= back_tx <= len(tx):
    mid = tx[away_tx:back_tx]
    need(mid.count(0x41) <= 2, f"in-flight A while away {mid.count(0x41)}")
    need(mid.count(0x42) >= 4, f"B while away {mid.count(0x42)}")
need(ioint("A_COUNT") == ioint("LAST_AS"), f"A_COUNT {io.get('A_COUNT')} LAST_AS {io.get('LAST_AS')}")
need(ioint("A_COUNT") == 64, f"A_COUNT {io.get('A_COUNT')}")
need(ioint("B_COUNT") == 16, f"B_COUNT {io.get('B_COUNT')}")
need(ioint("LAST_BS") == 16, f"LAST_BS {io.get('LAST_BS')}")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(b"PASS" in tx, "guest PASS missing from tx0")
flush_n = None
for ln in body:
    if ln.startswith("F="):
        try:
            flush_n = int(ln[2:])
        except ValueError:
            need(False, f"flush field {ln}")
need(flush_n is not None and flush_n >= 4, f"F={flush_n}")
if flush_n is not None and 0 <= back_tx <= len(tx):
    need(tx[back_tx:].count(0x41) >= flush_n, f"flushed A {tx[back_tx:].count(0x41)} F={flush_n}")

if fail:
    print("FAIL")
    for msg in fail:
        print(msg)
    sys.exit(1)
print(f"ticks={ticks}")
print(f"common_code_end={common:#06x}" if common is not None else "common_code_end=?")
print(f"away_as={away_as} back_as={back_as} flush={flush_n} A={io.get('A_COUNT')} B={io.get('B_COUNT')}")
print("ROAM_OK")
PY

# Flush-inject probe. Inject the Ctrl-^ S pair after the reattach flush
# has emitted its first byte, instead of waiting for the line to quiesce.
# The pair must still reach the classifier: ROAM> and the guest PASS
# prove it. The bank-1 counter snapshot is deliberately earlier, which
# is why the quiesced run above keeps its own strict A_COUNT=64 check.
FLUSH="$PROOF/flush"
mkdir -p "$FLUSH"
rm -f "$FLUSH/banner.txt" "$FLUSH/ticks.err" "$FLUSH/host-io.txt" \
    "$FLUSH/tx0.bin" "$FLUSH/tx1.bin" "$FLUSH/progress.txt"
set +e
MK_ROAM_FLUSH_INJECT=1 \
MK_ROAM_PROOF="$FLUSH/host-io.txt" \
MK_ROAM_FAT="$PROOF/fat16.bin" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/consoles-roam.lua" \
    -counter 400000000 "$BIN" >"$FLUSH/banner.txt" 2>"$FLUSH/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$FLUSH/ticks.err"

python3 - "$FLUSH/banner.txt" "$FLUSH/ticks.err" "$FLUSH/host-io.txt" "$FLUSH/tx0.bin" << 'PY'
import pathlib, sys
banner_path, err_path, io_path, tx_path = map(pathlib.Path, sys.argv[1:5])
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
tx = tx_path.read_bytes() if tx_path.exists() else b""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

need("ticks_exit=0" in err, "ticks stderr:\n" + err[-2000:])
need("counter limit" not in err.lower(), "ticks hit the cycle counter")
lines = [ln for ln in banner.splitlines() if ln != ""]
if not lines:
    need(False, "banner empty")
body = lines
if lines:
    try:
        int(lines[-1])
        body = lines[:-1]
    except ValueError:
        pass
io = {}
for line in io_text.splitlines():
    if "=" in line:
        k, v = line.split("=", 1)
        io[k] = v

def ioint(key):
    try:
        return int(io.get(key, "-1"))
    except ValueError:
        need(False, f"{key}={io.get(key)}")
        return -1

need(ioint("FLUSH_INJECT") == 1, f"FLUSH_INJECT {io.get('FLUSH_INJECT')}")
# The early switch truncates the flushed A run, so the strict
# A_COUNT=64 and A_COUNT==LAST_AS checks stay in the quiesced run.
need(4 <= ioint("A_COUNT") < 64, f"A_COUNT {io.get('A_COUNT')} is not an early flush snapshot")
need(ioint("SHELL") == 1, f"SHELL {io.get('SHELL')}")
need(ioint("STARTED") == 5, f"STARTED {io.get('STARTED')}")
need(ioint("G_COUNT") == 32, f"G_COUNT {io.get('G_COUNT')}")
need(io.get("EVTS") == "2,1,4,5", f"EVTS {io.get('EVTS')}")
need(b"ROAM> " in tx, "ROAM> prompt missing after flush inject")
need(b"PASS" in tx, "guest PASS missing after flush inject")
if fail:
    print("FLUSH FAIL")
    for msg in fail:
        print(msg)
    sys.exit(1)
print(f"A_COUNT={io.get('A_COUNT')} FLUSH_INJECT={io.get('FLUSH_INJECT')}")
print("ROAM_FLUSH_OK")
PY
