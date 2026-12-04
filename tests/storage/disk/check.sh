#!/bin/sh
# tests/storage/disk/check.sh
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
# Assemble the storage-disk server and run it under z88dk-ticks.
# -mz180 selects the Z180. model.lua owns memory, the RAM disk, CSI/O,
# and the ASCI0 flood. A missed card-ready byte is 0x00, so the wait
# ends on the PRT deadline rather than on a faked ready token.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/storage-disk"
PROOF="$PROOF_ROOT/storage-disk"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" \
    "$PROOF/progress.txt" "$BUILD/asm.err"

python3 "$REPO/tests/fixtures/mkfat_disk.py" "$PROOF/fat16.bin"
python3 "$REPO/tools/adapt/disk_filesystem.py" "$BUILD"
python3 "$REPO/tools/z88dk_link.py" --set disk --here "$ROOT" --build "$BUILD" --ceiling 0xF000 2>"$BUILD/asm.err"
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
MK_DISK_FILESYSTEM_PROOF="$PROOF/host-io.txt" \
MK_DISK_FILESYSTEM_FAT="$PROOF/fat16.bin" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/storage-disk.lua" \
    -counter 800000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$ROOT" "$BUILD" "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$REPO" << 'PY'
import pathlib, re, sys
bin_path, map_path, root, build, banner_path, err_path, io_path, repo = map(pathlib.Path, sys.argv[1:9])
root = pathlib.Path(root)
build = pathlib.Path(build)
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

sources = []
for name in ("nucleus.asm", "proof.asm", "disk.asm", "sdtime.asm",
             "ramdisk.asm", "client.asm", "z180.inc"):
    sources.append((root / name).read_text())
text = "\n".join(sources)
ei_lines = re.findall(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*:)?[ \t]*ei[ \t]*(?:;.*)?$", text)
need(len(ei_lines) > 0, "no enable sites")
need((repo / "docs" / "architecture" / "ei-landing.md").is_file(), "docs/architecture/ei-landing.md missing")
need("install_go" not in text, "filler install_go returned")
need(text.count("out0 (BBR), a") >= 2, "scheduler BBR writes missing")
need("task_bbr_system" in text and "task_bbr_task" in text, "BBR sites unnamed")

sdconst = (root / "sdconst.inc").read_text()
sdtime = (root / "sdtime.asm").read_text()
catalog = (repo / "docs" / "upstream" / "z88dk-additions.md").read_text()
need("SD_TICKS_4S" in sdconst and "1024" in sdconst, "sdconst 1024 missing")
need("SD_TICKS_1S" in sdconst and "256" in sdconst, "sdconst 256 missing")
need("ERR_CARD_REMOVED" in sdconst and "0x02" in sdconst, "sdconst error missing")
need("diskio-bounded-wait" in sdconst and "diskio-bounded-wait" in sdtime,
     "sdtime does not cite diskio-bounded-wait")
need("diskio-bounded-wait" in catalog, "catalog missing diskio-bounded-wait")
need(not (build / "diskio_sd.c").exists(), "patched diskio_sd.c was written")
need(not (build / "sdio.inc").exists(), "sdio.inc was generated")
need(not (build / "fatfs.inc").exists(), "fatfs.inc was generated")
need(not (build / "fatbss.inc").exists(), "fatbss.inc was generated")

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
):
    got = syms.get(name)
    need(got == addr, f"{name} {got}")
cursor = syms.get("__code_bank0_tail")
for name in ("code_lib", "code_driver", "code_clib", "code_l", "bss_compiler"):
    head = syms.get(f"__{name}_head")
    tail = syms.get(f"__{name}_tail")
    need(head == cursor, f"{name} head {head} cursor {cursor}")
    cursor = tail
need(cursor is not None and cursor <= 0xF000, f"packed library ends {cursor}")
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
for name in ("disk_thread", "client_task", "fat_mount", "wait_ready", "sector_buf"):
    addr = at(name)
    if addr is not None:
        need(addr < 0xF000, f"{name} {addr:#06x} is not in the bank window")
entry = at("entry_start")
if entry is not None:
    need(entry >= 0xF000, f"entry_start {entry:#06x} is not in common")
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
need(ioint("HOST_OVRN0") == 0, f"host overrun {io.get('HOST_OVRN0')}")
need(ioint("DMODE") == 0, f"DMODE {io.get('DMODE')}")
need(ioint("DMODE_BAD") == 0, f"DMODE_BAD {io.get('DMODE_BAD')}")
need(ioint("DMA_RUNS") == 2, f"DMA_RUNS {io.get('DMA_RUNS')}")
need(ioint("DMA_BYTES") == 2 * 0xF000, f"DMA_BYTES {io.get('DMA_BYTES')}")
need(ioint("FLOOD") > 0, f"FLOOD {io.get('FLOOD')}")
need(ioint("FLOOD") < 2000, f"FLOOD ran away {io.get('FLOOD')}")
need(ioint("RTS") == 1, f"RTS {io.get('RTS')} CNTLA0 {io.get('CNTLA0')}")
need(ioint("READ_BYTES") >= 1, f"READ_BYTES {io.get('READ_BYTES')}")
need(ioint("DISK_READS") >= 1, f"DISK_READS {io.get('DISK_READS')}")
period = 144000
expect = 1024 * period
wait = ioint("WAIT_CYCLES")
need(abs(wait - expect) <= 4 * period,
     f"WAIT_CYCLES {wait} expected {expect} +/- {4 * period}")
