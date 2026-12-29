#!/usr/bin/env python3
# tools/adapt/drives_consoles.py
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
"""Adapt the shipped ASCI driver and copy the CPM-IDE disk ROM.

ASCI comes from the z88dk SCZ180 driver: wake flag after a received
byte, interrupt epilogue is ret. Those edits are asci-rx-wake,
asci-isr-return, and asci-buffer-org in docs/z88dk-additions.md.
mini-FAT is linked from the z88dk tree by tools/z88dk_link.py. This
script does not copy it. The disk ROM is CPM-IDE common/cpm22bdos.asm.
port_grown_size applies the e2d17b2 grown-size publish and zero_gap fill
when that file is still the older text. port_stat_al rewrites the
2 KB allocation map for the product 8 KB block size.
"""

import os
import pathlib
import re
import sys

_z88dk = os.environ.get("Z88DK", "")
if not _z88dk:
    raise SystemExit(
        "Set Z88DK to a z88dk checkout. Example: Z88DK=$HOME/src/z88dk"
    )
Z88DK = pathlib.Path(_z88dk)
ASCI = Z88DK / "libsrc/target/scz180/device/asci/z180"
Z180 = Z88DK / "libsrc/arch/z180/z180"
CONFIG = Z88DK / "libsrc/target/scz180/config_scz180_public.inc"

CONSTS = {
    "__ASCI0_RX_SIZE": 0x100,
    "__ASCI0_RX_FULLISH": 0xF0,
    "__ASCI0_RX_EMPTYISH": 0x08,
    "__ASCI0_TX_SIZE": 0x80,
    "__ASCI1_RX_SIZE": 0x100,
    "__ASCI1_TX_SIZE": 0x80,
}

# The product image funds the CCP reloader by shrinking the ASCI0 receive
# ring to 128 bytes. The driver supports every smaller power of two; the
# 96-byte fullish threshold keeps 31 bytes of in-flight headroom. ASCI1
# stays at 256/128 because it has no /RTS. The proof images keep CONSTS.
PRODUCT_CONSTS = dict(CONSTS)
PRODUCT_CONSTS.update({
    "__ASCI0_RX_SIZE": 0x80,
    "__ASCI0_RX_FULLISH": 0x60,
    "__ASCI0_RX_EMPTYISH": 0x08,
})

ASCI_NEEDED = {
    "CNTLA0", "CNTLA1", "CNTLB0", "CNTLB1",
    "STAT0", "STAT1", "TDR0", "TDR1", "RDR0", "RDR1",
    "CNTLA0_RE", "CNTLA0_TE", "CNTLA0_RTS0", "CNTLA0_EFR", "CNTLA0_MODE_8N2",
    "CNTLA1_RE", "CNTLA1_TE", "CNTLA1_EFR", "CNTLA1_MODE_8N2",
    "CNTLB0_SS_DIV_2",
    "CNTLB1_PS", "CNTLB1_DR", "CNTLB1_SS_DIV_2",
    "STAT0_RDRF", "STAT0_OVRN", "STAT0_PE", "STAT0_FE",
    "STAT0_RIE", "STAT0_TDRE", "STAT0_TIE",
    "STAT1_RDRF", "STAT1_OVRN", "STAT1_PE", "STAT1_FE",
    "STAT1_RIE", "STAT1_TDRE", "STAT1_TIE",
    "__ASCI0_RX_SIZE", "__ASCI0_RX_FULLISH", "__ASCI0_RX_EMPTYISH",
    "__ASCI0_TX_SIZE",
    "__ASCI1_RX_SIZE", "__ASCI1_TX_SIZE",
}

CODE_FILES = [
    ("int0", ASCI / "asm_asci0_interrupt.asm"),
    ("int1", ASCI / "asm_asci1_interrupt.asm"),
    ("getc0", ASCI / "asm_asci0_getc.asm"),
    ("getc1", ASCI / "asm_asci1_getc.asm"),
    ("putc0", ASCI / "asm_asci0_putc.asm"),
    ("putc1", ASCI / "asm_asci1_putc.asm"),
    ("init0", ASCI / "asm_asci0_init.asm"),
    ("init1", ASCI / "asm_asci1_init.asm"),
    ("push", Z180 / "asm_z180_push_di.asm"),
    ("pop", Z180 / "asm_z180_pop_ei.asm"),
]

