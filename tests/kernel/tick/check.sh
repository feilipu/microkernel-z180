#!/bin/sh
# tests/kernel/tick/check.sh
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
# Assemble the kernel-tick proof and run it under z88dk-ticks -mz180.
# The Z180 memory model is the -mz180 bank map. The Lua file is the
# PRT and both ASCI ports ticks does not time.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/kernel-tick"
PROOF="$PROOF_ROOT/kernel-tick"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$PROOF/progress.txt" "$BUILD/asm.err"

rm -f "$BUILD"/proof.bin "$BUILD"/proof_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -O"$BUILD" proof.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem proof --length 65536 \
    --at code_reset=0 --before code_reset=0x300 \
    --at bss_bank0=0x300 --tail bss_bank0=0x430 \
    --at code_common=0xF000 --before code_common=0xFF5D \
    --at data_canary=0xFF5D --tail data_canary=0xFF5E \
    --at code_vectors=0xFFE0 --tail code_vectors=0x10000

BIN="$BUILD/proof.bin"
MAP="$BUILD/proof.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    exit 1
fi

set +e
MK_TICK_SCHEDULER_PROOF="$PROOF/host-io.txt" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 128 -lua "$REPO/tests/models/kernel-tick.lua" \
    -counter 40000000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$ROOT" "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$REPO" << 'PY'
import ast, pathlib, re, sys
bin_path, map_path, root, banner_path, err_path, io_path, repo = map(pathlib.Path, sys.argv[1:8])
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
io_text = io_path.read_text(errors="replace") if io_path.exists() else ""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

inc = (root / "z180.inc").read_text()
env = {}

def eval_expr(expr):
    rewritten = expr.replace("/", "//")
    rewritten = re.sub(
        r"[A-Za-z_][A-Za-z0-9_]*",
        lambda m: str(env[m.group(0)]) if m.group(0) in env else m.group(0),
        rewritten,
    )
    tree = ast.parse(rewritten, mode="eval")
    allowed = (ast.Expression, ast.BinOp, ast.UnaryOp, ast.Constant,
               ast.Add, ast.Sub, ast.BitOr, ast.BitAnd, ast.Mult,
               ast.FloorDiv, ast.Div, ast.Mod, ast.USub, ast.Load)
    if not all(isinstance(node, allowed) for node in ast.walk(tree)):
        raise ValueError(expr)
    return int(eval(compile(tree, "<defc>", "eval")))

for match in re.finditer(r"^defc\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*([^;\n]+)", inc, re.M):
    try:
        env[match.group(1)] = eval_expr(match.group(2).strip())
    except (ValueError, KeyError, SyntaxError, TypeError, NameError):
        pass

def const(name):
    need(name in env, f"{name} missing")
    return env.get(name, 0)

char_t = const("CHAR_T")
proof_ticks = const("PROOF_TICKS")
ready_lists = const("READY_LISTS")
need(char_t == 3520, f"CHAR_T {char_t}")
need(proof_ticks == 153600, f"PROOF_TICKS {proof_ticks} is not ten minutes at 256 Hz")
need(ready_lists == 4, f"READY_LISTS {ready_lists}")
need(const("PRT_RELOAD") == 7199, "reload is not 7199")

sources = []
for name in ("tick.asm", "proof.asm", "z180.inc"):
    sources.append((root / name).read_text())
text = "\n".join(sources)
need("Pre-authorized fallback" in text, "fallback is not documented")
need("FALLBACK=unused" in text, "banner does not say the fallback is unused")
ei_lines = re.findall(r"(?m)^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*:)?[ \t]*ei[ \t]*(?:;.*)?$", text)
need(len(ei_lines) > 0, "no enable sites")
need((repo / "docs" / "architecture" / "ei-landing.md").is_file(), "docs/architecture/ei-landing.md missing")
need("install_go" not in text, "filler install_go returned")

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
    ("__bss_bank0_tail", 0x430),
    ("__code_common_head", 0xF000),
    ("__data_canary_head", 0xFF5D),
    ("__code_vectors_head", 0xFFE0),
    ("__code_vectors_tail", 0x10000),
):
    got = syms.get(name)
    need(got == addr, f"{name} {got}")
