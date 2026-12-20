#!/usr/bin/env python3
# tools/adapt/cpm_personality.py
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
"""Adapt the shipped z88dk ASCI drivers into one includable fragment.

The sources stay in the z88dk tree. This writes asci.inc under the build
directory. Ring control bytes are the data files' initialisers. The
interrupt, getc, putc, and init bodies are copied. Two additions, both
required because the nucleus owns the vector:

- after a byte is stored, set asci0_rx_wake or asci1_rx_wake
- the interrupt epilogue is ret, not ei/ret; the entry that called the
  top half returns from the interrupt

Those edits are the gaps asci-rx-wake, asci-isr-return, and
asci-buffer-org in docs/z88dk-additions.md.

ASCI1 putc's local labels are prefixed so both ports can live in one module.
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

NEEDED = {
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


def extract_defc(text):
    out = []
    for match in re.finditer(
        r"^[ \t]*defc[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*([^;\n]+)",
        text,
        re.M,
    ):
        name = match.group(1)
        if name in NEEDED:
            expr = match.group(2).strip()
            out.append(f"defc {name} = {expr}")
    missing = NEEDED - {line.split()[1] for line in out}
    if missing:
        raise SystemExit(f"config is missing {sorted(missing)}")
    return out


def eval_if(expr):
    rewritten = expr.strip()
    rewritten = rewritten.replace("!=", " <> ")
    rewritten = re.sub(r"(?<![<>!])=(?!=)", " == ", rewritten)
    rewritten = rewritten.replace("<>", "!=")

    def replace(match):
        name = match.group(0)
        if name in CONSTS:
            return str(CONSTS[name])
        return name

    rewritten = re.sub(r"[A-Za-z_][A-Za-z0-9_]*", replace, rewritten)
    return bool(eval(rewritten, {"__builtins__": {}}, {}))


def preprocess(text):
    """Drop assembler directives and false IF branches."""
    skip = []
    kept = []
    for line in text.splitlines():
        stripped = line.strip()
        upper = stripped.upper()
        if upper.startswith("IF "):
            cond = eval_if(stripped[3:])
            skip.append((not cond) or any(skip))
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


def brace_rx_pair(lines):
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


def adapt_code(kind, path):
    lines = preprocess(path.read_text())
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
                out.append(f"        ld a,1")
                out.append(f"        ld ({port}_rx_wake),a")
        lines = brace_rx_pair(out)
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
    header = f"; ----- {path.relative_to(Z88DK)} -----\n"
    return header + body


def adapt_data(path):
    """Keep the control-byte initialisers. Buffers are placed by the image."""
    lines = preprocess(path.read_text())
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
    header = f"; ----- {path.relative_to(Z88DK)} (buffers placed at 0xF000) -----\n"
    return header + "\n".join(kept).rstrip() + "\n"


_cpm_ide = os.environ.get("CPM_IDE", "")
if not _cpm_ide:
    raise SystemExit(
        "Set CPM_IDE to a CPM-IDE checkout. "
        "Example: CPM_IDE=$HOME/src/CPM-IDE"
    )
CPM_BDOS = pathlib.Path(_cpm_ide) / "common/cpm22bdos.asm"

# Inclusive line numbers in cpm22bdos.asm. The character path, the serial
# header through fbase, and the line editor. The disk half is not extracted.
BDOS_RANGES = (
    ("bdos_fbase.inc", 170, 217, "_cpm_bdos_head", "jp      (hl)"),
    ("bdos_char.inc", 411, 597, "getchar:", "goback:"),
    ("bdos_edit.inc", 2278, 2459, "ed_line:", "jp      outchar"),
)


def extract_bdos(build):
    text = CPM_BDOS.read_text()
    lines = text.splitlines()
    for name, start, end, head, tail in BDOS_RANGES:
        chunk = lines[start - 1:end]
        if not chunk:
            raise SystemExit(f"{name}: empty range {start}-{end}")
        if head not in chunk[0]:
            raise SystemExit(f"{name}: line {start} is {chunk[0]!r}, want {head}")
        body = "\n".join(chunk).rstrip() + "\n"
        if tail not in body:
            raise SystemExit(f"{name}: {tail!r} not in lines {start}-{end}")
        if "rom_enter" in body or "ed_mesg:" in body:
            raise SystemExit(f"{name}: range captured ROM or ed_mesg")
        header = (
            f"; Copied from CPM-IDE common/cpm22bdos.asm lines {start}-{end}.\n"
            "; Do not edit. Disk functions are not in this fragment.\n"
        )
        (build / name).write_text(header + body)
        print(f"wrote {build / name} ({len(chunk)} lines)")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: z88dk_adapt.py BUILD_DIR")
    build = pathlib.Path(sys.argv[1])
    build.mkdir(parents=True, exist_ok=True)
    extract_bdos(build)
    parts = [
        "; Generated from the z88dk SCZ180 ASCI driver. Do not edit.\n",
        "; Source of the adaptation: tools/adapt/cpm_personality.py\n",
        "; Gaps: docs/z88dk-additions.md asci-rx-wake, asci-isr-return,\n",
        "; asci-buffer-org, asci-frame-8n2. Wake flags are the store added after a ring write.\n",
        "\n",
    ]
    parts.append("\n".join(extract_defc(CONFIG.read_text())))
    parts.append("\n\n")
    for path in DATA_FILES:
        parts.append(adapt_data(path))
        parts.append("\n")
    for kind, path in CODE_FILES:
        parts.append(adapt_code(kind, path))
        parts.append("\n")
    text = "".join(parts)
    if "asci0_rx_wake" not in text or "asci1_rx_wake" not in text:
        raise SystemExit("wake flag store missing")
    if "asm_asci0_getc" not in text or "asm_asci0_putc" not in text:
        raise SystemExit("getc or putc missing")
    if "asm_asci0_interrupt" not in text or "asm_asci1_interrupt" not in text:
        raise SystemExit("interrupt body missing")
    if "MODE_8N2" not in text or "MODE_8N1" in text:
        raise SystemExit("ASCI frame was not pinned to 8N2")
    (build / "asci.inc").write_text(text)
    print(f"wrote {build / 'asci.inc'} ({len(text.splitlines())} lines)")


if __name__ == "__main__":
    main()