DATA_FILES = [
    ASCI / "__asci0_data_Rx.asm",
    ASCI / "__asci0_data_Tx.asm",
    ASCI / "__asci1_data_Rx.asm",
    ASCI / "__asci1_data_Tx.asm",
]

PUTC1_RENAME = {
    "put_buffer_tx_ei": "asci1_put_buffer_tx_ei",
    "put_buffer_tx": "asci1_put_buffer_tx",
    "clean_up_tx": "asci1_clean_up_tx",
}

def extract_defc(text, needed, consts=CONSTS):
    out = []
    for match in re.finditer(
        r"^[ \t]*defc[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*([^;\n]+)",
        text,
        re.M,
    ):
        name = match.group(1)
        if name in needed:
            expr = str(consts[name]) if name in consts else match.group(2).strip()
            out.append(f"defc {name} = {expr}")
    found = {line.split()[1] for line in out}
    missing = needed - found
    if missing:
        raise SystemExit(f"config is missing {sorted(missing)}")
    return out


def eval_if(expr, consts=CONSTS):
    rewritten = expr.strip()
    rewritten = rewritten.replace("!=", " <> ")
    rewritten = re.sub(r"(?<![<>!])=(?!=)", " == ", rewritten)
    rewritten = rewritten.replace("<>", "!=")

    def replace(match):
        name = match.group(0)
        if name in consts:
            return str(consts[name])
        return name

    rewritten = re.sub(r"[A-Za-z_][A-Za-z0-9_]*", replace, rewritten)
    return bool(eval(rewritten, {"__builtins__": {}}, {}))


def preprocess(text, consts=CONSTS):
    """Drop assembler directives and false IF / IFDEF branches."""
    skip = []
    kept = []
    for line in text.splitlines():
        stripped = line.strip()
        upper = stripped.upper()
        if upper.startswith("IFDEF ") or upper.startswith("IFNDEF "):
            name = stripped.split()[1]
            cond = False
            if upper.startswith("IFNDEF "):
                cond = True
            parent = any(skip)
            skip.append(parent or (not cond))
            continue
        if upper.startswith("IF "):
            cond = eval_if(stripped[3:], consts)
            parent = any(skip)
            skip.append(parent or (not cond))
            continue
        if upper == "ELSE":
            if not skip:
                raise SystemExit("ELSE without IF")
            parent = any(skip[:-1])
            skip[-1] = parent or (not skip[-1])
            continue
        if upper.startswith("ENDIF"):
            if not skip:
                raise SystemExit("ENDIF without IF")
            skip.pop()
            continue
        if any(skip):
            continue
        if upper.startswith(("SECTION ", "INCLUDE ", "EXTERN ", "PUBLIC ", "MODULE ")):
            continue
        if upper.startswith("DEFC NEED"):
            continue
        kept.append(line)
    if skip:
        raise SystemExit("unclosed IF")
    return kept


