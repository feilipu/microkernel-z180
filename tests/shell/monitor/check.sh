#!/bin/sh
# tests/shell/monitor/check.sh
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
# Assemble the shell and prove the command line under z88dk-ticks.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$REPO/src/monitor"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/monitor"
PROOF="$PROOF_ROOT/shell-monitor"
TICKS=z88dk-ticks
# Reference checkout of CPM-IDE (CP/M 2.2 CCP source). Override for a
# different layout: CPM_IDE=/path/to/CPM-IDE. Same pattern as Z88DK.
CPM_IDE="${CPM_IDE:-/home/phillip/src/CPM-IDE}"

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/banner.txt" "$PROOF/ticks.err" "$PROOF/card.bin" "$PROOF/card.bin.abort" "$BUILD/asm.err"

rm -f "$BUILD"/monitor.bin "$BUILD"/monitor_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -I../boot -I"$CPM_IDE/common" -O"$BUILD" monitor.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem monitor --length 65536 \
    --at code_boot=0 --before code_boot=0x1000 \
    --at code_shell=0x1000 --before code_shell=0xE000 \
    --at rodata_lib=0xE000 --before rodata_lib=0xF000 \
    --at code_common=0xF000 \
    --at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

export MK_MON_CARD="$PROOF/card.bin"
set +e
"$TICKS" -mz180 -x "$BUILD/monitor.map" -end mon_done -int 800 \
    -lua "$REPO/tests/models/shell-monitor.lua" -no-cycles -counter 700000000 \
    "$BUILD/monitor.bin" >"$PROOF/banner.txt" 2>"$PROOF/ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/ticks.err"

python3 - "$BUILD/monitor.bin" "$PROOF/banner.txt" "$PROOF/card.bin" "$PROOF/ticks.err" << 'PY'
import pathlib, sys
bin_path, banner_path, card_path, err_path = map(pathlib.Path, sys.argv[1:])
blob = bin_path.read_bytes()
banner = banner_path.read_text(errors="replace")
err = err_path.read_text(errors="replace")
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

