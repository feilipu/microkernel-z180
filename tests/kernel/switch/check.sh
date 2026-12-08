#!/bin/sh
# tests/kernel/switch/check.sh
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
# Assemble the kernel-switch proof, run a minute of yields under
# z88dk-ticks, and check the register image, the tail plant, and the canary.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$HERE/image"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/kernel-switch"
PROOF="$PROOF_ROOT/kernel-switch"
TICKS=z88dk-ticks
MINUTE=2211840000

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$BUILD/asm.err"

# Source path stays relative so -O does not mirror an absolute prefix.
rm -f "$BUILD"/proof.bin "$BUILD"/proof_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -O"$BUILD" proof.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem proof --length 65536 \
    --at code_reset=0 --before code_reset=0x200 \
    --at bss_bank0=0x200 --tail bss_bank0=0x208 \
    --at code_common=0xF000 --before code_common=0xFBFF \
    --at code_vec_a=0xFC00 --tail code_vec_a=0xFC02 \
    --at code_vec_b=0xFD00 --tail code_vec_b=0xFD02 \
    --at data_canary=0xFF5D --tail data_canary=0xFF5E \
    --at code_vectors=0xFFE0 --tail code_vectors=0x10000

BIN="$BUILD/proof.bin"
MAP="$BUILD/proof.map"
if [ ! -f "$BIN" ]; then
    echo "missing $BIN" >&2
    exit 1
fi

set +e
"$TICKS" -mz180 -x "$MAP" -end proof_done -int 1 -lua "$REPO/tests/models/kernel-switch.lua" \
    -counter 4000000000 "$BIN" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BIN" "$MAP" "$ROOT/proof.asm" "$PROOF/banner.txt" "$PROOF/ticks.err" "$MINUTE" << 'PY'
import pathlib, re, sys
bin_path, map_path, src_path, banner_path, err_path = map(pathlib.Path, sys.argv[1:6])
minute = int(sys.argv[6])
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

text = src_path.read_text()
m = re.search(r"^defc CHECKS_EACH = (\d+)", text, re.M)
need(m is not None, "CHECKS_EACH missing")
checks = int(m.group(1)) if m else 0

syms = {}
for line in map_path.read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
        try:
            syms[parts[0]] = int(parts[2][1:], 16)
        except ValueError:
            pass

def at(name):
    return syms.get(name)

for name, addr in (
    ("__code_reset_head", 0),
    ("__bss_bank0_head", 0x200),
    ("__bss_bank0_tail", 0x208),
    ("__code_common_head", 0xF000),
    ("__code_vec_a_head", 0xFC00),
    ("__code_vec_b_head", 0xFD00),
    ("__data_canary_head", 0xFF5D),
    ("__code_vectors_head", 0xFFE0),
    ("__code_vectors_tail", 0x10000),
):
    need(syms.get(name) == addr, f"{name} {syms.get(name):#x}" if syms.get(name) is not None else f"{name} missing")
need(syms.get("__code_reset_tail", 0x10000) <= 0x200, "code_reset meets bss")
need(syms.get("__code_common_tail", 0x10000) < 0xFC00, "code_common meets vec_a")

need(len(blob) == 65536, f"image {len(blob)} bytes")
for name in ("yield", "yield_bbr_system", "yield_kernel_sp", "yield_flag_set",
             "yield_bbr_task", "yield_tail_ei", "yield_ret", "pxCurrentTCB",
             "common_code_end", "kernel_mode_isr", "proof_done", "goal_each"):
    need(name in syms, f"missing {name}")

order_names = ["yield", "yield_bbr_system", "yield_kernel_sp", "yield_flag_set",
               "yield_tail_ei", "yield_ret"]
order_ok = all(n in syms for n in order_names)
if order_ok:
    vals = [syms[n] for n in order_names]
    need(vals == sorted(vals) and len(set(vals)) == len(vals),
         "label order " + " ".join(f"{n}={syms[n]:#06x}" for n in order_names))

y = at("yield")
sys_bbr = at("yield_bbr_system")
task_bbr = at("yield_bbr_task")
ksp = at("yield_kernel_sp")
flag = at("yield_flag_set")
ei = at("yield_tail_ei")
ret = at("yield_ret")
end = at("common_code_end")
tcb = at("pxCurrentTCB")
goal = at("goal_each")

if y is not None:
    need(y >= 0xF000, f"yield {y:#06x} is outside common")