need(syms.get("__code_reset_tail", 0x10000) <= 0x300, "code_reset meets bss")
need(syms.get("__code_common_tail", 0x10000) <= 0xFF5D, "code_common past the canary")

order = ["tick_clear", "tick_sp", "tick_flag", "tick_ei"]
addrs = {n: at(n) for n in order}
if all(addrs[n] is not None for n in order):
    need(addrs["tick_clear"] < addrs["tick_sp"] < addrs["tick_flag"] < addrs["tick_ei"],
         "prologue order " +
         " ".join(f"{n}={addrs[n]:#06x}" for n in order))

for name in ("tick_ei", "kmode_ei", "task_resume_ei", "startup_ei"):
    addr = at(name)
    if addr is not None:
        need(blob[addr] == 0xFB, f"{name} is {blob[addr]:#04x}, not ei")

for name in ("kmode_ei", "task_resume_ei"):
    addr = at(name)
    if addr is not None:
        need(blob[addr:addr + 3] == bytes([0xFB, 0xED, 0x4D]),
             f"{name} is not ei / reti ({blob[addr:addr + 3].hex()})")

sp = addrs.get("tick_sp")
flag = addrs.get("tick_flag")
if sp is not None:
    need(blob[sp:sp + 3] == bytes([0x31, 0xDE, 0xFF]),
         "kernel sp " + blob[sp:sp + 3].hex())
if flag is not None:
    need(blob[flag] == 0x32, f"flag store {blob[flag]:#04x}")
if sp is not None and flag is not None:
    window = blob[sp:flag]
    need(0xFB not in window, f"ei between stack load and flag ({window.count(0xFB)})")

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

for name, pat in (
    ("task_bbr_system", bytes([0x3E, 0x80, 0xED, 0x39, 0xF9])),
    ("task_bbr_task", bytes([0xED, 0x09, 0xF9, 0xF9])),
):
    addr = at(name)
    if addr is not None:
        got = blob[addr:addr + len(pat)]
        need(got == pat, f"{name} {got.hex()}")

tcb = at("pxCurrentTCB")
end = at("common_code_end")
done = at("proof_done")
if tcb is not None:
    need(tcb >= 0xF000, f"pxCurrentTCB {tcb:#06x} outside common")
if end is not None:
    need(end <= 0xFF5D, f"common_code_end {end:#06x} past the canary")
need(len(blob) == 65536, f"image {len(blob)} bytes")
need(blob[0xFF5D] == 0x5A, f"kernel canary {blob[0xFF5D]:#04x}")
need(bytes([0x3E, 0xF0, 0xED, 0x39, 0xFA]) in blob, "CBAR 0xF0 write missing")
need(bytes([0x3E, 0xF0, 0xED, 0x39, 0xF8]) in blob, "CBR 0xF0 write missing")
need(done is not None, "proof_done missing")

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
need(io.get("STAT0") == "08" and io.get("STAT1") == "08",
     f"STAT {io.get('STAT0')} {io.get('STAT1')}")
need(io.get("CNTLA0") == "65" and io.get("CNTLA1") == "65",
     f"CNTLA {io.get('CNTLA0')} {io.get('CNTLA1')}")
need(io.get("CNTLB0") == "01" and io.get("CNTLB1") == "01",
     f"CNTLB {io.get('CNTLB0')} {io.get('CNTLB1')}")
need(io.get("ARMED") == "1", "flood never armed")
host0 = ioint("HOST_OVRN0")
host1 = ioint("HOST_OVRN1")
need(host0 == 0 and host1 == 0, f"host overrun {host0} {host1}")
delivered0 = ioint("DELIVERED0")
delivered1 = ioint("DELIVERED1")
sent0 = ioint("SENT0")
sent1 = ioint("SENT1")
fifo0 = ioint("FIFO0")
fifo1 = ioint("FIFO1")
edges = ioint("PRT_EDGES")
delivered_prt = ioint("PRT_DELIVERED")
worst = ioint("WORST_OFF")
need(0 <= fifo0 <= 4 and 0 <= fifo1 <= 4, f"fifo {fifo0} {fifo1}")
need(sent0 == delivered0 + fifo0 + host0, f"ch0 sent {sent0} delivered {delivered0} fifo {fifo0}")
need(sent1 == delivered1 + fifo1 + host1, f"ch1 sent {sent1} delivered {delivered1} fifo {fifo1}")
need(abs(delivered0 - delivered1) <= 2, f"channel skew {delivered0} {delivered1}")
need(worst > 0 and worst < char_t, f"WORST_OFF {worst}")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(len(body) == 6, f"lines: {body!r}")