need(len(blob) == 65536, f"image {len(blob)}")
need(blob[0xE75A] == 0xC3, "ccp return opcode")
need(blob[0xE75B] == 0x5A and blob[0xE75C] == 0xE3, "ccp return target")
need("SC131 yash" in banner, "banner")
need("Type help" in banner, "startup hint")
need("67584 sectors" in banner, "sector count")
need("34603008 bytes" in banner, "byte count")
need("\nno FAT\n" not in banner, "fat")
need(b"\xED\x7B\x35\x00" in blob, "stack at 0035")
need("C3 " in banner, "page0 JP")
need("FAT32" in banner, "format")
need(banner.count("\nGPT protective MBR.") == 3, "gpt hazard lines")
need(banner.count("\nRetype yes to format") == 3, "gpt retype asks")
need(banner.count("\nformat aborted\n") == 2, "gpt abort lines")
need("\nno disk\n" not in banner, "disk error")
need("\nCold bank\n" not in banner, "cold")
need("\nbank ready\n" not in banner, "no ready line")
need(banner.count("36.864 MHz") >= 2, "machine line")
need(banner.count("Microkernel Z180, Copyright 2026 feilipu, MIT") >= 2, "copyright line")
need("1 memory wait" in banner, "memory wait")
need("3 I/O waits" in banner, "io wait")
need("ASCI0 115200 8N2" in banner, "asci0")
need("ASCI1 115200 8N2" in banner, "asci1")
need("ASCI1 off" not in banner, "asci1 off gone")
need("ASCI1 PROG 65 01" in err, "asci1 prog")
need("ASCI1 MIRROR OK" in err, "asci1 mirror")
need("ASCI1 RX OK" in err, "asci1 rx")
need("ASCI1 CPM OK" in err, "asci1 cpm")
need("IOBYTE TTY OK" in err, "iobyte tty")
need("CSI/O SD" in banner, "csio")
need("\ntimeout\n" not in banner, "xmodem timeout")
need("\ncancelled\n" not in banner, "xmodem cancel")
need("128 bytes" in banner, "xget size")
need(banner.count("\n128 bytes\n") == 5, "xget count line")
need("C128 bytes" not in banner, "xget poll filtered")
need("Returned" in banner, "ccp return")
need("Deleted Bank: 1" in banner, "rmb")
need("no drives" in banner, "cold bank drives")
need("A>" in banner, "ccp prompt")
need(banner.count("A>") >= 2, "ccp return reload prompts")
need(banner.count("Exiting CP/M") >= 3, "ccp exit after return")
need("HALT" in banner, "halt")
need("ticks_exit=0" in err, "ticks exit")
need("counter limit" not in err, "counter limit")
need("  mkcpm name" in banner, "help mkcpm")
need("Initialised CP/M: SYS" in banner, "mkcpm tree")
need("Initialised CP/M: ALT" in banner, "mkcpm ALT")
need("  rmb n -" in banner, "help rmb")
need("  initb " not in banner, "help initb gone")
need("  md n hhhh" in banner, "help md")
need("  disk -" in banner, "help disk")
need("  pwd -" in banner, "help pwd")
need("  ls " in banner, "help ls")
need("  rm path -" in banner, "help rm")
need("  cp src dst -" in banner, "help cp")
need("  mv src dst -" in banner, "help mv")
need("paths or files" in banner, "help paths")
need(banner.count("----A 128  MD5B.COM") == 1, "cp file")
need(banner.count("----A 128  MD5C.COM") == 1, "mv file")
need(banner.count("----A 128  MD5D.COM") == 1, "cp across")
need("> cp *.COM .\n\n> cp *.COM /SYS/B\n" in banner, "wild self")
need(banner.count("----A 128  HELLO.COM") >= 2, "wild hello")
need(banner.count("----A 128  SPIN.COM") >= 2, "wild spin")
need(banner.count("----A 128  RET.COM") >= 2, "wild ret")
need("> cp /SYS/A/* .\n\n> ls MD5.COM\n----A 128  MD5.COM\n" in banner, "wild sys a")
need("> cp H?LLO.COM .\n\n> cd /SYS/A\n" in banner, "wild question")
need("> cp MD5.COM ..\n\n> cd ..\n\n> ls MD5.COM\n----A 128  MD5.COM\n" in banner, "parent dest")
need("> mv *.COM ../C\n\n> ls *.COM\nno file\n" in banner, "wild mv")
need("> rm *.COM\n\n> ls *.COM\nno file\n" in banner, "wild rm")
need("\n640 bytes\n" in banner, "xget two clusters")
need(banner.count("----A 640  BIG.BIN") == 1, "ls two clusters")

def free_after(cmd):
    i = banner.find(cmd)
    if i < 0:
        return None
    j = banner.find(" bytes free", i)
    if j < 0 or j - i > 500:
        return None
    line = banner[banner.rfind("\n", i, j) + 1:j]
    digits = ""
    for ch in reversed(line):
        if ch.isdigit():
            digits = ch + digits
        elif digits:
            break
    return int(digits) if digits else None

big_free = free_after("> ls BIG.BIN\n")
back_free = free_after("> ls HELLO.COM\n")
# 640 bytes on a 1-sector cluster uses two clusters, 1024 bytes.
need(big_free is not None and back_free is not None
     and back_free - big_free == 1024,
     f"rm two clusters {big_free} {back_free}")
need("\n512 bytes\n" in banner, "xget one cluster")
exact_free = free_after("> ls EXACT.BIN\n")
ret_free = free_after("> ls RET.COM\n")
# 512 bytes fills one cluster. The close must not keep a second cluster.
need(exact_free is not None and back_free is not None
     and back_free - exact_free == 512,
     f"exact cluster {back_free} {exact_free}")