def publish_tx_before_count(lines):
    """Store the TX byte and TxIn before TxCount becomes visible.

    The shipped driver increments the count, enables, then stores the
    byte. A TX interrupt with TIE already set reads that slot and sends
    whatever is still there. The count is the publish. inc (hl) is one
    instruction, and the ISR decrements with dec (hl), also one
    instruction, so the two cannot tear each other. No di/ei around it.
    """
    out = []
    i = 0
    found = False
    while i < len(lines):
        norm = lines[i].strip().lower().replace(" ", "")
        if norm.startswith("ldhl,") and "txcount" in norm and i + 5 < len(lines):
            nxt = [
                lines[i + k].strip().lower().replace(" ", "")
                for k in range(1, 6)
            ]
            if (
                nxt[0] == "di"
                and nxt[1].startswith("inc(hl)")
                and nxt[2].startswith("ldhl,(")
                and "txin" in nxt[2]
                and nxt[3] == "ei"
                and nxt[4].startswith("ld(hl),a")
            ):
                end = None
                for j in range(i + 6, min(i + 24, len(lines))):
                    store = lines[j].strip().lower().replace(" ", "")
                    if store.startswith("ld(") and "txin),hl" in store:
                        end = j
                        break
                if end is None:
                    raise SystemExit("putc TxIn store not found")
                out.append(lines[i + 3])
                out.append("        ld (hl),a")
                out.extend(lines[i + 6:end])
                out.append(lines[end])
                out.append(lines[i])
                out.append("        ; Byte and TxIn are stored. This inc publishes them.")
                out.append("        inc (hl)")
                i = end + 1
                found = True
                continue
        out.append(lines[i])
        i += 1
    if not found:
        raise SystemExit("putc count publish not found")
    return out


def _next_code(norm, start):
    i = start
    while i < len(norm):
        text = norm[i]
        if text and not text.startswith(";"):
            return i
        i += 1
    return None


def brace_rx_pair(lines, mask_entry=True):
    """Hold IFF clear from the status read through the data read.

    A nested entry between those two consumes the byte. The no-byte
    branch already targets the transmit label; that label enables
    first, so the status byte stays in A and the transmitter runs
    enabled. The read path enables once the byte is in L. di across
    the whole service eats a host poll.
    """
    norm = [ln.split(";")[0].strip().lower().replace(" ", "") for ln in lines]
    enable_at = set()
    out = []
    i = 0
    found = 0
    while i < len(lines):
        if norm[i].endswith(":"):
            name = norm[i][:-1]
            out.append(lines[i])
            if name in enable_at:
                out.append("        ei")
                enable_at.remove(name)
            i += 1
            continue
        i1 = _next_code(norm, i + 1)
        i2 = _next_code(norm, i1 + 1) if i1 is not None else None
        if (
            norm[i].startswith("in0a,(stat")
            and i1 is not None
            and i2 is not None
            and norm[i1].startswith("tst")
            and "rdrf" in norm[i1]
            and norm[i2].startswith("jr")
        ):
            if mask_entry or norm[i2].startswith("jrnz,"):
                out.append("        di")
            out.append(lines[i])
            out.append(lines[i1])
            out.append(lines[i2])
            if norm[i2].startswith("jrz,"):
                i3 = _next_code(norm, i2 + 1)
                i4 = _next_code(norm, i3 + 1) if i3 is not None else None
                if (
                    i3 is None
                    or i4 is None
                    or not norm[i3].endswith(":")
                    or not norm[i4].startswith("in0l,(rdr")
                ):
                    raise SystemExit("rx entry shape changed")
                target = lines[i2].split(";")[0].split(",")[-1].strip().lower()
                enable_at.add(target)
                out.append(lines[i3])
                out.append(lines[i4])
                out.append("        ei")
                i = i4 + 1
                found += 1
                continue
            if norm[i2].startswith("jrnz,"):
                i = i2 + 1
                found += 1
                continue
            raise SystemExit(f"rx branch {lines[i2]!r}")
        out.append(lines[i])
        i += 1
    if found != 2:
        raise SystemExit(f"rx brace found {found}, want 2")
    if enable_at:
        raise SystemExit(f"tx enable never landed on {sorted(enable_at)}")
    return out


def pin_8n2(lines):
    """Shipped init is 8N1. Both ports on this board are 115200 8N2.

    The bit clock stays SS_DIV_2 (36864000 / 10 / 2 / 16). The frame
    is the CNTLA mode field. See docs/z88dk-additions.md asci-frame-8n2.
    """
    out = []
    for line in lines:
        line = line.replace("MODE_8N1", "MODE_8N2")
        line = line.replace("8n1", "8n2")
        out.append(line)
    if not any("MODE_8N2" in line for line in out):
        raise SystemExit("init was not retargeted to 8N2")
    return out


