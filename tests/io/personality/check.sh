#!/bin/sh
# tests/io/personality/check.sh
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
# Assemble the io-personality CP/M console and run it under z88dk-ticks.
# -mz180 selects the Z180. Ticks moves the DMA bytes. The model counts
# the programmed length and owns the UART flood.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/io-personality"
PROOF="$PROOF_ROOT/io-personality"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" \
    "$PROOF/echo.bin" "$PROOF/progress.txt" "$BUILD/asm.err" \
    "$BUILD/size.err"

python3 "$REPO/tools/adapt/cpm_personality.py" "$BUILD"
# A strike between the data register read and the ring store reverses a
# burst. A strike after the transmit check stacks a kernel frame per
# byte. The fourth entry hits NEST_LIMIT. The epilogue still enables.
python3 "$REPO/tools/rx_order.py" "$BUILD"
python3 "$REPO/tools/tx_nest.py" "$BUILD"
rm -f "$BUILD"/size.bin "$BUILD"/size_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -I"$BUILD" -O"$BUILD" size.asm ) 2>"$BUILD/size.err"
if [ -s "$BUILD/size.err" ]; then
    echo "stub assembler warnings or errors:" >&2
    cat "$BUILD/size.err" >&2
    exit 1
fi
python3 "$REPO/tools/bank_org.py" --profile cpm "$BUILD/size.map" "$BUILD/bank.inc"
rm -f "$BUILD"/proof.bin "$BUILD"/proof_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -I"$BUILD" -O"$BUILD" proof.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
CCP=$(sed -n 's/^defc CCP_ORG = //p' "$BUILD/bank.inc")
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem proof --length 65536 \
    --at code_reset=0 --before code_reset=0x100 \
    --at code_user=0x100 --tail code_user=0x101 \
    --at data_user=0x200 --before data_user=0x300 \
    --at code_task=0x300 --before code_task="$CCP" \
    --at code_bdos="$CCP" --tail code_bdos=0xF000 \
    --at data_asci0_rx=0xF000 --tail data_asci0_rx=0xF100 \
    --at data_asci0_tx=0xF100 --tail data_asci0_tx=0xF180 \
    --at data_asci1_rx=0xF200 --tail data_asci1_rx=0xF300 \
    --at data_asci1_tx=0xF300 --tail data_asci1_tx=0xF380 \
    --at code_common=0xF380 --before code_common=0xFF5D \
    --at data_canary=0xFF5D --tail data_canary=0xFF5E \
    --at code_vectors=0xFFE0 --tail code_vectors=0x10000

BIN="$BUILD/proof.bin"
MAP="$BUILD/proof.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    exit 1
fi

set +e
MK_CPM_PERSONALITY_PROOF="$PROOF/host-io.txt" \
MK_CPM_PERSONALITY_ECHO="$PROOF/echo.bin" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/io-personality.lua" \
    -counter 80000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$ROOT" "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$PROOF/echo.bin" "$REPO" << 'PY'
import pathlib, re, sys
bin_path, map_path, root, banner_path, err_path, io_path, echo_path, repo = map(pathlib.Path, sys.argv[1:9])
root = pathlib.Path(root)
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
echo = echo_path.read_bytes() if echo_path.exists() else b""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

text = "\n".join((root / name).read_text() for name in (
    "nucleus.asm", "proof.asm", "z180.inc", "wboot.asm", "bdos.asm"))
ei_lines = re.findall(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*:)?[ \t]*ei[ \t]*(?:;.*)?$", text)
need(len(ei_lines) > 0, "no enable sites")
need((repo / "docs" / "architecture" / "ei-landing.md").is_file(), "docs/architecture/ei-landing.md missing")
need("install_go" not in text, "filler install_go returned")
need("asci0_rx_wake" in text and "asci1_rx_wake" in text, "wake flags missing")
need(text.count("out0 (BBR), a") >= 2, "scheduler BBR writes missing from source")
need("out0 (DMODE), a" in text, "cycle-steal DMODE write missing")
need("DMODE_MMOD" not in text, "burst mode constant is referenced")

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
    ("__code_user_head", 0x100),
    ("__code_user_tail", 0x101),
    ("__data_user_head", 0x200),
    ("__code_task_head", 0x300),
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
need(syms.get("__code_task_tail", 0x10000) <= syms.get("__code_bdos_head", 0),
     "code_task meets the stub")
need(syms.get("__data_user_tail", 0x10000) <= 0x300, "data_user meets the task")

for name in ("startup_ei", "install_ei", "kmode_ei", "task_resume_ei", "resume_iret_ei", "wboot_ei"):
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

need(b"\xAF\xED\x39\xF1" in blob, "xor a / out0 (DMODE), a missing")
need(b"\x3E\x02\xED\x39\xF1" not in blob, "burst DMODE immediate present")

need(len(blob) == 65536, f"image {len(blob)} bytes")
need(blob[0xFF5D] == 0x5A, f"kernel canary {blob[0xFF5D]:#04x}")

end = at("bdos_block_end")
fcb = at("bdos_fcb")
ccp = at("ccp")
if end is not None and fcb is not None:
    need(end == 0xF000, f"bdos_block_end {end:#06x}")
    need(end - fcb == 611, f"block {None if end is None or fcb is None else end - fcb} bytes")
if ccp is not None:
    need(blob[ccp] == 0xC3, f"ccp byte {blob[ccp]:#04x}")
common = at("common_code_end")
if common is not None:
    need(common <= 0xFF5D, f"common_code_end {common:#06x} past the canary")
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
need("ticks_exit=0" in err, "ticks stderr:\n" + err)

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
need(io.get("CNTLB0") == "01", f"CNTLB0 {io.get('CNTLB0')}")
need(io.get("CNTLB1") == "01", f"CNTLB1 {io.get('CNTLB1')}")
need(ioint("HOST_OVRN0") == 0 and ioint("HOST_OVRN1") == 0,
     f"host overrun {io.get('HOST_OVRN0')} {io.get('HOST_OVRN1')}")
