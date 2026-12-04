#!/usr/bin/env python3
# tests/fixtures/mkfat_system.py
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
"""FAT16 image for the storage-system RAM disk.

Driver for tools/mkfat_map.py with the shipped layout: cluster 2 is
drive A:'s directory (HELLO.TXT plus fillers), cluster 6 is drive B:'s
directory (ONLYB.TXT only), clusters 9 and 10 are the two private C:
directories, and clusters 11 through 23 are the D: through P: letter
directories. The root directory is empty. Letter clusters are written
into _cpm_dir_sclust by the disk thread after mount, one row per bank
from drive_map in src/disk/disk.asm.

With --src DIR the letter directories also take host files: DIR/A/*
lands on A:, DIR/B/* on B:, down to DIR/P/* on P: (DIR/C is refused;
the private C: directories start empty). That is the launch half of any-set/any-subdirectory/any-bank:
the proof stages its marker files in an arbitrary host subdirectory and
the image packs them.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import mkfat_map


def main():
    args = sys.argv[1:]
    src = None
    rest = []
    i = 0
    while i < len(args):
        if args[i] == "--src":
            i += 1
            if i >= len(args):
                raise SystemExit("usage: mkfat_system.py OUT [--src DIR]")
            src = args[i]
        else:
            rest.append(args[i])
        i += 1
    out = Path(rest[0]) if rest else Path("fat16.bin")
    mkfat_map.build(out, src)


if __name__ == "__main__":
    main()
