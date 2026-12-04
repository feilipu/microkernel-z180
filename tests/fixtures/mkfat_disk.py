#!/usr/bin/env python3
# tests/fixtures/mkfat_disk.py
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
"""FAT16 image for the storage-disk RAM disk.

z88dk classic minifat does not ship a host mkfs. Gap:
docs/z88dk-additions.md minifat-no-mkfs.

nclst is 4086, one past ChaN's FAT12 ceiling (MAX_FAT12 = 0x0FF5).
Cluster 2 is HELLO.TXT, 64 bytes, byte i = (0x5A + i) & 0xFF.
The layout matches CPM-IDE test/fatfs/mkfat.py fat16_real, with that
pattern in place of the five-byte oracle string.
"""

import struct
import sys
from pathlib import Path


def put_bpb(buf, *, nclst, csize, n_fats=2, n_rootent=16, nrsv=1):
    fatsz = max(1, ((nclst + 2) * 2 + 511) // 512)
    rootsecs = (n_rootent * 32 + 511) // 512
    tot = nrsv + n_fats * fatsz + rootsecs + nclst * csize
    buf[0:3] = b"\xEB\x3C\x90"
    buf[3:11] = b"MSDOS5.0"
    struct.pack_into("<H", buf, 11, 512)
    buf[13] = csize
    struct.pack_into("<H", buf, 14, nrsv)
    buf[16] = n_fats
    struct.pack_into("<H", buf, 17, n_rootent)
    if tot < 0x10000:
        struct.pack_into("<H", buf, 19, tot)
    else:
        struct.pack_into("<I", buf, 32, tot)
    buf[21] = 0xF8
    struct.pack_into("<H", buf, 22, fatsz)
    struct.pack_into("<H", buf, 24, 32)
    struct.pack_into("<H", buf, 26, 1)
    buf[510] = 0x55
    buf[511] = 0xAA
    return tot, fatsz, rootsecs, nrsv


def write_dirent(buf, off, name11, attr, clst, size):
    buf[off:off + 11] = name11
    buf[off + 11] = attr
    struct.pack_into("<H", buf, off + 26, clst & 0xFFFF)
    struct.pack_into("<H", buf, off + 20, (clst >> 16) & 0xFFFF)
    struct.pack_into("<I", buf, off + 28, size)


def build(path):
    nclst = 4086
    csize = 1
    n_rootent = 16
    nrsv = 1
    n_fats = 2
    fatsz = ((nclst + 2) * 2 + 511) // 512
    rootsecs = (n_rootent * 32 + 511) // 512
    tot = nrsv + n_fats * fatsz + rootsecs + nclst * csize
    img = bytearray(tot * 512)
    got = put_bpb(img, nclst=nclst, csize=csize, n_rootent=n_rootent)
    if got[0] != tot or got[1] != fatsz:
        raise SystemExit(f"bpb tot/fatsz {got} != {tot},{fatsz}")
    # Media and EOC in both FAT copies. Cluster 2 is the one file.
    for copy in range(n_fats):
        fat = (nrsv + copy * fatsz) * 512
        img[fat:fat + 4] = b"\xF8\xFF\xFF\xFF"
        struct.pack_into("<H", img, fat + 4, 0xFFFF)
    root = (nrsv + n_fats * fatsz) * 512
    write_dirent(img, root, b"HELLO   TXT", 0x20, 2, 64)
    data = (nrsv + n_fats * fatsz + rootsecs) * 512
    for i in range(64):
        img[data + i] = (0x5A + i) & 0xFF
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(img)
    print(f"{path} {tot} sectors, {len(img)} bytes, cluster 2 = HELLO.TXT")
    return tot


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "fat16.bin")
    build(out)


if __name__ == "__main__":
    main()
