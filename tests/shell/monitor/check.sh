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
    --at code_boot=0 --before code_boot=0xE000 \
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
need("SC131 yash" in banner, "banner")
need("Type help" in banner, "startup hint")
need("67584 sectors" in banner, "sector count")
need("34603008 bytes" in banner, "byte count")
need("\nno FAT\n" not in banner, "fat")
need(b"\xED\x7B\x35\x00" in blob, "stack at 0035")
need("Initialised Bank: 7" in banner, "mkb 7")
need("C3 " in banner, "page0 JP")
need("FAT32" in banner, "format")
need("  GPT card -" in banner, "help gpt gate")
need("  GPT protective MBR -" in banner, "help gpt warning")
need("  format aborted -" in banner, "help gpt abort")
need(banner.count("\nGPT protective MBR.") == 3, "gpt hazard lines")
need(banner.count("\nRetype yes to format") == 3, "gpt retype asks")
need(banner.count("\nformat aborted\n") == 2, "gpt abort lines")
need("\nno disk\n" not in banner, "disk error")
need("\nCold bank\n" not in banner, "cold")
need("\ntimeout\n" not in banner, "xmodem timeout")
need("\ncancelled\n" not in banner, "xmodem cancel")
need("128 bytes" in banner, "xget size")
need("Initialised Bank: 1" in banner, "mkb 1")
need("Loaded 128 bytes" in banner, "loadb")
need("Returned" in banner, "break back")
need("Cloned Bank: 1 into Bank: 3" in banner, "cpb")
need("Deleted Bank: 1" in banner, "rmb")
need("Initialised Bank: 2" in banner, "mkb 2")
need("A>" in banner, "ccp prompt")
need(banner.count("A>") >= 3, "ccp return reload prompts")
need(banner.count("Exiting CP/M") >= 2, "ccp exit after return")
need("HALT" in banner, "halt")
need("ticks_exit=0" in err, "ticks exit")
need("counter limit" not in err, "counter limit")
need("  mkb n -" in banner, "help mkb")
need("  mkcpm name" in banner, "help mkcpm")
need("  Initialised CP/M: name" in banner, "help mkcpm done")
need("  exists - mkcpm refused" in banner, "help mkcpm exists")
need("  mkcpm name - usage" in banner, "help mkcpm usage")
need("Initialised CP/M: SYS" in banner, "mkcpm tree")
need("  rmb n -" in banner, "help rmb")
need("  cpb s d" in banner, "help cpb")
need("  initb n" in banner, "help initb")
need("  loadb name" in banner, "help loadb")
need("  saveb n name" in banner, "help saveb")
need("  md n hhhh" in banner, "help md")
need("  disk -" in banner, "help disk")
need("  cpm -" in banner, "help cpm")
need("  format yes -" in banner, "help format")
need("  xget name -" in banner, "help xget")
need("  banks -" in banner, "help banks")
need("  halt -" in banner, "help halt")
need("  help -" in banner, "help help")
need("  W warm" in banner, "help warm state")
need("  C cold" in banner, "help cold state")
need("  Cold bank -" in banner, "help cold bank")
need("  cold page -" in banner, "help cold page")
need("  Bank 0 refused" in banner, "help bank0")
need("  Waiting for XMODEM" in banner, "help xmodem wait")
need("  timeout -" in banner, "help timeout")
need("  cancelled -" in banner, "help cancel")
need("  Ctrl-^ 0x1E" in banner, "help controls")
need("  SOH 0x01" in banner, "help xmodem codes")
need("7 W" in banner, "banks warm")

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
need(0 in card, "VBR missing")
if 0 in card:
    v = card[0]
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
    need(tot == 67584, f"totsec {tot}")
    data = tot - 32 - 2 * fatsz
    nclst = data // csize
    need(nclst > 0xFFF5, f"nclst {nclst}")
    need(fatsz == (nclst + 2 + 127) // 128, f"fatsz {fatsz}")
    fat = card.get(32, b"")
    need(fat[:12] == bytes.fromhex("F8FFFF0FFFFFFF0FFFFFFF0F"), "FAT head")
    need(card.get(32 + fatsz, b"")[:12] == fat[:12], "second FAT")

def ents(sec):
    out = []
    for i in range(0, len(sec) - 31, 32):
        e = sec[i:i + 32]
        if e[0] in (0, 0xE5):
            continue
        out.append(e)
    return out

root = card.get(32 + 2 * fatsz, b"") if 0 in card else b""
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
    lba = 32 + 2 * fatsz + (clus_of(e) - 2) * csize
    body = card.get(lba, b"")
    need(body[:3] == b"\xC3\x00\x00", "HELLO bytes")
if b"SPIN    COM" in names and 0 in card:
    e = names[b"SPIN    COM"]
    need(int.from_bytes(e[28:32], "little") == 128, "SPIN size")
    lba = 32 + 2 * fatsz + (clus_of(e) - 2) * csize
    body = card.get(lba, b"")
    need(body[:3] == bytes((0xFB, 0x18, 0xFE)), "SPIN bytes")
if b"RET     COM" in names and 0 in card:
    e = names[b"RET     COM"]
    need(int.from_bytes(e[28:32], "little") == 128, "RET size")
    lba = 32 + 2 * fatsz + (clus_of(e) - 2) * csize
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
    sys_lba = 32 + 2 * fatsz + (clus_of(e) - 2) * csize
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
        _sec = card.get(32 + _off // 512, b"")
        _nxt = _st.unpack("<I", _sec[_off % 512:_off % 512 + 4])[0]
        _nxt &= 0x0FFFFFFF
        if _nxt < 2 or _nxt >= 0x0FFFFFF8 or _nxt in seen:
            break
        seen.add(_nxt)
        chain.append(_nxt)
        _sec = card.get(32 + 2 * fatsz + (_nxt - 2) * csize, b"")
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
            llba = 32 + 2 * fatsz + (clus_of(le) - 2) * csize
            lsec = card.get(llba, b"")
            need(lsec[:11] == b".          ",
                 f"letter {chr(0x41 + i)} dot")
            need(lsec[32:43] == b"..         ",
                 f"letter {chr(0x41 + i)} dotdot")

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
