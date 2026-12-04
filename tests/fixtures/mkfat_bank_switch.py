#!/usr/bin/env python3
# tests/fixtures/mkfat_bank_switch.py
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
"""FAT16 image for the consoles-bank-switch proof.

z88dk classic minifat does not ship a host mkfs. Gap:
docs/z88dk-additions.md minifat-no-mkfs.

nclst is 4086, one past ChaN's FAT12 ceiling. Cluster 2 is drive A:'s
directory (HELLO.TXT plus fillers). Cluster 6 is drive B:'s directory
(ONLYB.TXT only). Clusters 9 and 10 are empty directories: bank 2's
private C: and bank 1's private C:. The root directory is empty.
Letter clusters are written into _cpm_dir_sclust by the disk thread
after mount, from that bank's drive map.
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


def name11(stem, ext):
    raw = f"{stem:<8}{ext:<3}".encode("ascii")
    if len(raw) != 11:
        raise SystemExit(f"name {raw!r} is not 11 bytes")
    return raw


def write_dirent(buf, off, name, attr, clst, size):
    buf[off:off + 11] = name
    buf[off + 11] = attr
    struct.pack_into("<H", buf, off + 26, clst & 0xFFFF)
    struct.pack_into("<H", buf, off + 20, (clst >> 16) & 0xFFFF)
    struct.pack_into("<I", buf, off + 28, size)


def fat_put(img, fat, cluster, value):
    struct.pack_into("<H", img, fat + cluster * 2, value)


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

    # 2->3->4->8 end is A:. 5 is HELLO. 6 is B:. 7 is ONLYB.
    # 9 and 10 are EOF so alloc will not reuse the empty private dirs.
    links = {
        2: 3,
        3: 4,
        4: 8,
        5: 0xFFFF,
        6: 0xFFFF,
        7: 0xFFFF,
        8: 0xFFFF,
        9: 0xFFFF,
        10: 0xFFFF,
    }
    for copy in range(n_fats):
        fat = (nrsv + copy * fatsz) * 512
        img[fat:fat + 4] = b"\xF8\xFF\xFF\xFF"
        for cluster, nxt in links.items():
            fat_put(img, fat, cluster, nxt)

    data = (nrsv + n_fats * fatsz + rootsecs) * 512

    def cluster_at(n):
        return data + (n - 2) * csize * 512

    entries = [(name11("HELLO", "TXT"), 0x20, 5, 64)]
    for i in range(45):
        entries.append((name11(f"F{i:02d}", "TXT"), 0x20, 0, 0))
    if len(entries) != 46:
        raise SystemExit(f"directory count {len(entries)}")

    # 16 + 16 + 14 files, then two deleted slots. Cluster 8 starts with 0x00.
    slots = [cluster_at(2) + i * 32 for i in range(16)]
    slots += [cluster_at(3) + i * 32 for i in range(16)]
    slots += [cluster_at(4) + i * 32 for i in range(14)]
    if len(slots) != len(entries):
        raise SystemExit("slot count does not match entries")
    for off, (name, attr, clst, size) in zip(slots, entries):
        write_dirent(img, off, name, attr, clst, size)
    img[cluster_at(4) + 14 * 32] = 0xE5
    img[cluster_at(4) + 15 * 32] = 0xE5

    hello = cluster_at(5)
    for i in range(64):
        img[hello + i] = (0x5A + i) & 0xFF
    onlyb_dir = cluster_at(6)
    write_dirent(img, onlyb_dir, name11("ONLYB", "TXT"), 0x20, 7, 8)
    onlyb = cluster_at(7)
    img[onlyb:onlyb + 8] = b"ONLYB!!!"

    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(img)
    total = sum((0x5A + i) & 0xFF for i in range(64))
    print(
        f"{path} {tot} sectors, {len(img)} bytes, "
        f"A=cluster 2 ({len(entries)} files), B=cluster 6, hello sum {total}"
    )
    return tot


def main():
    out = Path(
        sys.argv[1]
        if len(sys.argv) > 1
        else "fat16.bin"
    )
    build(out)


if __name__ == "__main__":
    main()
