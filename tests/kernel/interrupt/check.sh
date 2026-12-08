#!/bin/sh
# tests/kernel/interrupt/check.sh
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
# Assemble the kernel-interrupt entry proof and run it under z88dk-ticks -mz180.
# The Z180 memory model is the -mz180 bank map. The Lua file is the
# PRT and ASCI devices ticks does not time.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/kernel-interrupt"
PROOF="$PROOF_ROOT/kernel-interrupt"
TICKS=z88dk-ticks

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/host-io.txt" "$BUILD/asm.err"

rm -f "$BUILD"/proof.bin "$BUILD"/proof_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -O"$BUILD" proof.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem proof --length 65536 \
    --at code_reset=0 --before code_reset=0x200 \
    --at bss_bank0=0x200 --tail bss_bank0=0x204 \
    --at code_common=0xF000 --before code_common=0xFF5C \
    --at data_canary=0xFF5D --tail data_canary=0xFF5E \
    --at code_vectors=0xFFE0 --tail code_vectors=0x10000

BIN="$BUILD/proof.bin"
MAP="$BUILD/proof.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    exit 1
fi

set +e
MK_INTERRUPT_ENTRY_PROOF="$PROOF/host-io.txt" \
    "$TICKS" -mz180 -x "$MAP" -end proof_done -int 1 -lua "$REPO/tests/models/kernel-interrupt.lua" \
    -counter 200000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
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
    rewritten = re.sub(
        r"[A-Za-z_][A-Za-z0-9_]*",
        lambda m: str(env[m.group(0)]) if m.group(0) in env else m.group(0),
        expr,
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

a_n = const("A_N")
b_n = const("B_N")
wake_n = const("WAKE_N")
stress_n = const("STRESS_TICKS")
saved_sp = const("SAVED_SP")
need(wake_n == 1000, f"WAKE_N {wake_n}")
need(stress_n >= 64, f"STRESS_TICKS {stress_n} is not a sustained run")

sources = []
for name in ("entry.asm", "proof.asm"):
    sources.append((root / name).read_text())
text = "\n".join(sources)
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
    ("__bss_bank0_head", 0x200),
    ("__bss_bank0_tail", 0x204),
    ("__code_common_head", 0xF000),
    ("__data_canary_head", 0xFF5D),
    ("__code_vectors_head", 0xFFE0),
    ("__code_vectors_tail", 0x10000),
):
    got = syms.get(name)
    need(got == addr, f"{name} {got}")
need(syms.get("__code_reset_tail", 0x10000) <= 0x200, "code_reset meets bss")
need(syms.get("__code_common_tail", 0x10000) < 0xFF5D, "code_common meets the canary")

order = ["task_entry_sp", "task_entry_flag", "tick_enable", "kmode_ei", "kmode_ei2",
         "task_resume_ei", "startup_ei"]
addrs = {n: at(n) for n in order}
if all(addrs[n] is not None for n in ("task_entry_sp", "task_entry_flag", "tick_enable")):
    need(addrs["task_entry_sp"] < addrs["task_entry_flag"] < addrs["tick_enable"],
         "flag-plus-stack order " +
         " ".join(f"{n}={addrs[n]:#06x}" for n in ("task_entry_sp", "task_entry_flag", "tick_enable")))

for name in ("tick_enable", "kmode_ei", "kmode_ei2", "task_resume_ei", "startup_ei"):
    addr = addrs.get(name)
    if addr is not None:
        need(blob[addr] == 0xFB, f"{name} is {blob[addr]:#04x}, not ei")

sp = addrs.get("task_entry_sp")
flag = addrs.get("task_entry_flag")
if sp is not None:
    need(blob[sp:sp + 3] == bytes([0x31, 0xDE, 0xFF]),
         "kernel sp " + blob[sp:sp + 3].hex())
if flag is not None:
    need(blob[flag] == 0x32, f"flag store {blob[flag]:#04x}")
if sp is not None and flag is not None:
    window = blob[sp:flag]
    need(0xFB not in window, f"ei between stack load and flag ({window.count(0xFB)})")

k_lo = at("kmode_entry")
k_hi = at("require_k_enable")
if k_lo is not None and k_hi is not None and k_hi > k_lo:
    body = blob[k_lo:k_hi]
    sites = []
    for pat in (bytes([0xED, 0x39, 0xF9]), bytes([0xED, 0x09, 0xF9])):
        start = 0
        while True:
            i = body.find(pat, start)
            if i < 0:
                break
            sites.append(k_lo + i)
            start = i + 1
    need(len(sites) == 0, "kernel-mode BBR writes " + " ".join(f"{s:#06x}" for s in sites))

e_lo = at("entry_start")
e_hi = at("entry_end")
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
        need(blob[addr:addr + len(pat)] == pat, f"{name} " + blob[addr:addr + len(pat)].hex())

tcb = at("pxCurrentTCB")
end = at("common_code_end")
done = at("proof_done")
if tcb is not None:
    need(tcb >= 0xF000, f"pxCurrentTCB {tcb:#06x} outside common")
