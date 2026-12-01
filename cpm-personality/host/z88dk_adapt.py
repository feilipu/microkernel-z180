#!/usr/bin/env python3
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

import pathlib
import re
import sys

Z88DK = pathlib.Path("/home/phillip/src/z88dk")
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
    "CNTLA0_RE", "CNTLA0_TE", "CNTLA0_RTS0", "CNTLA0_EFR", "CNTLA0_MODE_8N1",
    "CNTLA1_RE", "CNTLA1_TE", "CNTLA1_EFR", "CNTLA1_MODE_8N1",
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


def adapt_code(kind, path):
    lines = preprocess(path.read_text())
    if kind == "putc1":
        renamed = []
        for line in lines:
            for old, new in PUTC1_RENAME.items():
                line = re.sub(rf"\b{old}\b", new, line)
            renamed.append(line)
        lines = renamed
    if kind in ("int0", "int1"):
        port = "asci0" if kind == "int0" else "asci1"
        out = []
        for line in lines:
            out.append(line)
            if "atomically increment Rx buffer count" in line:
                out.append(f"        ld a,1")
                out.append(f"        ld ({port}_rx_wake),a")
        # The nucleus entry returns from the interrupt. Drop the driver's ei.
        trimmed = []
        for line in out:
            if line.strip().lower() == "ei":
                trimmed.append("        ; ei omitted: nucleus entry owns the return")
                continue
            trimmed.append(line)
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


CPM_BDOS = pathlib.Path("/home/phillip/src/CPM-IDE/common/cpm22bdos.asm")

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
        "; Source of the adaptation: cpm-personality/host/z88dk_adapt.py\n",
        "; Gaps: docs/z88dk-additions.md asci-rx-wake, asci-isr-return,\n",
        "; asci-buffer-org. Wake flags are the store added after a ring write.\n",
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
    (build / "asci.inc").write_text(text)
    print(f"wrote {build / 'asci.inc'} ({len(text.splitlines())} lines)")


if __name__ == "__main__":
    main()