def kv(line):
    out = {}
    for part in line.split():
        if "=" in part:
            k, v = part.split("=", 1)
            out[k] = v
    return out

rows = [kv(ln) for ln in body[:5]] if len(body) >= 5 else []
need(len(body) > 5 and body[5] == "PASS", "PASS line: " + (body[5] if len(body) > 5 else ""))

def hx(row, key):
    raw = row.get(key, "")
    need(re.fullmatch(r"[0-9A-F]+", raw) is not None, f"{key}={raw}")
    try:
        return int(raw, 16)
    except ValueError:
        return -1

if len(rows) == 5:
    c0 = hx(rows[0], "C0")
    c1 = hx(rows[0], "C1")
    idle = hx(rows[0], "IDLE")
    rx0 = hx(rows[1], "RX0")
    rx1 = hx(rows[1], "RX1")
    ov0 = hx(rows[1], "OV0")
    ov1 = hx(rows[1], "OV1")
    nticks = hx(rows[2], "TICKS")
    runa = hx(rows[2], "RUNA")
    runb = hx(rows[2], "RUNB")
    kmode = hx(rows[2], "KMODE")
    nest = hx(rows[2], "NEST")
    lists = rows[2].get("LISTS", "")
    off = hx(rows[2], "OFF")
    nprt = hx(rows[3], "NPRT")
    spur = hx(rows[3], "SPUR")
    need(rows[4].get("FALLBACK") == "unused", f"FALLBACK {rows[4].get('FALLBACK')}")
    need(c0 > 0 and c1 > 0, f"counters {c0} {c1}")
    need(idle == 0, f"idle {idle}")
    need(ov0 == 0 and ov1 == 0, f"program ovrn {ov0} {ov1}")
    need(nticks == proof_ticks, f"TICKS {nticks} != {proof_ticks}")
    half = proof_ticks // 2
    need(runa == half and runb == half, f"runs {runa} {runb} half {half}")
    need(runa + runb + idle == nticks, f"run sum {runa}+{runb}+{idle} != {nticks}")
    need(kmode > 0, f"kmode {kmode}")
    need(nest >= 1, f"nest {nest}")
    need(lists == "04", f"LISTS {lists}")
    need(off == worst and 0 < off < char_t, f"OFF {off} model {worst}")
    need(nprt == 0, f"nested prt {nprt}")
    need(spur == 0, f"spur {spur}")
    need(rx0 == delivered0 and rx1 == delivered1, f"RX {rx0} {rx1} delivered {delivered0} {delivered1}")
    need(rx0 > proof_ticks * 40 and rx1 > proof_ticks * 40, f"RX short {rx0} {rx1}")
    need(edges == proof_ticks and delivered_prt == proof_ticks,
         f"PRT edges {edges} delivered {delivered_prt}")

need(ticks is not None and ticks > 0, f"ticks {ticks}")
print("MEMORY_MODEL=z180")
print(f"PROOF_TICKS={proof_ticks} CHAR_T={char_t} READY_LISTS={ready_lists}")
print(f"TICKS={ticks}")
print(f"DELIVERED0={io.get('DELIVERED0')} DELIVERED1={io.get('DELIVERED1')}")
print(f"HOST_OVRN0={io.get('HOST_OVRN0')} HOST_OVRN1={io.get('HOST_OVRN1')}")
print(f"WORST_OFF={io.get('WORST_OFF')} WORST_MARK={io.get('WORST_MARK')} WORST_ACCEPT={io.get('WORST_ACCEPT')}")
print(f"PRT_EDGES={io.get('PRT_EDGES')} PRT_DELIVERED={io.get('PRT_DELIVERED')}")
print(f"COMMON_END={end:#06x}" if end is not None else "COMMON_END=?")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
