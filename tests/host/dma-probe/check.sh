#!/bin/sh
# tests/host/dma-probe/check.sh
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
# Assemble the rate loop and run it on z88dk-ticks with no Lua model.
# The loop must move 40 bytes and the tick window must be 360.
# A ticks without Z180 DMA0 fails this check.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
BUILD="$BUILD_ROOT/images/dma-probe"
TICKS=$(sh "$REPO/tests/host/ticks.sh")

mkdir -p "$BUILD"
rm -f "$BUILD/probe.bin" "$BUILD/probe_code.bin" "$BUILD/probe.map" \
    "$BUILD/at-loop.bin" "$BUILD/at-end.bin" "$BUILD/loop.out" "$BUILD/end.out" \
    "$BUILD/ticks.err" "$BUILD/asm.err"

( cd "$HERE" && z88dk-z80asm -mz180 -b -m -s -O"$BUILD" probe.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi

BIN="$BUILD/probe_code.bin"
MAP="$BUILD/probe.map"
if [ ! -f "$BIN" ] || [ ! -f "$MAP" ]; then
    echo "missing probe image" >&2
    ls -l "$BUILD" >&2
    exit 1
fi

set +e
"$TICKS" -mz180 -x "$MAP" -end rate_loop -counter 1000000 \
    -output "$BUILD/at-loop.bin" "$BIN" >"$BUILD/loop.out" 2>"$BUILD/loop.err"
rc_loop=$?
"$TICKS" -mz180 -x "$MAP" -end rate_end -counter 1000000 \
    -output "$BUILD/at-end.bin" "$BIN" >"$BUILD/end.out" 2>"$BUILD/end.err"
rc_end=$?
set -e

python3 - "$BUILD/at-loop.bin" "$BUILD/at-end.bin" "$BUILD/loop.out" "$BUILD/end.out" \
    "$rc_loop" "$rc_end" "$BUILD/loop.err" "$BUILD/end.err" << 'PY'
import pathlib, sys
loop_bin, end_bin, loop_out, end_out, rc_loop, rc_end, loop_err, end_err = sys.argv[1:]
fail = []

def ticks_of(path, err_path, rc, name):
    err = pathlib.Path(err_path).read_text(errors="replace") if pathlib.Path(err_path).exists() else ""
    text = pathlib.Path(path).read_text(errors="replace").strip()
    if "counter limit" in err or int(rc) != 0:
        fail.append(f"{name} did not reach its label (rc={rc})")
        return None
    if not text.isdigit():
        fail.append(f"{name} tick line is {text!r}")
        return None
    return int(text)

def moved(path):
    raw = pathlib.Path(path).read_bytes()
    if len(raw) < 0x0CC0:
        fail.append(f"{path} is {len(raw)} bytes")
        return None
    return sum(1 for b in raw[0x0C80:0x0CC0] if b == 0xA5)

start = ticks_of(loop_out, loop_err, rc_loop, "rate_loop")
end = ticks_of(end_out, end_err, rc_end, "rate_end")
before = moved(loop_bin)
after = moved(end_bin)
window = None if start is None or end is None else end - start
moved = None if before is None or after is None else after - before
if window is not None and window != 360:
    fail.append(f"rate window is {window} ticks, expected 360")
if moved is not None and moved != 40:
    fail.append(f"rate loop moved {moved} bytes, expected 40")
if window == 120 and moved == 0:
    fail.append("wrong ticks: this z88dk-ticks has no Z180 DMA0. Set TICKS to the DMA-capable binary.")
if fail:
    print("FAIL dma-probe")
    for line in fail:
        print(line)
    sys.exit(1)
print("PASS dma-probe")
PY
