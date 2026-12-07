#!/bin/sh
# tests/storage/system/check.sh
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
# Assemble the storage-system image and run the two-console proof under z88dk-ticks.
# -mz180 selects the Z180. Ticks moves the DMA bytes. The model owns
# memory, both ASCI ports, and the FAT16 RAM disk. A zero-length
# assembler diagnostic is required.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
KERNEL="$REPO/src/kernel"
CPM="$REPO/src/cpm"
DISK="$REPO/src/disk"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/system"
PROOF="$PROOF_ROOT/storage-system"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" \
    "$PROOF/tx0.bin" "$PROOF/tx1.bin" \
    "$PROOF/progress.txt" "$BUILD/asm.err" "$BUILD/size.err"

# Launch content from an arbitrary host subdirectory. The marker files
# below are packed into the letter directories by tools/mkfat_map.py;
# the proof reads them back to prove host-subdirectory sourcing.
rm -rf "$PROOF/cpm-src"
mkdir -p "$PROOF/cpm-src"/A "$PROOF/cpm-src"/B
python3 - "$PROOF/cpm-src" << 'PY'
import pathlib
src = pathlib.Path(__import__("sys").argv[1])
(src / "A" / "SRC_A.TXT").write_bytes(bytes([0x41]) * 128)
(src / "B" / "SRC_B.TXT").write_bytes(bytes([0x42]) * 128)
PY

python3 "$REPO/tests/fixtures/mkfat_system.py" "$PROOF/fat16.bin" \
    --src "$PROOF/cpm-src"
python3 "$REPO/tools/adapt/drives_consoles.py" "$BUILD"
python3 "$REPO/tools/rx_order.py" "$BUILD"
python3 "$REPO/tools/tx_nest.py" "$BUILD"
if [ -e "$BUILD/fatfs.inc" ] || [ -e "$BUILD/fatbss.inc" ] || \
   [ -e "$BUILD/sdio.inc" ] || [ -e "$BUILD/diskio_sd.c" ] || \
   [ -e "$BUILD/sdconst.inc" ]; then
    echo "adapt wrote a copied fat or sd fragment" >&2
    exit 1
fi
rm -f "$BUILD"/size.bin "$BUILD"/size_*.bin
( cd "$CPM" && z88dk-z80asm -mz180 -b -m -s -I. -I"$KERNEL" -I"$BUILD" -O"$BUILD" size.asm ) 2>"$BUILD/size.err"
if [ -s "$BUILD/size.err" ]; then
    echo "size assembler warnings or errors:" >&2
    cat "$BUILD/size.err" >&2
    exit 1
fi
python3 "$REPO/tools/bank_org.py" --profile system "$BUILD/size.map" "$BUILD/bank.inc"
printf 'defc HOST_BUILD = 1\ndefc PRODUCT = 0\n' > "$BUILD/host.inc"
python3 "$REPO/tools/z88dk_link.py" --set drives --here "$KERNEL" --build "$BUILD" \
    --stem system -I"$CPM" -I"$DISK" \
    --ceiling-file "$BUILD/bank.inc" --ceiling-minus 0x800 \
    --common-head 0xF000 --ring-base 0xC000 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi

BIN="$BUILD/system.bin"
MAP="$BUILD/system.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    exit 1
fi

set +e
MK_DRIVES_CONSOLES_PROOF="$PROOF/host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$PROOF/fat16.bin" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 800000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$REPO" "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" << 'PY'
import pathlib, re, sys
bin_path, map_path, repo, banner_path, err_path, io_path = map(pathlib.Path, sys.argv[1:7])
repo = pathlib.Path(repo)
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

sources = []
for rel in ("src/kernel/nucleus.asm", "src/kernel/system.asm", "src/disk/disk.asm",
            "src/disk/ramdisk.asm", "src/cpm/tasks.asm", "src/cpm/spawn.asm",
            "src/cpm/bdos.asm", "src/kernel/z180.inc"):
    sources.append((repo / rel).read_text())
