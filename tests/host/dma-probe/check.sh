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
# Assemble a one-byte DMA0 program and run it on z88dk-ticks with no Lua
# model. The destination must stay 0x00. A moved byte means ticks copied
# DMA0, and the six models would double-copy.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
BUILD="$BUILD_ROOT/images/dma-probe"
TICKS=z88dk-ticks

mkdir -p "$BUILD"
rm -f "$BUILD/probe.bin" "$BUILD/probe_code.bin" "$BUILD/probe.map" \
    "$BUILD/ram.bin" "$BUILD/ticks.err" "$BUILD/asm.err"

( cd "$HERE" && z88dk-z80asm -mz180 -b -m -s -O"$BUILD" probe.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi

# -b writes one binary per section. The code section is the whole image.
BIN="$BUILD/probe_code.bin"
MAP="$BUILD/probe.map"
if [ ! -f "$BIN" ] || [ ! -f "$MAP" ]; then
    echo "missing probe image" >&2
    ls -l "$BUILD" >&2
    exit 1
fi

set +e
"$TICKS" -mz180 -x "$MAP" -end probe_quiet -counter 200000 -no-cycles \
    -output "$BUILD/ram.bin" "$BIN" >"$BUILD/ticks.out" 2>"$BUILD/ticks.err"
rc=$?
set -e

python3 - "$BUILD/ram.bin" "$BUILD/ticks.err" "$rc" "$BIN" << 'PY'
import pathlib, sys
ram_path, err_path, rc, bin_path = sys.argv[1:]
err = pathlib.Path(err_path).read_text(errors="replace") if pathlib.Path(err_path).exists() else ""
ram_file = pathlib.Path(ram_path)
blob = pathlib.Path(bin_path).read_bytes()
fail = []
if "counter limit" in err or int(rc) != 0:
    fail.append(f"ticks did not reach probe_quiet (rc={rc})")
if not ram_file.exists() or ram_file.stat().st_size < 0x103:
    fail.append("RAM dump missing")
else:
    ram = ram_file.read_bytes()
    dest = ram[0x101]
    marker = ram[0x102]
    if dest == 0xA5 or marker == 0xFF:
        fail.append(
            "z88dk-ticks moved a DMA0 byte to 0x0101. "
            "The host models also copy DMA0. Remove that copy before "
            "this probe can pass, or the suite double-copies."
        )
    elif marker != 1:
        fail.append(f"probe marker is 0x{marker:02X}, expected 0x01")
if len(blob) < 0x103 or blob[0x100] != 0xA5 or blob[0x101] != 0x00:
    fail.append("probe image does not plant src 0xA5 and dest 0x00")
if fail:
    print("FAIL dma-probe")
    print(err)
    for line in fail:
        print(line)
    sys.exit(1)
print("PASS dma-probe")
PY
