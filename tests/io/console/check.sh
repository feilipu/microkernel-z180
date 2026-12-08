#!/bin/sh
# tests/io/console/check.sh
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
# Assemble the io-console blocking console and run it under z88dk-ticks.
# -mz180 is the Z180 memory model. model.lua is PRT0, both ASCI ports,
# and the lost-wakeup injection ticks does not time on its own.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/io-console"
PROOF="$PROOF_ROOT/io-console"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" \
    "$PROOF/echo.bin" "$PROOF/progress.txt" "$BUILD/asm.err"

python3 "$REPO/tools/adapt/console_io.py" "$BUILD"
rm -f "$BUILD"/proof.bin "$BUILD"/proof_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -I"$BUILD" -O"$BUILD" proof.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem proof --length 65536 \
    --at code_reset=0 --before code_reset=0x300 \
    --at bss_bank0=0x300 --tail bss_bank0=0x436 \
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
MK_CONSOLE_IO_PROOF="$PROOF/host-io.txt" \
MK_CONSOLE_IO_ECHO="$PROOF/echo.bin" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/io-console.lua" \
    -counter 500000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$ROOT" "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$PROOF/echo.bin" "$REPO" << 'PY'
import pathlib, re, sys
bin_path, map_path, root, banner_path, err_path, io_path, echo_path, repo = map(pathlib.Path, sys.argv[1:9])
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
echo = echo_path.read_bytes() if echo_path.exists() else b""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

text = "\n".join((root / name).read_text() for name in ("nucleus.asm", "proof.asm", "z180.inc"))
ei_lines = re.findall(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*:)?[ \t]*ei[ \t]*(?:;.*)?$", text)
need(len(ei_lines) > 0, "no enable sites")
need((repo / "docs" / "architecture" / "ei-landing.md").is_file(), "docs/architecture/ei-landing.md missing")
need("install_go" not in text, "filler install_go returned")
need("asci0_rx_wake" in text and "asci1_rx_wake" in text, "wake flags missing")
need(text.count("out0 (BBR), a") >= 2, "scheduler BBR writes missing from source")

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
    ("__bss_bank0_head", 0x300),
    ("__bss_bank0_tail", 0x436),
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
need(syms.get("__code_common_tail", 0x10000) <= 0xFF5D, "code_common past the canary")

for name in ("startup_ei", "kmode_ei", "task_resume_ei", "resume_iret_ei"):
    addr = at(name)
    if addr is not None:
        need(blob[addr] == 0xFB, f"{name} is {blob[addr]:#04x}, not ei")

for name in ("kmode_ei", "resume_iret_ei"):
    addr = at(name)
    if addr is not None:
        need(blob[addr:addr + 3] == bytes([0xFB, 0xED, 0x4D]),
             f"{name} is not ei / reti ({blob[addr:addr + 3].hex()})")

addr = at("task_resume_ei")
if addr is not None:
    need(blob[addr:addr + 2] == bytes([0xFB, 0xC9]),
         f"task_resume_ei is not ei / ret ({blob[addr:addr + 2].hex()})")

for name, pat in (
    ("task_bbr_system", bytes([0x3E, 0x80, 0xED, 0x39, 0xF9, 0x31, 0xDE, 0xFF])),
    ("task_bbr_task", bytes([0xED, 0x09, 0xF9, 0xF9])),
):
    addr = at(name)
    if addr is not None:
        got = blob[addr:addr + len(pat)]
        need(got == pat, f"{name} {got.hex()}")

e_lo = at("entry_start")
e_hi = at("entry_code_end")
if e_lo is not None and e_hi is not None and e_hi > e_lo:
    body = blob[e_lo:e_hi]
    sites = []
    for pat in (bytes([0xED, 0x39, 0xF9]), bytes([0xED, 0x09, 0xF9])):
        start = 0
        while True:
            i = body.find(pat, start)
            if i < 0:
                break
            sites.append(e_lo + i)
            start = i + 1
    sites.sort()
    need(len(sites) == 2, f"entry BBR writes {len(sites)}: " +
         " ".join(f"{s:#06x}" for s in sites))

need(len(blob) == 65536, f"image {len(blob)} bytes")
need(blob[0xFF5D] == 0x5A, f"kernel canary {blob[0xFF5D]:#04x}")
need(bytes([0x3E, 0xF0, 0xED, 0x39, 0xFA]) in blob, "CBAR 0xF0 write missing")
need(bytes([0x3E, 0xF0, 0xED, 0x39, 0xF8]) in blob, "CBR 0xF0 write missing")

end = at("common_code_end")
if end is not None:
    need(end <= 0xFF5D, f"common_code_end {end:#06x} past the canary")