text = "\n".join(sources)
ei_lines = re.findall(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*:)?[ \t]*ei[ \t]*(?:;.*)?$", text)
need(len(ei_lines) > 0, "no enable sites")
need((repo / "docs" / "architecture" / "ei-landing.md").is_file(), "docs/architecture/ei-landing.md missing")
need("install_go" not in text, "filler install_go returned")
need(text.count("out0 (BBR), a") >= 2, "scheduler BBR writes missing")
need("task_bbr_system" in text and "task_bbr_task" in text, "BBR sites unnamed")
rule = "The operational rule is one writer per file until an MP/M lock layer exists."
need(rule in text, "one-writer rule missing")
need("wake_tx" in text, "tx wake missing")
need("wait_tx0" in text and "wait_tx1" in text, "tx waiters missing")
need("ld de, TCB_RES" in text and "tx_pend0" in text and "tx_pend1" in text,
     "pending tx byte is not stored on the waiter")
need("call detach_chains" in text and "waiter_dead" in text and "wq_unlink" in text,
     "kill leaves a waiter linked")
need("jr z, shell_take" in text and "SHELL_FROM" in text, "second shell take is unguarded")
need("defs REAP_N, 0" in text, "reap table has no bound")
need("ld (0x0066), hl" in text and "0x45ED" in text, "system bank NMI epilogue missing")
need("IF HOST_BUILD" in text and "PORT_HOLD" in text, "host ports are not gated")
need("ld i, a" in text, "I is not restored on the entry path")
need("conout_full" in text, "tx block missing")
need("jp conout_0" not in text and "jp conout_1" not in text, "tx polling spin remains")
need("defc NEST_LIMIT         = 5" in text, "NEST_LIMIT != 5")
need("defc STACK_BYTES        = 128" in text, "STACK_BYTES != 128")
need(5 * 24 <= 128, "five nested frames do not fit the kernel stack")
asci_lines = (bin_path.parent / "asci.inc").read_text().splitlines()
rdr_ei = 0
for i, line in enumerate(asci_lines[:-1]):
    if "in0 l,(RDR" in line and asci_lines[i + 1].strip() == "ei":
        rdr_ei += 1
need(rdr_ei == 0, "receive path enables before the ring store")
tx_ei = 0
for i, line in enumerate(asci_lines[:-1]):
    if "_tx_check:" in line and asci_lines[i + 1].strip() == "ei":
        tx_ei += 1
need(tx_ei == 0, "transmit check enables inside the interrupt")
need("ccp:" in text and "_cpm_bdos_head" in text, "bdos base missing")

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
    ("__data_asci0_rx_head", 0xC000),
    ("__data_asci0_tx_head", 0xC100),
    ("__data_asci1_rx_head", 0xC200),
    ("__data_asci1_tx_head", 0xC300),
    ("__code_common_head", 0xF000),
    ("__data_canary_head", 0xFF5D),
    ("__code_vectors_head", 0xFFE0),
    ("__code_vectors_tail", 0x10000),
    ("__code_bdos_tail", 0xF000),
):
    got = syms.get(name)
    need(got == addr, f"{name} {got}")
need(syms.get("__code_bdos_head") == syms.get("ccp"),
     f"code_bdos {syms.get('__code_bdos_head')} ccp {syms.get('ccp')}")
ccp = syms.get("ccp") or 0
# BDOS entry shape vs CPM-IDE 3.0: serno +0, JP fbase +6, errors +9, fbase +17.
need(blob[ccp:ccp+6] == bytes([0x00,0x16,0x00,0x00,0x00,0x00]), f"serno {blob[ccp:ccp+6].hex()}")
need(blob[ccp+6] == 0xC3, f"JP opcode {blob[ccp+6]:#x}")
need(blob[ccp+7] | (blob[ccp+8]<<8) == ccp+17, f"JP target {blob[ccp+7]|blob[ccp+8]<<8:#x}")
for _name in ("badsctr","badslct","rodisk","rofile"):
    _addr = syms.get(_name)
    need(_addr is not None, f"missing {_name}")
