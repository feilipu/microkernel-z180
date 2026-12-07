#!/usr/bin/env python3
# tools/stitch_sector0.py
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
"""Copy the seated shell sector 0 onto a product kernel image.

The reset stub already on the chip is the first 4096 bytes of
monitor.bin. fl_reset stays at 0x007B. The kernel entry is the jump
at 0x1000, so this copy stops before that byte.
"""

import pathlib
import sys

RESET = bytes.fromhex("afed39f8ed39f9c30000")


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: stitch_sector0.py image.bin monitor.bin")
    image = pathlib.Path(sys.argv[1])
    monitor = pathlib.Path(sys.argv[2])
    blob = bytearray(image.read_bytes())
    sector = monitor.read_bytes()
    if len(sector) < 0x1000 or len(blob) < 0x1001:
        raise SystemExit("short image")
    blob[:0x1000] = sector[:0x1000]
    if blob[0x1000] != 0xC3:
        raise SystemExit("entry at 0x1000 is not a jump")
    if blob[0x7B:0x85] != RESET:
        raise SystemExit("fl_reset moved")
    image.write_bytes(blob)
    print(f"sector 0 stitched {len(blob)} bytes")


if __name__ == "__main__":
    main()