need(ret_free == back_free, f"exact rm {ret_free} {back_free}")
need("  cpm -" in banner, "help cpm")
need("  cpm n -" in banner, "help cpm bank")
need("\nBank 1\n" in banner, "bank report")
need("\nwarm bank 1\n" in banner, "warm dot bank")
need("\nno bank\n" not in banner, "no bank")
need("  cd [" in banner, "help cd")
need("  mkb " not in banner, "help mkb gone")
need("  cpb " not in banner, "help cpb gone")
need("  loadb " not in banner, "help loadb gone")
need("  saveb " not in banner, "help saveb gone")
need("  format yes -" in banner, "help format")
need("  xget name -" in banner, "help xget")
need("  flash name" in banner, "help flash")
need("  banks -" in banner, "help banks")
need("  halt -" in banner, "help halt")
need("  help -" in banner, "help help")
need("  LED on -" in banner, "help led")
need("Hardware:" in banner, "help hardware")
need("\nBank 0 refused\n" in banner, "mkb 0")
need("Initialised Bank: `" not in banner, "mkb 0 garbage")
need("\nBank 1-7\n" in banner, "mkb range")
need("\nyash: unknown command\n" in banner, "unknown cmd")
need(banner.count("\nno file\n") == 4, "missing file count")
need("\n/SYS\n" in banner, "pwd SYS")
need("\n/SYS/P\n" in banner, "pwd SYS/P")
need("\n/SYS/A\n" in banner, "pwd SYS/A")
need("\n/SYS/B\n" in banner, "pwd SYS/B")
need("\n/\n" in banner, "pwd root")
need("----A 128  MD5.COM" in banner, "ls MD5")
alt_at = banner.find("cpm ALT 1\n")
need(alt_at >= 0, "cpm ALT")
need("MD5?" not in banner[:alt_at], "md5 missing on SYS")
need(banner[alt_at:].count("MD5?") == 2, "ALT drives stick")
need("Bad load" not in banner, "bad load")
need("\nA: not mounted\n" not in banner, "a not mounted")
need("\nB>" in banner, "drive B")
need("B>MD5" in banner, "md5 from B")
need("B>exit" in banner, "drive restored after com")
need("\n1 stopped /SYS\n" in banner, "bank 1 stopped")
need("\n1 cold /SYS\n" in banner, "bank 1 cold after rmb")
need("\n7 cold\n" in banner, "bank 7 cold")
need("Ctrl-[ lower bank" in banner, "rotate hint")
need("Ctrl-^" not in banner, "old break hint")
sys2 = banner.split("cpm SYS 2\n", 1)
need(len(sys2) == 2, "cpm SYS 2")
if len(sys2) == 2:
    tail = sys2[1]
    # The split eats the newline that used to sit in front of "Bank 2".
    marks = [
        "Bank 2\n",
        "A>Bank 1\n",
        "A>Returned\n",
        "> Returned\n",
    ]
    order_ok = tail.startswith(marks[0])
    pos = len(marks[0]) if order_ok else 0
    if order_ok:
        for mark in marks[1:]:
            found = tail.find(mark, pos)
            if found < 0:
                order_ok = False
                break
            pos = found + len(mark)
    need(order_ok, "rotate order")
    land = tail.find("A>Bank 1\n")
    need(land > 0 and "?\n" in tail[:land], "ctrl-^ stayed")

def load_card(path):
    raw = path.read_bytes() if path.exists() else b""
    out = {}
    i = 0
    while i + 516 <= len(raw):
        lba = int.from_bytes(raw[i:i + 4], "little")
        out[lba] = raw[i + 4:i + 516]
        i += 516
    return out