def adapt_code(kind, path, consts=CONSTS):
    lines = preprocess(path.read_text(), consts)
    if kind in ("init0", "init1"):
        lines = pin_8n2(lines)
    if kind == "putc1":
        renamed = []
        for line in lines:
            for old, new in PUTC1_RENAME.items():
                line = re.sub(rf"\b{old}\b", new, line)
            renamed.append(line)
        lines = renamed
    if kind in ("putc0", "putc1"):
        lines = publish_tx_before_count(lines)
    if kind in ("int0", "int1"):
        port = "asci0" if kind == "int0" else "asci1"
        out = []
        for line in lines:
            out.append(line)
            if "atomically increment Rx buffer count" in line:
                out.append("        ld a,1")
                out.append(f"        ld ({port}_rx_wake),a")
        # serve is entered with IFF already clear, so the first status
        # read needs no di. The recheck does: the byte path enables.
        lines = brace_rx_pair(out, mask_entry=False)
        # The nucleus entry returns from the interrupt. Drop only the
        # epilogue ei. The brace ei above stays: it ends the status window.
        trimmed = []
        idx = 0
        while idx < len(lines):
            if lines[idx].strip().lower() == "ei":
                nxt = ""
                for follow in lines[idx + 1:idx + 4]:
                    stripped = follow.strip().lower()
                    if stripped and not stripped.startswith(";"):
                        nxt = stripped
                        break
                if nxt == "ret":
                    trimmed.append("        ; ei omitted: nucleus entry owns the return")
                    idx += 1
                    continue
            trimmed.append(lines[idx])
            idx += 1
        lines = trimmed
    body = "\n".join(lines).rstrip() + "\n"
    header = f"; ----- {path} -----\n"
    return header + body


def adapt_data(path, consts=CONSTS):
    lines = preprocess(path.read_text(), consts)
    kept = []
    for line in lines:
        stripped = line.strip()
        upper = stripped.upper()
        if upper.startswith("ALIGN ") or stripped.upper().startswith("DEFS "):
            continue
        if "DEFS " in upper:
            continue
        if stripped.startswith(";") and "pad to next" in stripped:
            continue
        if not stripped:
            continue
        kept.append(line)
    if not any("defb" in line.lower() or "defw" in line.lower() for line in kept):
        raise SystemExit(f"no control bytes in {path}")
    header = f"; ----- {path} (buffers placed by the image) -----\n"
    return header + "\n".join(kept).rstrip() + "\n"


def write_asci(build, config_text):
    consts = PRODUCT_CONSTS if build.name == "product" else CONSTS
    parts = [
        "; Generated from the z88dk SCZ180 ASCI driver. Do not edit.\n",
        "; Gaps: docs/z88dk-additions.md asci-rx-wake, asci-isr-return,\n",
        "; asci-buffer-org, asci-frame-8n2. Wake flags are the store added after a ring write.\n",
        "\n",
        "\n".join(extract_defc(config_text, ASCI_NEEDED, consts)),
        "\n\n",
    ]
    for path in DATA_FILES:
        parts.append(adapt_data(path, consts))
        parts.append("\n")
    for kind, path in CODE_FILES:
        parts.append(adapt_code(kind, path, consts))
        parts.append("\n")
    text = "".join(parts)
    if "asci0_rx_wake" not in text or "asci1_rx_wake" not in text:
        raise SystemExit("wake flag store missing")
    if "asm_asci0_interrupt" not in text or "asm_asci1_interrupt" not in text:
        raise SystemExit("ASCI interrupt body missing")
    if "ei omitted: nucleus entry owns the return" not in text:
        raise SystemExit("ASCI interrupt epilogue was not retargeted")
    if "MODE_8N2" not in text or "MODE_8N1" in text:
        raise SystemExit("ASCI frame was not pinned to 8N2")
    (build / "asci.inc").write_text(text)
    print(f"wrote {build / 'asci.inc'} ({len(text.splitlines())} lines)")


_cpm_ide = os.environ.get("CPM_IDE", "")
if not _cpm_ide:
    raise SystemExit(
        "Set CPM_IDE to a CPM-IDE checkout. "
        "Example: CPM_IDE=$HOME/src/CPM-IDE"
    )