need(blob[ccp+9] | (blob[ccp+10]<<8) == syms.get("badsctr"), "bad sector vector")
need(blob[ccp+11] | (blob[ccp+12]<<8) == syms.get("badslct"), "bad select vector")
need(blob[ccp+13] | (blob[ccp+14]<<8) == syms.get("rodisk"), "ro disk vector")
need(blob[ccp+15] | (blob[ccp+16]<<8) == syms.get("rofile"), "ro file vector")
cursor = syms.get("__code_bank0_tail")
for name in ("code_lib", "bss_compiler"):
    head = syms.get(f"__{name}_head")
    tail = syms.get(f"__{name}_tail")
    need(head == cursor, f"{name} head {head} cursor {cursor}")
    cursor = tail
need(cursor is not None and cursor <= ccp - 0x800, f"packed library ends {cursor}")
need(syms.get("__code_common_tail", 0x10000) <= 0xFF5D, "code_common past the canary")

for name in ("install_ei", "kmode_ei", "task_resume_ei", "resume_iret_ei", "idle_ei"):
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
for name in ("disk_thread", "task_a", "task_b", "task_c", "fat_mount", "spawn_prove"):
    addr = at(name)
    if addr is not None:
        need(addr < 0xF000, f"{name} {addr:#06x} is not in the bank window")
entry = at("proof_main")
if entry is not None:
    need(entry >= 0xF000, f"proof_main {entry:#06x} is not in common")