card = load_card(card_path)
fatsz = 0
csize = 1
fat0 = 32
root_lba = 32
need(0 in card, "MBR missing")
if 0 in card:
    mbr = card[0]
    need(mbr[510:512] == b"\x55\xAA", "MBR sig")
    need(mbr[450] == 0x0C, "partition type")
    need(mbr[466] != 0xEE and mbr[482] != 0xEE and mbr[498] != 0xEE, "no GPT slot")
    need(mbr[82:90] != b"FAT32   ", "LBA 0 is not the VBR")
    start = int.from_bytes(mbr[454:458], "little")
    need(start in (32, 2048), f"partition start {start}")
    plen = int.from_bytes(mbr[458:462], "little")
    need(plen == 67584 - start, f"partition length {plen}")
    need(card.get(1, b"EFI PART")[:8] != b"EFI PART", "GPT header cleared")
    v = card.get(start, b"")
    need(v[510:512] == b"\x55\xAA", "VBR sig")
    need(v[11:13] == b"\x00\x02", "sector size")
    csize = v[13]
    need(csize > 0 and (csize & (csize - 1)) == 0 and csize <= 64, f"csize {csize}")
    need(v[16] == 2, "fats")
    need(int.from_bytes(v[17:19], "little") == 0, "root count")
    need(int.from_bytes(v[22:24], "little") == 0, "fatsz16")
    tot = int.from_bytes(v[32:36], "little")
    fatsz = int.from_bytes(v[36:40], "little")
    root = int.from_bytes(v[44:48], "little")
    need(root == 2, f"root {root}")
    need(tot == plen, f"totsec {tot}")
    need(int.from_bytes(v[28:32], "little") == start, "hidden sectors")
    need(v[3:11] == b"MSDOS5.0", "OEM name")
    need(v[71:82] == b"SC131MKVOL ", "volume name")
    need(v[82:90] == b"FAT32   ", "FAT name")
    data = tot - 32 - 2 * fatsz
    nclst = data // csize
    need(nclst > 0xFFF5, f"nclst {nclst}")
    need(fatsz == (nclst + 2 + 127) // 128, f"fatsz {fatsz}")
    fat0 = start + 32
    root_lba = fat0 + 2 * fatsz
    fat = card.get(fat0, b"")
    need(fat[:12] == bytes.fromhex("F8FFFF0FFFFFFF0FFFFFFF0F"), "FAT head")
    need(card.get(fat0 + fatsz, b"")[:12] == fat[:12], "second FAT")
    info = card.get(start + 1, b"")
    need(info[:4] == b"RRaA", "FSInfo lead")
    need(info[484:488] == b"rrAa", "FSInfo sig")
    need(info[510:512] == b"\x55\xAA", "FSInfo tail")
    free = int.from_bytes(info[488:492], "little")
    need(free != 0xFFFFFFFF and free <= nclst, f"free count {free}")
    need(info[492:496] == b"\xFF\xFF\xFF\xFF", "next free unknown")
    bk = card.get(start + 7, b"")
    need(bk[488:492] == info[488:492], "backup free count")

def ents(sec):
    out = []
    for i in range(0, len(sec) - 31, 32):
        e = sec[i:i + 32]
        if e[0] in (0, 0xE5):
            continue
        out.append(e)
    return out

root = card.get(root_lba, b"") if 0 in card else b""
names = {}
for e in ents(root):
    names[e[:11]] = e

def clus_of(e):
    return e[26] | (e[27] << 8) | (e[20] << 16) | (e[21] << 24)

need(b"HELLO   COM" in names, "HELLO.COM missing")
need(b"SPIN    COM" in names, "SPIN.COM missing")
need(b"RET     COM" in names, "RET.COM missing")
if b"HELLO   COM" in names and 0 in card:
    e = names[b"HELLO   COM"]
    need(int.from_bytes(e[28:32], "little") == 128, "HELLO size")
    lba = root_lba + (clus_of(e) - 2) * csize
    body = card.get(lba, b"")
    need(body[:3] == b"\xC3\x00\x00", "HELLO bytes")
if b"SPIN    COM" in names and 0 in card:
    e = names[b"SPIN    COM"]
    need(int.from_bytes(e[28:32], "little") == 128, "SPIN size")
    lba = root_lba + (clus_of(e) - 2) * csize
    body = card.get(lba, b"")
    need(body[:3] == bytes((0xFB, 0x18, 0xFE)), "SPIN bytes")
if b"RET     COM" in names and 0 in card:
    e = names[b"RET     COM"]
    need(int.from_bytes(e[28:32], "little") == 128, "RET size")
    lba = root_lba + (clus_of(e) - 2) * csize
    body = card.get(lba, b"")
    need(body[:1] == b"\xC9", "RET bytes")

# Gate proof: the card dump taken at the last refused retype. Two aborted
# 'format yes' runs preceded it, so LBA 0 must still carry the protective
# MBR and none of the format's boot, FSInfo, or FAT writes may appear.
abort = load_card(pathlib.Path(str(card_path) + ".abort"))
need(bool(abort), "abort card dump missing")
if 0 in abort:
    m = abort[0]
    need(m[450] == 0x0C and m[466] == 0xEE, "abort protective slots kept")
    need(m[510:512] == b"\x55\xAA", "abort MBR signature")
    need(m[82:90] != b"FAT32   ", "abort LBA 0 is not the VBR")
    need(abort.get(1, b"")[:8] == b"EFI PART", "abort GPT header kept")
need(6 not in abort and 7 not in abort, "abort boot copies untouched")
need(32 not in abort, "abort FAT untouched")

# mkcpm proof: the SYS tree has all 16 letter directories with dot and
# dotdot entries, and the letters after the first sector live on the
# grown cluster.
need(b"SYS        " in names, "SYS missing")
if b"SYS        " in names and 0 in card:
    e = names[b"SYS        "]
    need(e[11] == 0x10, "SYS not a directory")
    need(int.from_bytes(e[28:32], "little") == 0, "SYS size")
    sys_lba = root_lba + (clus_of(e) - 2) * csize
    sys_sec = card.get(sys_lba, b"")
    need(sys_sec[:11] == b".          ", "SYS dot")
    need(sys_sec[32:43] == b"..         ", "SYS dotdot")
    need(sys_sec[11] == 0x10 and sys_sec[43] == 0x10, "SYS dot attr")
    got = {}
    for s in ents(sys_sec):
        got[s[:11]] = s
    # Letters after the first sector live on the grown cluster.
    # Walk the SYS chain for the full A-P set.
    import struct as _st
    chain = [clus_of(e)]
    seen = {clus_of(e)}
    while True:
        _off = chain[-1] * 4
        _sec = card.get(fat0 + _off // 512, b"")
        _nxt = _st.unpack("<I", _sec[_off % 512:_off % 512 + 4])[0]
        _nxt &= 0x0FFFFFFF
        if _nxt < 2 or _nxt >= 0x0FFFFFF8 or _nxt in seen:
            break
        seen.add(_nxt)
        chain.append(_nxt)
        _sec = card.get(root_lba + (_nxt - 2) * csize, b"")
        for s in ents(_sec):
            got[s[:11]] = s
    for i in range(16):
        letter = bytes([0x41 + i]) + b"          "
        need(letter in got, f"letter {chr(0x41 + i)} missing")
        if letter in got:
            le = got[letter]
            need(le[11] == 0x10, f"letter {chr(0x41 + i)} not a directory")
            need(int.from_bytes(le[28:32], "little") == 0,
                 f"letter {chr(0x41 + i)} size")
            llba = root_lba + (clus_of(le) - 2) * csize
            lsec = card.get(llba, b"")
            need(lsec[:11] == b".          ",
                 f"letter {chr(0x41 + i)} dot")
            need(lsec[32:43] == b"..         ",
                 f"letter {chr(0x41 + i)} dotdot")
    a_name = b"A          "
    need(a_name in got, "A missing for MD5")
    if a_name in got:
        ae = got[a_name]
        asec = card.get(root_lba + (clus_of(ae) - 2) * csize, b"")
        anames = {}
        for s in ents(asec):
            anames[s[:11]] = s
        need(b"MD5     COM" in anames, "MD5.COM missing")
        if b"MD5     COM" in anames:
            me = anames[b"MD5     COM"]
            need(int.from_bytes(me[28:32], "little") == 128, "MD5 size")
            mbody = card.get(root_lba + (clus_of(me) - 2) * csize, b"")
            need(mbody[:1] == b"\xC9", "MD5 bytes")

    def fat_link(cl):
        off = cl * 4
        sec = card.get(fat0 + (off // 512), b"")
        if len(sec) < 512:
            sec = sec.ljust(512, b"\x00")
        o = off % 512
        return int.from_bytes(sec[o:o + 4], "little") & 0x0FFFFFFF

    def chain_of(start):
        out = []
        seen = set()
        c = start & 0x0FFFFFFF
        while 2 <= c < 0x0FFFFFF8 and c not in seen and len(out) < 64:
            seen.add(c)
            out.append(c)
            c = fat_link(c)
        return out

    live = set()

    def walk_dir(start):
        clusters = chain_of(start)
        for c in clusters:
            live.add(c)
        for c in clusters:
            for s in range(csize):
                lba = root_lba + (c - 2) * csize + s
                sec = card.get(lba, b"")
                for i in range(0, len(sec) - 31, 32):
                    e = sec[i:i + 32]
                    if e[0] in (0, 0xE5) or (e[11] & 0x08):
                        continue
                    sub = clus_of(e)
                    if e[11] & 0x10:
                        if sub >= 2 and sub not in live:
                            walk_dir(sub)
                    else:
                        for fc in chain_of(sub):
                            live.add(fc)

    walk_dir(2)
    orphans = []
    for cl in range(2, nclst + 2):
        if fat_link(cl) != 0 and cl not in live:
            orphans.append(cl)
            if len(orphans) == 8:
                break
    need(not orphans, f"orphan clusters {orphans}")

if fail:
    print("FAIL")
    for item in fail:
        print(item)
    print("--- banner ---")
    print(banner[-2000:])
    sys.exit(1)
print("PASS")
print(f"sectors={len(card)} image={len(blob)}")
PY