CPM_BDOS = pathlib.Path(_cpm_ide) / "common/cpm22bdos.asm"

# Inclusive line numbers. The character path and the editor stay in the
# user bank. The disk ROM is the two ranges around ed_line, which the
# stub calls directly so it is not copied twice.
BDOS_RANGES = (
    ("bdos_fbase.inc", 170, 217, "_cpm_bdos_head", "jp      (hl)"),
    ("bdos_char.inc", 411, 597, "getchar:", "goback:"),
    ("bdos_edit.inc", 2299, 2480, "ed_line:", "jp      outchar"),
)


def extract_range(lines, start, end, head, tail, name):
    chunk = lines[start - 1:end]
    if not chunk:
        raise SystemExit(f"{name}: empty range {start}-{end}")
    if head not in chunk[0]:
        raise SystemExit(f"{name}: line {start} is {chunk[0]!r}, want {head}")
    body = "\n".join(preprocess("\n".join(chunk))).rstrip() + "\n"
    if tail not in body:
        raise SystemExit(f"{name}: {tail!r} not in lines {start}-{end}")
    return body


# CPM-IDE e2d17b2. The fill used to reload A with 0 after `or c`, which
# drops the remaining count when the assembler turns `ld a,0` into
# `xor a`. The store is an immediate 0 so A stays that count. A grown
# size used to wait for a new chain, a full extent, or close. Another
# file drops the one-file cache, and the next write reloads io_size
# from the directory. A stale size makes zero_gap erase the bytes
# written since that size.
FILL_OLD = """\
    xor     a                       ;zero
zg_z:
    ld      (hl+),a                 ;clear one byte and step
    dec     bc                      ;one fewer
    ld      a,b                     ;bytes left
    or      c                       ;Z when the slice is done
    ld      a,0                     ;A stays 0; flags stay from the OR
    jr      nz,zg_z                 ;more of this slice
"""

FILL_NEW = """\
zg_z:
    ld      (hl),0                  ;clear one byte; A is the count
    inc     hl                      ;step
    dec     bc                      ;one fewer
    ld      a,b                     ;bytes left
    or      c                       ;Z when the slice is done
    jr      nz,zg_z                 ;more of this slice
"""

NOTE_OLD = """\
; Size becomes the end of this record when that is past the old size.
; The directory is written when the chain is new, and when a sequential
; write fills an extent. Sync failure is A = 3.
"""

NOTE_NEW = """\
; Size becomes the end of this record when that is past the old size.
; A grown size is published before this call returns. The open cache
; remembers one file. Another file drops io_size, and the next write
; reloads the directory. A stale size makes zero_gap erase every byte
; from that size up to the new record. A rewrite that does not grow
; still waits, except a new chain and a sequential write of CR 127.
; Sync failure is A = 3.
"""

PUBLISH_OLD = """\
    ldi                             ;size byte 3
du_keep:
"""

PUBLISH_NEW = """\
    ldi                             ;size byte 3
    jr      du_do                   ;directory size matches the bytes on disk

du_keep:
"""

FILL_MARK = "    ld      (hl),0                  ;clear one byte; A is the count"
PUBLISH_MARK = "    jr      du_do                   ;directory size matches the bytes on disk"