for name, addr_expect in (
    ("asci0RxBuffer", 0xC000),
    ("asci0TxBuffer", 0xC100),
    ("asci1RxBuffer", 0xC200),
    ("asci1TxBuffer", 0xC300),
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
need(ioint("DMA_RUNS") >= 5, f"DMA_RUNS {io.get('DMA_RUNS')}")
need(ioint("DMA_BYTES") >= 5 * 0xF000, f"DMA_BYTES {io.get('DMA_BYTES')}")
need(ioint("DISK_READS") > 0, f"DISK_READS {io.get('DISK_READS')}")
need(ioint("DISK_WRITES") > 0, f"DISK_WRITES {io.get('DISK_WRITES')}")
need(ioint("INJECTED") == 1, f"INJECTED {io.get('INJECTED')}")
need(ioint("WAIT_MASK") == 3, f"WAIT_MASK {io.get('WAIT_MASK')}")
need(ioint("MARK") == 31, f"MARK {io.get('MARK')}")
need(ioint("FLOOD") > 0, f"FLOOD {io.get('FLOOD')}")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(any(ln == "PASS" for ln in body), f"banner has no PASS: {body[-8:]!r}")

merged = {}
for ln in body:
    for part in ln.split():
        if "=" in part:
            k, v = part.split("=", 1)
            merged[k] = v

need(merged.get("SPAWN") == "FF", f"SPAWN {merged.get('SPAWN')}")
need(merged.get("FIT") == "00", f"FIT {merged.get('FIT')}")
need(merged.get("CAN") == "C3", f"CAN {merged.get('CAN')}")
need(merged.get("HELLO") == "1", f"HELLO {merged.get('HELLO')}")
need(merged.get("OTH") == "0", f"OTH {merged.get('OTH')}")
try:
    nfiles = int(merged.get("N", "-1"))
except ValueError:
    nfiles = -1
    need(False, f"N {merged.get('N')}")
need(nfiles >= 40, f"N {merged.get('N')}")
need(merged.get("COPY") == "1", f"COPY {merged.get('COPY')}")
need(merged.get("GROW") == "1", f"GROW {merged.get('GROW')}")
need(merged.get("S1") == "0001", f"S1 {merged.get('S1')}")
need(merged.get("S2") == "0001", f"S2 {merged.get('S2')}")
need(merged.get("CS") == "1", f"CS {merged.get('CS')}")
need(merged.get("SRCH") == "1", f"SRCH {merged.get('SRCH')}")
need(merged.get("BD") == "1", f"BD {merged.get('BD')}")
need(merged.get("CD") == "1", f"CD {merged.get('CD')}")
need(merged.get("BONLY") == "1", f"BONLY {merged.get('BONLY')}")
need(merged.get("PAIR") == "1", f"PAIR {merged.get('PAIR')}")
need(merged.get("OVF") == "1", f"OVF {merged.get('OVF')}")
need(merged.get("PAGE") == "1", f"PAGE {merged.get('PAGE')}")
need(merged.get("TRAP") == "1", f"TRAP {merged.get('TRAP')}")
need(merged.get("KILL") == "1", f"KILL {merged.get('KILL')}")
need(merged.get("COM") == "1", f"COM {merged.get('COM')}")
need(merged.get("SHARE") == "1", f"SHARE {merged.get('SHARE')}")
need(merged.get("DENY") == "1", f"DENY {merged.get('DENY')}")
need(merged.get("READ") == "1", f"READ {merged.get('READ')}")
need(merged.get("OTHR") == "1", f"OTHR {merged.get('OTHR')}")
need(merged.get("PRIV") == "1", f"PRIV {merged.get('PRIV')}")
need(merged.get("MISS") == "1", f"MISS {merged.get('MISS')}")
need(merged.get("USEL") == "1", f"USEL {merged.get('USEL')}")
need(merged.get("SRCA") == "1", f"SRCA {merged.get('SRCA')}")
need(merged.get("SRCB") == "1", f"SRCB {merged.get('SRCB')}")
try:
    map16 = int(merged.get("MAP16", "-1"))
except ValueError:
    map16 = -1
    need(False, f"MAP16 {merged.get('MAP16')}")
need(map16 == 16, f"MAP16 {merged.get('MAP16')}")
need(io.get("CNTLB1") == "01", f"CNTLB1 {io.get('CNTLB1')}")
# z88dk-ticks zeroes its counter when PC hits the start address.
# COM ends at jp 0, so the banner's last number is only that tail.
# MAX_CYCLES is the highest cycle count the model saw on an OUT.
mx = int(io.get("MAX_CYCLES") or "0")
need(ticks is not None and mx > ticks and mx > 100000,
     f"MAX_CYCLES {mx} ticks {ticks}")

def longest_run(buf, byte):
    best = cur = 0
    for item in buf:
        if item == byte:
            cur += 1
            best = max(best, cur)
        else:
            cur = 0
    return best

def load_tx(name):
    path = io_path.parent / name
    if not path.is_file():
        need(False, f"missing {path}")
        return b""
    return path.read_bytes()

tx0 = load_tx("tx0.bin")
tx1 = load_tx("tx1.bin")
com_bytes = bytes((0x43, 0x4F, 0x4D))
need(longest_run(tx0, 0x41) >= 1024, f"TX0 A run {longest_run(tx0, 0x41)} len {len(tx0)}")
need(longest_run(tx1, 0x41) >= 1024, f"TX1 A run {longest_run(tx1, 0x41)} len {len(tx1)}")
need(com_bytes in tx0, "TX0 missing COM")
need(com_bytes in tx1, "TX1 missing COM")

if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("INC9_OK")
print(f"ticks={ticks} MAX_CYCLES={mx}")
print(f"N={nfiles} DISK_WRITES={io.get('DISK_WRITES')} DISK_READS={io.get('DISK_READS')}")
print(f"DMA_RUNS={io.get('DMA_RUNS')} DMA_BYTES={io.get('DMA_BYTES')} FLOOD={io.get('FLOOD')}")
print(f"OVRN0={io.get('HOST_OVRN0')} OVRN1={io.get('HOST_OVRN1')} WAIT_MASK={io.get('WAIT_MASK')}")
print(f"banner: {body[-2:]!r}")
PY
