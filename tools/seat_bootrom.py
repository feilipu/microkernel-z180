#!/usr/bin/env python3
# tools/seat_bootrom.py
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
"""Write the kernel boot ROM into sector 0 of a product image.

Bytes after the ROM image, through 0x0FFF, are 0xFF. The jump at
0x1000 is left as the linker wrote it.
"""

import pathlib
import sys


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: seat_bootrom.py image.bin bootrom.bin dest.bin")
    blob = bytearray(pathlib.Path(sys.argv[1]).read_bytes())
    boot = pathlib.Path(sys.argv[2]).read_bytes()
    if not boot or len(boot) > 0x1000 or len(blob) < 0x1001:
        raise SystemExit("short image")
    blob[:len(boot)] = boot
    blob[len(boot):0x1000] = b"\xFF" * (0x1000 - len(boot))
    pathlib.Path(sys.argv[3]).write_bytes(blob)
    print(f"sector 0 seated {len(blob)} bytes")


if __name__ == "__main__":
    main()