# CP/M fills a short tail with 1Ah, the text end-of-file mark. The copied
# ROM filled it with 0. TYPE then printed the NULs to the prompt instead
# of stopping at the last byte.
READ_PAD_OLD = """\
    ld      hl,de                   ;DE is just past the copied bytes
    ld      (hl),0                  ;first pad byte
"""
READ_PAD_NEW = """\
    ld      hl,de                   ;DE is just past the copied bytes
    ld      (hl),0x1A               ;first pad byte is the CP/M EOF
"""
ZERO_REC_OLD = """\
xr_z128:
    ld      hl,bdos_rec             ;staged record
    ld      (hl),0                  ;a zero record
    ld      de,hl                   ;source is the zero just stored
    inc     de                      ;rest of the record
    ld      bc,127                  ;127 more zeros
    ldir                            ;clear the record
"""
ZERO_REC_NEW = """\
xr_z128:
    ld      hl,bdos_rec             ;staged record
    ld      (hl),0x1A               ;CP/M EOF record
    ld      de,hl                   ;source is the mark just stored
    inc     de                      ;rest of the record
    ld      bc,127                  ;127 more marks
    ldir                            ;fill the record
"""
READ_PAD_MARK = "    ld      (hl),0x1A               ;first pad byte is the CP/M EOF"
READ_PAD_SRC = "    ld      (hl),$1A                ;first pad byte is Ctrl-Z"
ZERO_REC_SRC = "    ld      (hl),$1A                ;Ctrl-Z fills a record past EOF"


def port_grown_size(disk):
    have_fill = FILL_MARK in disk
    have_pub = PUBLISH_MARK in disk
    if have_fill and have_pub and FILL_OLD not in disk and NOTE_OLD not in disk:
        return disk
    if have_fill or have_pub:
        raise SystemExit("bdos disk port is half-applied")
    if (
        disk.count(FILL_OLD) != 1
        or disk.count(NOTE_OLD) != 1
        or disk.count(PUBLISH_OLD) != 1
    ):
        raise SystemExit("bdos disk port anchors missing or not unique")
    disk = disk.replace(FILL_OLD, FILL_NEW, 1)
    disk = disk.replace(NOTE_OLD, NOTE_NEW, 1)
    disk = disk.replace(PUBLISH_OLD, PUBLISH_NEW, 1)
    if disk.count(FILL_MARK) != 1 or disk.count(PUBLISH_MARK) != 1:
        raise SystemExit("bdos disk port did not land")
    return disk


def port_read_pad(disk):
    """Fill a short tail and a zero record with 1Ah, the CP/M EOF mark.

    The copied ROM used 0. The CCP TYPE loop stops on 1Ah, so a NUL tail
    printed as an empty tail up to the next record. The write gap stays
    0: only the read fill changes.
    """
    if READ_PAD_MARK in disk or (READ_PAD_SRC in disk and ZERO_REC_SRC in disk):
        return disk
    if disk.count(READ_PAD_OLD) != 1 or disk.count(ZERO_REC_OLD) != 1:
        raise SystemExit("bdos read pad anchors missing or not unique")
    disk = disk.replace(READ_PAD_OLD, READ_PAD_NEW, 1)
    disk = disk.replace(ZERO_REC_OLD, ZERO_REC_NEW, 1)
    if disk.count(READ_PAD_MARK) != 1 or disk.count(";CP/M EOF record") != 1:
        raise SystemExit("bdos read pad did not land")
    return disk


# Product DPB is BSH 6, so STAT counts each nonzero word as 8 KB.
# The copied map is one word per 2 KB. A full extent would print 64k.
STAT_2K = """\
    ld      a,e                     ;RC
    or      a                       ;no records: the map stays zero
    jr      z,sy_mv                 ;STAT skips a zero word
    add     a,15                    ;ceil(RC/16)
    rrca
    rrca
    rrca
    rrca
    and     $0F                     ;1..8 words in this extent
    ld      hl,bc                   ;extent number
    add     hl,hl                   ;*2
    add     hl,hl                   ;*4
    add     hl,hl                   ;*8
    inc     hl                      ;1 + extent*8, never 0
    ld      b,a                     ;word count
    ld      de,ent_buf+16           ;allocation map
sy_al:
    ld      a,l                     ;block number, low
    ld      (de+),a                 ;little-endian word
    ld      a,h                     ;block number, high
    ld      (de+),a
    inc     hl                      ;next block number
    djnz    sy_al                   ;one 2 KB block per word
"""
STAT_8K = """\
    ld      a,e                     ;RC
    or      a                       ;no records: the map stays zero
    jr      z,sy_mv                 ;STAT skips a zero word
    add     a,63                    ;ceil(RC/64)
    rrca
    rrca
    rrca
    rrca
    rrca
    rrca
    and     $03                     ;1 or 2 words in this extent
    ld      hl,bc                   ;extent number
    add     hl,hl                   ;*2
    inc     hl                      ;1 + extent*2, never 0
    ld      b,a                     ;word count
    ld      de,ent_buf+16           ;allocation map
sy_al:
    ld      a,l                     ;block number, low
    ld      (de+),a                 ;little-endian word
    ld      a,h                     ;block number, high
    ld      (de+),a
    inc     hl                      ;next block number
    djnz    sy_al                   ;one 8 KB block per word
"""
STAT_8K_MARK = "    djnz    sy_al                   ;one 8 KB block per word"