need(ioint("PRT_DELIVERED") >= 1022 * 3, f"PRT_DELIVERED {io.get('PRT_DELIVERED')}")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(any(ln == "PASS" for ln in body), f"banner has no PASS: {body[-6:]!r}")

merged = {}
hexline = ""
for ln in body:
    if ln.startswith("HEX="):
        hexline = ln[4:]
        continue
    for part in ln.split():
        if "=" in part:
            k, v = part.split("=", 1)
            merged[k] = v

need(merged.get("T4") == "1024", f"T4 {merged.get('T4')}")
need(merged.get("T1") == "256", f"T1 {merged.get('T1')}")

def wait_band(key):
    raw = merged.get(key)
    if raw is None or not raw.isdigit():
        need(False, f"{key} {raw}")
        return -1
    n = int(raw)
    need(1022 <= n <= 1026, f"{key} {n} outside 1022..1026")
    return n

wait_n = wait_band("WAIT")
wrap_n = wait_band("WRAP")
edge_n = wait_band("EDGE")
sec_raw = merged.get("SEC")
if edge_n >= 0 and sec_raw is not None and sec_raw.isdigit():
    need(int(sec_raw) == (edge_n >> 8), f"SEC {sec_raw} EDGE {edge_n}")
else:
    need(False, f"SEC {sec_raw}")
need(merged.get("ERR") == "02", f"ERR {merged.get('ERR')}")
need(merged.get("WR") == "0", f"WR {merged.get('WR')}")
need(merged.get("FS") == "02", f"FS {merged.get('FS')}")
need(merged.get("N") == "64", f"N {merged.get('N')}")
need(merged.get("MATCH") == "1", f"MATCH {merged.get('MATCH')}")
expect_hex = "".join(f"{(0x5A + i) & 0xFF:02X}" for i in range(64))
need(hexline == expect_hex, f"HEX {hexline[:32]}... ({len(hexline)} chars)")

if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("MINIFAT_READ_OK")
print(f"ticks={ticks}")
print(f"WAIT_CYCLES={wait} expect={expect}")
print(f"READ_BYTES={io.get('READ_BYTES')} FLOOD={io.get('FLOOD')} OVRN0={io.get('HOST_OVRN0')} RTS={io.get('RTS')}")
print(f"banner: {body[-3:]!r}")
PY

# GPT hostile vectors (Phase B). Each vector image mounts mount-only
# (MK_DISK_GPT_PROBE=1): the stage thread reports GPTRC/FS and stops,
# so a 13 miss is banner content, not a server failure. Shapes mirror
# upstream test/suites/minifat/test_minifat.c; lba2048 pins the
# real-card first-partition alignment neither suite had.
VECTORS="oob-end:0D:00 edge:0D:00 max28:0D:00 bigclus:0D:00 volend:0D:00 volend-after-bigclus:0D:00 array-err:0D:00 ee-slot2:00:01 count256:00:01 lba2048:00:01"
for spec in $VECTORS; do
    name=${spec%%:*}
    rest=${spec#*:}
    expect_rc=${rest%%:*}
    expect_fs=${rest##*:}
    img="$PROOF/gpt-$name.bin"
    vdir="$PROOF/gpt-$name"
    mkdir -p "$vdir"
    python3 "$REPO/tests/fixtures/mkfat_disk.py" --vector "$name" "$img"
    set +e
    MK_DISK_FILESYSTEM_PROOF="$vdir/host-io.txt" \
    MK_DISK_FILESYSTEM_FAT="$img" \
    MK_DISK_GPT_PROBE=1 \
        "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/storage-disk.lua" \
        -counter 800000000 "$BIN" >"$vdir/banner.txt" 2>"$vdir/ticks.err"
    vrc=$?
    set -e
    echo "ticks_exit=$vrc" >>"$vdir/ticks.err"
    python3 - "$vdir/banner.txt" "$vdir/ticks.err" "$name" "$expect_rc" "$expect_fs" << 'PY'
import pathlib, sys
banner_path, err_path, name, expect_rc, expect_fs = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
fail = []
lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        fail.append("tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
if not any(ln == "PASS" for ln in body):
    fail.append(f"banner has no PASS: {body!r}")
got = None
for ln in body:
    if "GPTRC=" in ln:
        got = ln.strip()
if got is None:
    fail.append("banner has no GPTRC line")
else:
    want = f"GPTRC={expect_rc} FS={expect_fs}"
    if got != want:
        fail.append(f"{got} != {want}")
if "counter limit" in err.lower():
    fail.append("ticks hit the cycle counter")
if "ticks_exit=0" not in err:
    fail.append("ticks stderr:\n" + err[-2000:])
if fail:
    print(f"GPT_{name} FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print(f"GPT_{name}_OK ticks={ticks} {got}")
PY
done
