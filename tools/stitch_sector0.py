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
"""Check product sector 0 against the kernel boot ROM.

The boot ROM owns this sector. fl_reset stays at 0x007B. The image
entry at 0x1000 is a jump, so the ROM ends before that byte. Bytes
after the ROM image, through 0x0FFF, stay 0xFF. This program does
not write the image.
"""

import pathlib
import sys

RESET = bytes.fromhex("afed39f8ed39f9c30000")
SECTOR = 0x1000


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: stitch_sector0.py image.bin bootrom.bin")
    image = pathlib.Path(sys.argv[1]).read_bytes()
    rom = pathlib.Path(sys.argv[2]).read_bytes()
    if not rom or len(rom) > SECTOR or len(image) < SECTOR + 1:
        raise SystemExit("short image")
    if image[:len(rom)] != rom:
        raise SystemExit("sector 0 differs from the boot ROM")
    if image[len(rom):SECTOR] != b"\xFF" * (SECTOR - len(rom)):
        raise SystemExit("sector 0 tail is not erased")
    if image[0x7B:0x85] != RESET:
        raise SystemExit("fl_reset moved")
    if image[SECTOR] != 0xC3:
        raise SystemExit("entry at 0x1000 is not a jump")
    if image[SECTOR + 3:SECTOR + 7] != b"SCB1":
        raise SystemExit("entry at 0x1000 has no SCB1 header")
    print(f"sector 0 matches boot ROM {len(image)} bytes")


if __name__ == "__main__":
    main()