def port_stat_al(disk):
    """Store one nonzero word per 8 KB of the extent.

    RC 0 leaves the map zero. RC 1..64 is one word. RC 65..128 is two.
    The first word is 1 + extent*2, so STAT does not skip it.
    """
    if STAT_8K_MARK in disk:
        return disk
    if disk.count(STAT_2K) != 1:
        raise SystemExit("bdos STAT map anchor missing or not unique")
    disk = disk.replace(STAT_2K, STAT_8K, 1)
    if disk.count(STAT_8K_MARK) != 1:
        raise SystemExit("bdos STAT map did not land")
    return disk


CKCONSOL_OLD = """\
    cp      CNTRLS                  ;CTRL-S starts a stop/start pair
    jr      nz,ckcon1               ;any other key is buffered
"""

CKCONSOL_NEW = """\
    cp      CNTRLS                  ;CTRL-S starts a stop/start pair
    jr      nz,ckconp               ;CTRL-P is the other console check
"""

CKCON_P_OLD = """\
ckcon1:
    ld      (charbuf),a             ;hold the key for the next read
"""

CKCON_P_NEW = """\
ckconp:
    cp      CNTRLP                  ;CTRL-P toggles the list echo
    jr      nz,ckcon1               ;any other key is buffered
    ld      hl,prtflag
    ld      a,(hl)
    xor     1
    ld      (hl),a
    xor     a                       ;the toggle is consumed
    ret                             ;return not-ready
ckcon1:
    ld      (charbuf),a             ;hold the key for the next read
"""

GETCON_OLD = """\
getcon:
    call    getecho                 ;read and echo
    jr      setstat                 ;status byte is that character
"""

GETCON_NEW = """\
getcon:
    call    getecho                 ;read and echo
    cp      CNTRLP                  ;CTRL-P toggles the list echo
    jr      z,gconp
    cp      CNTRLS                  ;CTRL-S takes its resume key
    jr      z,gcons
    jr      setstat                 ;status byte is that character
gconp:
    ld      hl,prtflag
    ld      a,(hl)
    xor     1
    ld      (hl),a
    jr      getcon
gcons:
    call    getchar
    cp      CNTRLC                  ;CTRL-S CTRL-C warm-boots
    jp      z,wboot
    jr      getcon
"""


def port_input_check(body):
    """Add the manual's console checks to function 1.

    CP/M 2.2 manual 5-11: function 1 checks CTRL-S and CTRL-P. The copied
    DRI entry only echoes, so both bytes were returned as data. Function
    1 now consumes them: CTRL-P flips the list echo, and CTRL-S takes
    the resume key (CTRL-S CTRL-C warm-boots), then reads again. The
    output path gets the same CTRL-P case in ckconsol, which is where
    the manual puts that check for functions 2 and 9. The sourced
    fragment still comes from CPM-IDE; both changes are anchored.
    """
    if "cp      CNTRLP                  ;CTRL-P toggles the list echo" in body:
        return body
    if body.count(CKCONSOL_OLD) != 1 or body.count(CKCON_P_OLD) != 1:
        raise SystemExit("bdos console check anchors missing or not unique")
    if body.count(GETCON_OLD) != 1:
        raise SystemExit("bdos function 1 anchor missing or not unique")
    body = body.replace(CKCONSOL_OLD, CKCONSOL_NEW, 1)
    body = body.replace(CKCON_P_OLD, CKCON_P_NEW, 1)
    body = body.replace(GETCON_OLD, GETCON_NEW, 1)
    if body.count("gconp:") != 1 or body.count("ckconp:") != 1:
        raise SystemExit("bdos console checks did not land")
    return body


