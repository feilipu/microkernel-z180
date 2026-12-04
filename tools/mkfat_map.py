#!/usr/bin/env python3
# tools/mkfat_map.py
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
"""Build a FAT16 image for a CP/M drive launch.

A CP/M instance is launched with any set of A: through P: drive
directories, sourced from any host subdirectory, into any bank. This
tool builds the host side of that launch: a FAT16 image whose directory
clusters are the drive letters the kernel's per-bank drive_map names.

Letter to cluster assignment is the shipped contract, one fact in two
places (the other is drive_map in src/disk/disk.asm): A is cluster 2,
B is cluster 6, the primary C is cluster 9, the alternate C is cluster
10, and D through P are clusters 11 through 23. A zero entry in a bank's
drive_map row leaves that letter unmounted on that bank.

Content comes from two places. The legacy fixture entries (HELLO.TXT
plus fillers on A:, ONLYB.TXT on B:) are always present. --src DIR adds
host files: DIR/A/* lands on A:, DIR/B/* on B:, and DIR/D/* through
DIR/P/* on their letter. DIR/C is refused: the two private C:
directories start empty and instances seed them at runtime. Host names
must already be 8.3 (stem.ext, uppercased here, body bytes A-Z 0-9 _ -
$); anything else is refused so a bad host tree fails the build instead
of the proof. Files chain clusters from 24 upward, so host content never
moves a letter cluster.

z88dk classic minifat does not ship a host mkfs. Gap:
docs/z88dk-additions.md minifat-no-mkfs.
"""

import struct
import sys
from pathlib import Path

NCLST = 4086
CSIZE = 1
N_ROOTENT = 16
NRSV = 1
N_FATS = 2

# Letter to first directory cluster. D through P follow C in order.
LETTER_CLUST = {"A": 2, "B": 6, "C": 9}
for _i, _letter in enumerate("DEFGHIJKLMNOP"):
    LETTER_CLUST[_letter] = 11 + _i
ALT_C_CLUST = 10
FIRST_DATA_CLUST = 24

# A: directory chain and file-data clusters, kept from the legacy layout.
A_CHAIN = (2, 3, 4, 8)
HELLO_CLUST = 5
ONLYB_CLUST = 7


def put_bpb(buf, *, nclst=NCLST, csize=CSIZE, n_fats=N_FATS,
            n_rootent=N_ROOTENT, nrsv=NRSV):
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


def split_name(path):
    text = path.name
    if "." in text:
        stem, ext = text.rsplit(".", 1)
    else:
        stem, ext = text, ""
    stem = stem.upper()
    ext = ext.upper()
    body = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-$")
    ok = (
        1 <= len(stem) <= 8
        and len(ext) <= 3
        and all(c in body for c in stem)
        and all(c in body for c in ext)
    )
    if not ok:
        raise SystemExit(f"host file {path} is not 8.3")
    return name11(stem, ext)


def write_dirent(buf, off, name, attr, clst, size):
    buf[off:off + 11] = name
    buf[off + 11] = attr
    struct.pack_into("<H", buf, off + 26, clst & 0xFFFF)
    struct.pack_into("<H", buf, off + 20, (clst >> 16) & 0xFFFF)
    struct.pack_into("<I", buf, off + 28, size)


def fat_put(img, fat, cluster, value):
    struct.pack_into("<H", img, fat + cluster * 2, value)


class Image:
    def __init__(self):
        fatsz = ((NCLST + 2) * 2 + 511) // 512
        rootsecs = (N_ROOTENT * 32 + 511) // 512
        tot = NRSV + N_FATS * fatsz + rootsecs + NCLST * CSIZE
        self.img = bytearray(tot * 512)
        got = put_bpb(self.img, nclst=NCLST, csize=CSIZE,
                      n_rootent=N_ROOTENT)
        if got[0] != tot or got[1] != fatsz:
            raise SystemExit(f"bpb tot/fatsz {got} != {tot},{fatsz}")
        self.fatsz = fatsz
        self.data = (NRSV + N_FATS * fatsz + rootsecs) * 512
        self.next_free = FIRST_DATA_CLUST
        links = {2: 3, 3: 4, 4: 8, 5: 0xFFFF, 6: 0xFFFF, 7: 0xFFFF,
                 8: 0xFFFF, 9: 0xFFFF, 10: 0xFFFF}
        for cluster in range(11, 24):
            links[cluster] = 0xFFFF
        for copy in range(N_FATS):
            fat = (NRSV + copy * fatsz) * 512
            self.img[fat:fat + 4] = b"\xF8\xFF\xFF\xFF"
            for cluster, nxt in links.items():
                fat_put(self.img, fat, cluster, nxt)

    def cluster_at(self, n):
        return self.data + (n - 2) * CSIZE * 512

    def alloc(self, count):
        if count <= 0:
            return []
        if self.next_free + count - 1 > NCLST + 1:
            raise SystemExit("volume full: host files exceed the cluster pool")
        chain = list(range(self.next_free, self.next_free + count))
        self.next_free += count
        for copy in range(N_FATS):
            fat = (NRSV + copy * self.fatsz) * 512
            for i, cluster in enumerate(chain):
                nxt = chain[i + 1] if i + 1 < len(chain) else 0xFFFF
                fat_put(self.img, fat, cluster, nxt)
        return chain

    def store_file(self, data):
        if not data:
            return 0
        count = (len(data) + 511) // 512
        chain = self.alloc(count)
        for i, cluster in enumerate(chain):
            chunk = data[i * 512:(i + 1) * 512]
            off = self.cluster_at(cluster)
            self.img[off:off + len(chunk)] = chunk
        return chain[0]


