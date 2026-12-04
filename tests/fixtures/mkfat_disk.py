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


def put_mbr_slot(buf, slot, ptype, start):
    off = 446 + 16 * slot
    buf[off + 4] = ptype
    struct.pack_into("<I", buf, off + 8, start & 0xFFFFFFFF)
    buf[510] = 0x55
    buf[511] = 0xAA


def put_gpt_header(buf, *, array_lba=2, nent, esize=128, hsize=92,
                   sig=b"EFI PART"):
    buf[512:520] = sig
    buf[512 + 12] = hsize
    struct.pack_into("<I", buf, 512 + 72, array_lba & 0xFFFFFFFF)
    struct.pack_into("<I", buf, 512 + 80, nent & 0xFFFFFFFF)
    struct.pack_into("<I", buf, 512 + 84, esize & 0xFFFFFFFF)


def put_gpt_entry(buf, idx, first_lba, *, array_lba=2):
    off = array_lba * 512 + idx * 128
    buf[off] = 0x28
    buf[off + 1] = 0x73
    struct.pack_into("<I", buf, off + 32, first_lba & 0xFFFFFFFF)
    struct.pack_into("<I", buf, off + 36, (first_lba >> 32) & 0xFFFFFFFF)


def put_vbr_at(buf, lba, csize, n_rootent=16, fatsz=1, tot=43, tot32=None):
    s = bytearray(512)
    put_bpb(s, nclst=0, csize=csize, n_fats=1, n_rootent=n_rootent)
    struct.pack_into("<H", s, 22, fatsz)
    struct.pack_into("<H", s, 19, tot & 0xFFFF)
    if tot32 is not None:
        struct.pack_into("<I", s, 32, tot32 & 0xFFFFFFFF)
    buf[lba * 512:(lba + 1) * 512] = s


def _gpt_base(img, size, *, nent, array_lba=2):
    put_mbr_slot(img, 0, 0xEE, 1)
    put_gpt_header(img, array_lba=array_lba, nent=nent)


def _v_oob_end(img, size):
    _gpt_base(img, size, nent=1)
    put_gpt_entry(img, 0, size)


def _v_edge(img, size):
    _gpt_base(img, size, nent=1)
    put_gpt_entry(img, 0, size - 1)


def _v_max28(img, size):
    _gpt_base(img, size, nent=1)
    put_gpt_entry(img, 0, 0x0FFFFFFF)


def _v_bigclus(img, size):
    _gpt_base(img, size, nent=1)
    put_gpt_entry(img, 0, 40)
    put_vbr_at(img, 40, 128)


def _v_volend(img, size):
    _gpt_base(img, size, nent=1)
    put_gpt_entry(img, 0, 40)
    put_vbr_at(img, 40, 1, tot=0, tot32=0x0FFFFFD9)


def _v_volend_after_bigclus(img, size):
    _gpt_base(img, size, nent=2)
    put_gpt_entry(img, 0, 40)
    put_gpt_entry(img, 1, 41)
    put_vbr_at(img, 40, 128)
    put_vbr_at(img, 41, 1, tot=0, tot32=0x0FFFFFD8)


def _v_array_err(img, size):
    # MBR primary start 100 reads past the 48-sector card (stores 1);
    # the header's entry array at the card end is unreadable too.
    # The GPT miss overrides the stored 1 with 13.
    put_mbr_slot(img, 0, 0xEE, 100)
    put_gpt_header(img, array_lba=size, nent=1)


def _v_ee_slot2(img, size):
    # Dead 0x0C primary in slot 0, protective entry in slot 1.
    put_mbr_slot(img, 0, 0x0C, 8)
    put_mbr_slot(img, 1, 0xEE, 9)
    put_gpt_header(img, nent=2)
    put_gpt_entry(img, 0, 32)
    put_vbr_at(img, 32, 1)


def _v_count256(img, size):
    _gpt_base(img, size, nent=256)
    put_gpt_entry(img, 0, 32)
    put_vbr_at(img, 32, 1)


def _v_lba2048(img, size):
    # Real-card alignment: the first partition starts at LBA 2048.
    _gpt_base(img, size, nent=1)
    put_gpt_entry(img, 0, 2048)
    put_vbr_at(img, 2048, 1)


# name: (sectors, expect_rc, expect_fs, plant). rc 13 is FR_NO_FILESYSTEM.
VECTORS = {
    "oob-end": (48, 13, 0, _v_oob_end),
    "edge": (48, 13, 0, _v_edge),
    "max28": (48, 13, 0, _v_max28),
    "bigclus": (48, 13, 0, _v_bigclus),
    "volend": (48, 13, 0, _v_volend),
    "volend-after-bigclus": (48, 13, 0, _v_volend_after_bigclus),
    "array-err": (48, 13, 0, _v_array_err),
    "ee-slot2": (48, 0, 1, _v_ee_slot2),
    "count256": (48, 0, 1, _v_count256),
    "lba2048": (2049, 0, 1, _v_lba2048),
}


def build_vector(name, path):
    """GPT mount vectors mirroring upstream test/suites/minifat/test_minifat.c.

    put_mbr/put_gpt/put_gpt_hdr/put_vbr_at shapes are ported 1:1; the
    upstream DISK_NSECTS scale (48 sectors) is kept except lba2048,
    which plants the real-card FirstLBA 2048. Every hostile miss must
    mount with L == 13 (FR_NO_FILESYSTEM); every good mount ends 0.
    """
    if name not in VECTORS:
        raise SystemExit(f"unknown vector {name}, want one of {sorted(VECTORS)}")
    size, expect_rc, expect_fs, plant = VECTORS[name]
    img = bytearray(size * 512)
    plant(img, size)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(img)
    print(f"{path} {size} sectors, vector {name}, expect rc {expect_rc} fs {expect_fs}")
    return expect_rc, expect_fs


def main():
    args = sys.argv[1:]
    if args[:1] == ["--vector"]:
        name = args[1] if len(args) > 1 else ""
        dest = Path(args[2] if len(args) > 2 else f"gpt-{name}.bin")
        build_vector(name, dest)
        return
    out = Path(args[0] if args else "fat16.bin")
    build(out)


if __name__ == "__main__":
    main()