def extract_bdos(build):
    lines = CPM_BDOS.read_text().splitlines()
    for name, start, end, head, tail in BDOS_RANGES:
        body = extract_range(lines, start, end, head, tail, name)
        if "rom_enter" in body or "ed_mesg:" in body:
            raise SystemExit(f"{name}: range captured ROM or ed_mesg")
        if name == "bdos_char.inc":
            body = port_input_check(body)
        header = (
            f"; Copied from CPM-IDE common/cpm22bdos.asm lines {start}-{end}.\n"
            "; Do not edit. port_input_check adds the CTRL-P console check.\n"
        )
        (build / name).write_text(header + body)
        print(f"wrote {build / name} ({end - start + 1} lines)")

    disk_head = extract_range(lines, 731, 2292, "romfns:", 'defm    "Select$"', "bdos_disk.inc")
    disk_tail = extract_range(lines, 2482, 4050, "ed_mesg:", "bit7:", "bdos_disk.inc")
    if "defb    $80,$40,$20,$10,$08,$04,$02,$01" not in disk_tail:
        raise SystemExit("bdos disk tail is missing the bit7 mask table")
    externs = (
        "; The ROM calls z88dk classic minifat. Those names are not in the\n"
        "; copied line ranges; the declarations above the ROM are.\n"
        "EXTERN dir_sdi\n"
        "EXTERN dir_next\n"
        "EXTERN dir_create\n"
        "EXTERN dir_zap\n"
        "EXTERN remove_chain\n"
        "EXTERN fat_sync_window\n"
        "EXTERN clst_from_off\n"
        "EXTERN create_chain\n"
        "EXTERN get_fat\n"
        "EXTERN clst2sect\n"
        "EXTERN fat_move_window\n"
        "EXTERN fatwin\n"
        "EXTERN clst_cache_sclust\n"
        "EXTERN dir_ptr\n"
        "EXTERN dir_ofs\n"
        "EXTERN fat_wflag\n"
        "EXTERN fat_winsect\n"
        "EXTERN fat_work\n"
        "EXTERN _cpm_fat_vol\n"
        "EXTERN fat_mount\n"
        "EXTERN _cpm_dir_sclust\n"
        "EXTERN _fat_getfree\n"
    )
    disk = (
        "; Copied from CPM-IDE common/cpm22bdos.asm lines 731-2292 and 2482-4050.\n"
        "; Do not edit. ed_line is the stub's copy, not a second one.\n"
        "; port_grown_size applies CPM-IDE e2d17b2 when this copy is older:\n"
        "; a grown size is published before the write returns, and the\n"
        "; zero_gap fill stores 0 without using A.\n"
        "; port_stat_al stores one word per 8 KB on the product DPB.\n"
        + externs
        + disk_head
        + "\n"
        + disk_tail
    )
    disk = port_grown_size(disk)
    if build.name == "product":
        disk = port_read_pad(disk)
        disk = port_stat_al(disk)
    if "\nfn_reset:" not in disk or "\nfn_size:" not in disk or "\nromfns:" not in disk:
        raise SystemExit("disk ROM fragment is missing romfns, fn_reset, or fn_size")
    if "\ned_line:" in disk:
        raise SystemExit("disk ROM fragment includes a second ed_line")
    (build / "bdos_disk.inc").write_text(disk)
    print(f"wrote {build / 'bdos_disk.inc'} ({len(disk.splitlines())} lines)")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: z88dk_adapt.py BUILD_DIR")
    build = pathlib.Path(sys.argv[1])
    build.mkdir(parents=True, exist_ok=True)
    config_text = CONFIG.read_text()
    write_asci(build, config_text)
    extract_bdos(build)


if __name__ == "__main__":
    main()