def legacy_entries():
    entries = [(name11("HELLO", "TXT"), 0x20, HELLO_CLUST, 64)]
    for i in range(45):
        entries.append((name11(f"F{i:02d}", "TXT"), 0x20, 0, 0))
    return entries


def build(path, src=None):
    img = Image()
    hello = img.cluster_at(HELLO_CLUST)
    for i in range(64):
        img.img[hello + i] = (0x5A + i) & 0xFF
    onlyb_dir = img.cluster_at(LETTER_CLUST["B"])
    write_dirent(img.img, onlyb_dir, name11("ONLYB", "TXT"), 0x20,
                 ONLYB_CLUST, 8)
    onlyb = img.cluster_at(ONLYB_CLUST)
    img.img[onlyb:onlyb + 8] = b"ONLYB!!!"

    # Letter directory slot lists in cluster order.
    slots = {}
    a_slots = []
    for cluster in A_CHAIN:
        a_slots += [img.cluster_at(cluster) + i * 32 for i in range(16)]
    # HELLO plus 45 fillers sit in 2, 3, and the first 14 slots of 4.
    slots["A"] = a_slots
    slots["B"] = [img.cluster_at(6) + i * 32 for i in range(16)]
    slots["C"] = [img.cluster_at(9) + i * 32 for i in range(16)]
    for letter in "DEFGHIJKLMNOP":
        slots[letter] = [img.cluster_at(LETTER_CLUST[letter]) + i * 32
                         for i in range(16)]

    used = {letter: 0 for letter in slots}

    def place(letter, name, attr, clst, size):
        idx = used[letter]
        if idx >= len(slots[letter]):
            raise SystemExit(f"letter {letter} directory is full")
        write_dirent(img.img, slots[letter][idx], name, attr, clst, size)
        used[letter] += 1

    for name, attr, clst, size in legacy_entries():
        place("A", name, attr, clst, size)
    # Two deleted slots close the A: filler run, as before.
    img.img[img.cluster_at(4) + 14 * 32] = 0xE5
    img.img[img.cluster_at(4) + 15 * 32] = 0xE5
    place("B", name11("ONLYB", "TXT"), 0x20, ONLYB_CLUST, 8)

    if src is not None:
        src = Path(src)
        if not src.is_dir():
            raise SystemExit(f"source {src} is not a directory")
        if (src / "C").is_dir():
            raise SystemExit(
                f"source {src}/C refused: the two private C: directories "
                "(clusters 9 and 10) start empty; seed shared letters instead"
            )
        for letter in "ABCDEFGHIJKLMNOP":
            sub = src / letter
            if not sub.is_dir():
                continue
            for child in sorted(sub.iterdir()):
                if not child.is_file():
                    raise SystemExit(f"source entry {child} is not a file")
                data = child.read_bytes()
                clst = img.store_file(data)
                place(letter, split_name(child), 0x20, clst, len(data))

    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(img.img)
    total = sum((0x5A + i) & 0xFF for i in range(64))
    nclst = NCLST
    print(
        f"{path} {len(img.img) // 512} sectors, {len(img.img)} bytes, "
        f"A=cluster 2 ({used['A']} files), B=cluster 6, hello sum {total}"
    )
    return nclst


def main():
    args = sys.argv[1:]
    src = None
    out = None
    rest = []
    i = 0
    while i < len(args):
        if args[i] == "--src":
            i += 1
            if i >= len(args):
                raise SystemExit("usage: mkfat_map.py OUT [--src DIR]")
            src = args[i]
        else:
            rest.append(args[i])
        i += 1
    if len(rest) != 1:
        raise SystemExit("usage: mkfat_map.py OUT [--src DIR]")
    out = rest[0]
    build(out, src)


if __name__ == "__main__":
    main()