for name, addr_expect in (
    ("asci0RxBuffer", 0xF000),
    ("asci0TxBuffer", 0xF100),
    ("asci1RxBuffer", 0xF200),
    ("asci1TxBuffer", 0xF300),
):
    addr = at(name)
    if addr is not None:
        need(addr == addr_expect, f"{name} {addr:#06x}")
for name in ("asci0_rx_wake", "asci1_rx_wake", "pxCurrentTCB", "in_kernel"):
    addr = at(name)
    if addr is not None:
        need(0xF000 <= addr < 0xFF5D, f"{name} {addr:#06x} outside common")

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
need(io.get("TCR") == "11", f"TCR {io.get('TCR')}")
need(io.get("CNTLB0") == "01", f"CNTLB0 {io.get('CNTLB0')}")
need(io.get("CNTLB1") == "01", f"CNTLB1 {io.get('CNTLB1')}")
need(io.get("CNTLA0") == "65" and io.get("CNTLA1") == "65",
     f"CNTLA {io.get('CNTLA0')} {io.get('CNTLA1')}")
stat0 = int(io.get("STAT0", "0"), 16)
stat1 = int(io.get("STAT1", "0"), 16)
need(stat0 & 0x08 and stat1 & 0x08, f"STAT {io.get('STAT0')} {io.get('STAT1')}")
need(ioint("HOST_OVRN0") == 0 and ioint("HOST_OVRN1") == 0,
     f"host overrun {io.get('HOST_OVRN0')} {io.get('HOST_OVRN1')}")
need(ioint("LATE_WIN") == 0, f"LATE_WIN {io.get('LATE_WIN')}")
need(ioint("WIN") == 1000, f"WIN {io.get('WIN')}")
need(ioint("TYPED") == 18, f"TYPED {io.get('TYPED')}")
need(ioint("FLOOD") == 64, f"FLOOD {io.get('FLOOD')}")
lat = ioint("LAT")
tick_t = 144000
need(0 < lat < tick_t, f"LAT {lat}")
need(ioint("LAT_N") >= 18, f"LAT_N {io.get('LAT_N')}")
need(ioint("ECHO") == 1082, f"host ECHO {io.get('ECHO')}")

expect = bytes((i & 255) for i in range(1000))
expect += b"Hello from ASCI0.\n"
expect += bytes(i & 255 for i in range(64))
need(echo == expect, f"echo {len(echo)} bytes, mismatch")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(len(body) >= 3 and body[-1] == "PASS", f"banner tail {body[-3:]!r}")

def kv(line):
    out = {}
    for part in line.split():
        if "=" in part:
            k, v = part.split("=", 1)
            out[k] = v
    return out

rows = [kv(ln) for ln in body[:-1]]
merged = {}
for row in rows:
    merged.update(row)

def hx(key):
    raw = merged.get(key, "")
    need(re.fullmatch(r"[0-9A-F]+", raw) is not None, f"{key}={raw}")
    try:
        return int(raw, 16)
    except ValueError:
        return -1

if merged:
    need(hx("WAKE") == 1000, f"WAKE {merged.get('WAKE')}")
    need(hx("SPIN") == 0, f"SPIN {merged.get('SPIN')}")
    need(hx("YIELD") >= 32, f"YIELD {merged.get('YIELD')}")
    need(hx("OTHER") > 0, f"OTHER {merged.get('OTHER')}")
    need(hx("OV0") == 0 and hx("OV1") == 0, f"OV {merged.get('OV0')} {merged.get('OV1')}")
    blat = hx("LAT")
    need(blat == lat and 0 < blat < tick_t, f"banner LAT {merged.get('LAT')} model {lat}")
    need(hx("SLEPT") >= 18, f"SLEPT {merged.get('SLEPT')}")
    need(hx("ECHO") == 1082, f"ECHO {merged.get('ECHO')}")

need(ticks is not None and ticks > 0, f"ticks {ticks}")
print("MEMORY_MODEL=z180")
print(f"TICKS={ticks}")
print(f"LAT={io.get('LAT')} LAT_N={io.get('LAT_N')} WORST_OFF={io.get('WORST_OFF')}")
print(f"WIN={io.get('WIN')} LATE_WIN={io.get('LATE_WIN')} TYPED={io.get('TYPED')} FLOOD={io.get('FLOOD')}")
print(f"HOST_OVRN0={io.get('HOST_OVRN0')} HOST_OVRN1={io.get('HOST_OVRN1')}")
print(f"ECHO_BYTES={len(echo)} DELIVERED0={io.get('DELIVERED0')} DELIVERED1={io.get('DELIVERED1')}")
print(f"COMMON_END={end:#06x}" if end is not None else "COMMON_END=?")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