if end is not None:
    need(end < 0xFF5D, f"common_code_end {end:#06x} meets the canary")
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
need(io.get("RLDR") == "719", f"RLDR {io.get('RLDR')}")
need(io.get("TCR") == "11", f"TCR {io.get('TCR')}")
need(io.get("STAT0") == "08" and io.get("STAT1") == "08",
     f"STAT {io.get('STAT0')} {io.get('STAT1')}")
need(io.get("HOST_OVRN0") == "0" and io.get("HOST_OVRN1") == "0",
     f"host overrun {io.get('HOST_OVRN0')} {io.get('HOST_OVRN1')}")
need(io.get("STRESS") == "1", "stress never armed")
try:
    delivered0 = int(io.get("DELIVERED0", "-1"))
    delivered1 = int(io.get("DELIVERED1", "-1"))
except ValueError:
    delivered0 = delivered1 = -1
    need(False, "delivered counts")

lines = [ln for ln in banner.splitlines() if ln != ""]
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body = lines[:-1] if ticks is not None else lines
need(len(body) == 5, f"lines: {body!r}")

def grab(pattern, label):
    if not body:
        need(False, label + " missing")
        return None
    m = re.fullmatch(pattern, body[0] if False else "")
    return m

a_re = re.compile(
    r"A PASS COUNT=([0-9A-F]{8}) SP=([0-9A-F]{4}) KMODE=([0-9A-F]{8})")
b_re = re.compile(
    r"B PASS COUNT=([0-9A-F]{8}) SP=([0-9A-F]{4}) "
    r"GAP_KMODE=([0-9A-F]{8}) GAP_TASK=([0-9A-F]{8})")
w_re = re.compile(r"WAKE PASS COUNT=([0-9A-F]{8}) SP=([0-9A-F]{4})")
c_re = re.compile(
    r"C PASS TICKS=([0-9A-F]{8}) RX0=([0-9A-F]{8}) RX1=([0-9A-F]{8}) "
    r"OVRN=([0-9A-F]{8}) NEST=([0-9A-F]{2}) "
    r"KMODE=([0-9A-F]{8})")

a = a_re.fullmatch(body[0]) if len(body) > 0 else None
b = b_re.fullmatch(body[1]) if len(body) > 1 else None
w = w_re.fullmatch(body[2]) if len(body) > 2 else None
c = c_re.fullmatch(body[3]) if len(body) > 3 else None
need(a is not None, "A line: " + (body[0] if body else ""))
need(b is not None, "B line: " + (body[1] if len(body) > 1 else ""))
need(w is not None, "WAKE line: " + (body[2] if len(body) > 2 else ""))
need(c is not None, "C line: " + (body[3] if len(body) > 3 else ""))
need(len(body) > 4 and body[4] == "PASS", "PASS line: " + (body[4] if len(body) > 4 else ""))

if a and b and w and c:
    ac, asp, ak = int(a.group(1), 16), int(a.group(2), 16), int(a.group(3), 16)
    bc, bsp, bgk, bgt = (int(b.group(1), 16), int(b.group(2), 16),
                         int(b.group(3), 16), int(b.group(4), 16))
    wc, wsp = int(w.group(1), 16), int(w.group(2), 16)
    ct, rx0, rx1, ov, nest, km = (int(c.group(i), 16) for i in range(1, 7))
    need(ac == a_n, f"A count {ac} != {a_n}")
    need(bc == b_n, f"B count {bc} != {b_n}")
    need(wc == wake_n, f"WAKE count {wc} != {wake_n}")
    need(ct == stress_n, f"stress ticks {ct} != {stress_n}")
    need(asp == saved_sp and bsp == saved_sp and wsp == saved_sp,
         f"SP A={asp:#06x} B={bsp:#06x} W={wsp:#06x} saved={saved_sp:#06x}")
    need(0xEE80 <= asp < 0xEF00, f"SP {asp:#06x} not in the task stack")
    need(ak == ac * 2, f"A kmode {ak} != {ac * 2}")
    need(bgk == bc and bgt == 0, f"gap kmode {bgk} task {bgt}")
    need(ov == 0, f"ovrn {ov}")
    need(2 <= nest <= 4, f"nest max {nest}")
    need(km >= ak + bc + wake_n, f"final kmode {km} below the planted entries")
    need(rx0 == delivered0, f"RX0 {rx0} != delivered {delivered0}")
    need(rx1 == delivered1, f"RX1 {rx1} != delivered {delivered1}")
    need(rx0 >= wake_n + stress_n, f"RX0 {rx0} below flood")
    need(rx1 >= stress_n, f"RX1 {rx1} below flood")

need(ticks is not None and ticks > 0, f"ticks {ticks}")
print(f"MEMORY_MODEL=z180")
print(f"A_N={a_n} B_N={b_n} WAKE_N={wake_n} STRESS_TICKS={stress_n}")
print(f"TICKS={ticks}")
print(f"DELIVERED0={io.get('DELIVERED0')} DELIVERED1={io.get('DELIVERED1')}")
print(f"HOST_OVRN0={io.get('HOST_OVRN0')} HOST_OVRN1={io.get('HOST_OVRN1')}")
print(f"COMMON_END={end:#06x}" if end is not None else "COMMON_END=?")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