if tcb is not None:
    need(tcb >= 0xF000, f"pxCurrentTCB {tcb:#06x} is outside common")
if end is not None:
    need(end < 0xFC00, f"common_code_end {end:#06x} meets the vector pages")
if sys_bbr is not None:
    need(blob[sys_bbr:sys_bbr + 5] == bytes([0x3E, 0x80, 0xED, 0x39, 0xF9]),
         "system BBR site " + blob[sys_bbr:sys_bbr + 5].hex())
if task_bbr is not None:
    need(blob[task_bbr:task_bbr + 4] == bytes([0xED, 0x09, 0xF9, 0xF9]),
         "task BBR site " + blob[task_bbr:task_bbr + 4].hex())
if ksp is not None:
    need(blob[ksp:ksp + 3] == bytes([0x31, 0xDE, 0xFF]),
         "kernel sp " + blob[ksp:ksp + 3].hex())
if flag is not None:
    need(blob[flag] == 0x32, f"flag store {blob[flag]:#04x}")
if ei is not None:
    need(blob[ei] == 0xFB, f"tail ei {blob[ei]:#04x}")
if ret is not None:
    need(blob[ret] == 0xC9, f"yield ending {blob[ret]:#04x}")
if y is not None and ei is not None:
    window = blob[y:ei]
    need(0xFB not in window, f"ei before the tail ({window.count(0xFB)})")
if y is not None and ret is not None:
    body = blob[y:ret]
    sites = []
    for pat in (bytes([0xED, 0x39, 0xF9]), bytes([0xED, 0x09, 0xF9])):
        start = 0
        while True:
            i = body.find(pat, start)
            if i < 0:
                break
            sites.append(y + i)
            start = i + 1
    sites.sort()
    need(len(sites) == 2, f"scheduler BBR writes {len(sites)}: " +
         " ".join(f"{s:#06x}" for s in sites))

if goal is not None:
    raw = int.from_bytes(blob[goal:goal + 4], "little")
    need(raw == checks, f"goal_each {raw} != CHECKS_EACH {checks}")

need(blob[0xFF5D] == 0x5A, f"kernel canary image {blob[0xFF5D]:#04x}")
isr = at("kernel_mode_isr")
if isr is not None:
    vec = isr.to_bytes(2, "little")
    need(blob[0xFC00:0xFC02] == vec, "VEC_A " + blob[0xFC00:0xFC02].hex())
    need(blob[0xFD00:0xFD02] == vec, "VEC_B " + blob[0xFD00:0xFD02].hex())

need("counter limit" not in err.lower(), "ticks hit the cycle counter")
need("ticks_exit=0" in err, "ticks stderr:\n" + err)

lines = [ln for ln in banner.splitlines()]
need(len(lines) >= 6, "short banner:\n" + banner)
ticks = None
if lines:
    try:
        ticks = int(lines[-1])
    except ValueError:
        need(False, "tick count is not an integer: " + lines[-1])
body_lines = lines[:-1] if ticks is not None else lines
need(body_lines[:4] == ["90 000001", "A0 000001", "90 000002", "A0 000002"],
     "announce:\n" + "\n".join(body_lines[:4]))
pass_line = body_lines[4] if len(body_lines) > 4 else ""
need(len(body_lines) == 5, f"unexpected lines: {body_lines!r}")
pm = re.fullmatch(
    r"PASS YIELDS=([0-9A-F]{8}) TAIL=([0-9A-F]{8}) TASK=([0-9A-F]{8}) "
    r"CANARY=OK REGS=OK IFF=OK",
    pass_line)
need(pm is not None, "pass line: " + pass_line)
if pm:
    yields = int(pm.group(1), 16)
    tail = int(pm.group(2), 16)
    task = int(pm.group(3), 16)
    need(yields == 2 * checks + 1, f"yields {yields} != {2 * checks + 1}")
    need(tail == yields + 1, f"tail {tail} != yields+1 {yields + 1}")
    need(task == 0, f"task entry hits {task}")
need(ticks is not None and ticks >= minute, f"ticks {ticks} under a minute ({minute})")

print(f"CHECKS_EACH={checks}")
print(f"TICKS={ticks}")
print(f"MINUTE={minute}")
if ticks:
    print(f"RATIO={ticks / minute:.4f}")
print(f"COMMON_END={end:#06x}" if end is not None else "COMMON_END=?")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