need(ioint("DMODE") == 0, f"DMODE {io.get('DMODE')}")
need(ioint("DMODE_BAD") == 0, f"DMODE_BAD {io.get('DMODE_BAD')}")
need(ioint("DMA_RUNS") >= 3, f"DMA_RUNS {io.get('DMA_RUNS')}")
need(ioint("LINE") == 3, f"LINE {io.get('LINE')}")
need(ioint("FLOOD") >= 4, f"FLOOD {io.get('FLOOD')}")
if ccp is not None:
    expect_bytes = 2 * (0xF000 - 0x0100) + (0xF000 - ccp)
    need(ioint("DMA_BYTES") == expect_bytes,
         f"DMA_BYTES {io.get('DMA_BYTES')} expected {expect_bytes}")

expect_echo = b" " * 8 + b"OKZ" + bytes([0x09]) + b"Hi\rQP"
need(echo == expect_echo, f"echo {echo!r}")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(len(body) >= 2 and body[-1] == "PASS", f"banner tail {body[-4:]!r}")

merged = {}
for ln in body:
    for part in ln.split():
        if "=" in part:
            k, v = part.split("=", 1)
            merged[k] = v

def hx(key):
    raw = merged.get(key, "")
    need(re.fullmatch(r"[0-9A-Fa-f]+", raw) is not None, f"{key}={raw}")
    try:
        return int(raw, 16)
    except ValueError:
        return -1

need(hx("DRV") == 0x02 and hx("USR") == 0x03 and hx("DMA") == 0x1111,
     f"task A initial {merged.get('DRV')} {merged.get('USR')} {merged.get('DMA')}")
need(hx("DRV2") == 0x02 and hx("USR2") == 0x03 and hx("DMA2") == 0x1111,
     f"task A after peer {merged.get('DRV2')} {merged.get('USR2')} {merged.get('DMA2')}")
need(hx("STK") == 1, f"STK {merged.get('STK')}")
need(hx("VER") == 0x0022, f"VER {merged.get('VER')}")
need(hx("N") == 2 and hx("C0") == ord("H") and hx("C1") == ord("i"),
     f"line {merged.get('N')} {merged.get('C0')} {merged.get('C1')}")
need(hx("DSK") == 0xFF and hx("F14") == 0xFF, f"disk {merged.get('DSK')} {merged.get('F14')}")
need(hx("F11") == 0x00 and hx("F1F") == 0xFF, f"status {merged.get('F11')} {merged.get('F1F')}")
need(hx("F6") == 0x00 and hx("F1") == ord("Q"), f"fn6/1 {merged.get('F6')} {merged.get('F1')}")
need(hx("WFCB") == 0 and hx("WDMA") == 0x0080 and hx("WDRV") == 0 and hx("WCCP") == 0xC3,
     f"warm {merged.get('WFCB')} {merged.get('WDMA')} {merged.get('WDRV')} {merged.get('WCCP')}")
need(hx("WGAP") >= 1, f"WGAP {merged.get('WGAP')}")
need(hx("OVF") == 1, f"OVF {merged.get('OVF')}")
need(hx("RST") == 7, f"RST {merged.get('RST')}")
need(hx("NMI") == 1, f"NMI {merged.get('NMI')}")
need(hx("TRAP") == 1, f"TRAP {merged.get('TRAP')}")
need(hx("BIOS") == 1, f"BIOS {merged.get('BIOS')}")
wboot_addr = syms.get("wboot")
need(wboot_addr is not None and blob[wboot_addr] == 0xF3,
     f"wboot {wboot_addr} does not begin with di")
need(ioint("WBOOT_ARMED") == 1, f"WBOOT_ARMED {io.get('WBOOT_ARMED')}")
need(hx("BDRV") == 5 and hx("BUSR") == 7 and hx("BDMA") == 0x2222 and hx("BMAG") == 0x5A,
     f"peer record {merged.get('BDRV')} {merged.get('BUSR')} {merged.get('BDMA')} {merged.get('BMAG')}")
need(hx("BBLK") == 5 and hx("BUSRB") == 7 and hx("BDMAB") == 0x2222,
     f"peer block {merged.get('BBLK')} {merged.get('BUSRB')} {merged.get('BDMAB')}")
if ccp is not None:
    need(hx("CCP") == ccp, f"banner CCP {merged.get('CCP')} map {ccp:#06x}")
    need(hx("SP") == ccp, f"SP {merged.get('SP')} ccp {ccp:#06x}")
if fcb is not None:
    need(hx("FCB") == fcb and fcb == 0xF000 - 611, f"FCB {merged.get('FCB')}")
need(hx("END") == 0xF000, f"END {merged.get('END')}")

need(ticks is not None and ticks > 0, f"ticks {ticks}")
print(f"TICKS={ticks}")
print(f"DMA_RUNS={io.get('DMA_RUNS')} DMA_BYTES={io.get('DMA_BYTES')} DMODE={io.get('DMODE')}")
print(f"FLOOD={io.get('FLOOD')} LINE={io.get('LINE')} HOST_OVRN0={io.get('HOST_OVRN0')} HOST_OVRN1={io.get('HOST_OVRN1')}")
print(f"ECHO_BYTES={len(echo)}")
if end is not None and fcb is not None and ccp is not None:
    print(f"CCP={ccp:#06x} FCB={fcb:#06x} BLOCK_END={end:#06x} BLOCK={end - fcb}")
if common is not None:
    print(f"COMMON_END={common:#06x}")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
