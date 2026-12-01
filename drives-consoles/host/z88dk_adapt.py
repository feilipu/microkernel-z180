#!/usr/bin/env python3
"""Adapt the shipped drivers into includable fragments.

ASCI comes from the z88dk SCZ180 driver, the same way increment 7
does: wake flag after a received byte, interrupt epilogue is ret.
CSI/O comes from z88dk csio_sd_*.asm plus l_mirror. Mini-FAT comes
from CPM-IDE common/fatfs.asm and fat_bss.asm with the section
directives removed so one image can include them.

diskio_sd.c is patched, not compiled. The running card wait is
sdtime.asm. The C file records the same constants: 1024 and 256 PRT
ticks, and a bounded wait_ready that returns STA_NODISK.
"""

import pathlib
import re
import sys

Z88DK = pathlib.Path("/home/phillip/src/z88dk")
ASCI = Z88DK / "libsrc/target/scz180/device/asci/z180"
Z180 = Z88DK / "libsrc/arch/z180/z180"
CSIO = Z88DK / "libsrc/target/scz180/device/csio/z180"
CONFIG = Z88DK / "libsrc/target/scz180/config_scz180_public.inc"
MIRROR = Z88DK / "libsrc/l/util/8-8080/l_mirror.asm"
FATFS = pathlib.Path("/home/phillip/src/CPM-IDE/common/fatfs.asm")
FATBSS = pathlib.Path("/home/phillip/src/CPM-IDE/common/fat_bss.asm")
DISKIO = pathlib.Path("/home/phillip/src/z88dk-libraries/diskio_sd/source/diskio_sd.c")

CONSTS = {
    "__ASCI0_RX_SIZE": 0x100,
    "__ASCI0_RX_FULLISH": 0xF0,
    "__ASCI0_RX_EMPTYISH": 0x08,
    "__ASCI0_TX_SIZE": 0x80,
    "__ASCI1_RX_SIZE": 0x100,
    "__ASCI1_TX_SIZE": 0x80,
}

ASCI_NEEDED = {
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

SD_NEEDED = {
    "CNTR", "TRDR", "__IO_SYSTEM",
    "CNTR_EF", "CNTR_EIE", "CNTR_RE", "CNTR_TE",
    "CNTR_SS_MASK", "CNTR_SS_DIV_160", "CNTR_SS_DIV_20",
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

SD_FILES = [
    ("rdb", CSIO / "csio_sd_read_byte.asm"),
    ("wrb", CSIO / "csio_sd_write_byte.asm"),
    ("rdk", CSIO / "csio_sd_read_block.asm"),
    ("wrk", CSIO / "csio_sd_write_block.asm"),
    ("clk", CSIO / "csio_sd_clock.asm"),
    ("csl", CSIO / "csio_sd_cs_lower.asm"),
    ("csr", CSIO / "csio_sd_cs_raise.asm"),
    ("mir", MIRROR),
]

PUTC1_RENAME = {
    "put_buffer_tx_ei": "asci1_put_buffer_tx_ei",
    "put_buffer_tx": "asci1_put_buffer_tx",
    "clean_up_tx": "asci1_clean_up_tx",
}

WAIT_READY_OLD = """static
BYTE wait_ready (uint8_t want_ff)
{
    uint8_t b;

    while(true){
        b = sd_read_byte();
        if(want_ff){
            if(b == 0xFF) break;
        }else{
            if(b != 0xFF) break;
        }
    }
    return b;
}"""

WAIT_READY_NEW = """static
BYTE wait_ready (uint8_t want_ff)
{
    uint8_t b;
    uint16_t deadline;

    /* 4 seconds at the 256 Hz nucleus tick. A pulled card returns
       STA_NODISK instead of spinning on 0x00 forever. */
    deadline = prt_ticks + 1024;
    for (;;) {
        b = sd_read_byte();
        if (want_ff) {
            if (b == 0xFF) break;
        } else {
            if (b != 0xFF) break;
        }
        if ((uint16_t)(prt_ticks - deadline) < 0x8000u) {
            Stat |= STA_NODISK;
            return 0;
        }
    }
    return b;
}"""


def extract_defc(text, needed):
    out = []
    for match in re.finditer(
        r"^[ \t]*defc[ \t]+([A-Za-z_][A-Za-z0-9_]*)[ \t]*=[ \t]*([^;\n]+)",
        text,
        re.M,
    ):
        name = match.group(1)
        if name in needed:
            expr = match.group(2).strip()
            out.append(f"defc {name} = {expr}")
    found = {line.split()[1] for line in out}
    missing = needed - found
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
            cond = eval_if(stripped[3:])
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


def scope_sd_file(lines, tag):
    """asm_sd_* becomes a global entry. Other dotted names are local to
    the whole image, so prefix them or read_byte and read_block both
    define sd_read_wait."""
    names = []
    for line in lines:
        match = re.fullmatch(r"\.([A-Za-z_][A-Za-z0-9_]*)", line.strip())
        if match and not match.group(1).startswith("asm_sd_"):
            names.append(match.group(1))
    names.sort(key=len, reverse=True)
    out = []
    for line in lines:
        stripped = line.strip()
        match = re.fullmatch(r"\.asm_sd_[A-Za-z0-9_]+", stripped)
        if match:
            out.append(stripped[1:] + ":")
            continue
        for name in names:
            line = re.sub(rf"\b{name}\b", f"{tag}_{name}", line)
        out.append(line)
    return out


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
                out.append("        ld a,1")
                out.append(f"        ld ({port}_rx_wake),a")
        trimmed = []
        for line in out:
            if line.strip().lower() == "ei":
                trimmed.append("        ; ei omitted: nucleus entry owns the return")
                continue
            trimmed.append(line)
        lines = trimmed
    body = "\n".join(lines).rstrip() + "\n"
    header = f"; ----- {path} -----\n"
    return header + body


def adapt_data(path):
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
    header = f"; ----- {path} (buffers placed by the image) -----\n"
    return header + "\n".join(kept).rstrip() + "\n"


def write_asci(build, config_text):
    parts = [
        "; Generated from the z88dk SCZ180 ASCI driver. Do not edit.\n",
        "; Wake flags are the one store added after a ring write.\n",
        "\n",
        "\n".join(extract_defc(config_text, ASCI_NEEDED)),
        "\n\n",
    ]
    for path in DATA_FILES:
        parts.append(adapt_data(path))
        parts.append("\n")
    for kind, path in CODE_FILES:
        parts.append(adapt_code(kind, path))
        parts.append("\n")
    text = "".join(parts)
    if "asci0_rx_wake" not in text or "asci1_rx_wake" not in text:
        raise SystemExit("wake flag store missing")
    if "asm_asci0_interrupt" not in text or "asm_asci1_interrupt" not in text:
        raise SystemExit("ASCI interrupt body missing")
    if "ei omitted: nucleus entry owns the return" not in text:
        raise SystemExit("ASCI interrupt epilogue was not retargeted")
    (build / "asci.inc").write_text(text)
    print(f"wrote {build / 'asci.inc'} ({len(text.splitlines())} lines)")


def write_sdio(build, config_text):
    parts = [
        "; Generated from z88dk csio_sd and l_mirror. Do not edit.\n",
        "; asm_sd_* is the shipped CSI/O. The card wait is sdtime.asm.\n",
        "\n",
        "\n".join(extract_defc(config_text, SD_NEEDED)),
        "\n\n",
    ]
    for tag, path in SD_FILES:
        lines = scope_sd_file(preprocess(path.read_text()), tag)
        parts.append(f"; ----- {path} -----\n")
        parts.append("\n".join(lines).rstrip() + "\n\n")
    text = "".join(parts)
    for name in (
        "asm_sd_read_byte:",
        "asm_sd_write_byte:",
        "asm_sd_read_block:",
        "asm_sd_write_block:",
        "l_mirror:",
    ):
        if name not in text:
            raise SystemExit(f"sdio missing {name}")
    (build / "sdio.inc").write_text(text)
    print(f"wrote {build / 'sdio.inc'} ({len(text.splitlines())} lines)")


def write_fat(build):
    fat_lines = preprocess(FATFS.read_text())
    fat = (
        "; Generated from CPM-IDE common/fatfs.asm. Do not edit.\n"
        "; Section directives are removed so the bank image can include it.\n\n"
        + "\n".join(fat_lines).rstrip()
        + "\n"
    )
    if "fat_mount:" not in fat or "dir_find:" not in fat or "clst2sect:" not in fat:
        raise SystemExit("fatfs fragment is missing mount, dir_find, or clst2sect")
    if "\nSECTION " in fat or "\nPUBLIC " in fat or "\nEXTERN " in fat:
        raise SystemExit("fatfs fragment still has a section directive")
    (build / "fatfs.inc").write_text(fat)
    print(f"wrote {build / 'fatfs.inc'} ({len(fat.splitlines())} lines)")

    bss_lines = preprocess(FATBSS.read_text())
    if not any("_cpm_dir_sclust" in line for line in bss_lines):
        raise SystemExit("fat bss is missing _cpm_dir_sclust")
    bss = (
        "; Generated from CPM-IDE common/fat_bss.asm. Do not edit.\n"
        "; fat_bss_end is the byte after the block so disk_clear can zero it.\n\n"
        + "\n".join(bss_lines).rstrip()
        + "\n\nfat_bss_end:\n"
    )
    (build / "fatbss.inc").write_text(bss)
    print(f"wrote {build / 'fatbss.inc'} ({len(bss.splitlines())} lines)")


def write_diskio(build):
    src = DISKIO.read_text()
    if "endTime += 200" not in src:
        raise SystemExit("upstream diskio_sd.c lost the 4 second HBIOS add")
    if src.count("endTime += 50") != 3:
        raise SystemExit("upstream diskio_sd.c lost an endTime += 50")
    if WAIT_READY_OLD not in src:
        raise SystemExit("upstream wait_ready is no longer while(true)")
    if src.count("hbios( BF_SYSGET<<8|BF_SYSGET_TIMER )") != 8:
        raise SystemExit("upstream hbios timer call count changed")
    text = src.replace(
        "#include <arch/hbios.h>         /* HBIOS I/O functions for timers */\n",
        "/* Timer reads below use prt_ticks, the 256 Hz nucleus tick. */\n"
        "extern volatile uint16_t prt_ticks;\n",
    )
    text = text.replace(WAIT_READY_OLD, WAIT_READY_NEW)
    text = text.replace("hbios( BF_SYSGET<<8|BF_SYSGET_TIMER )", "prt_ticks")
    text = text.replace("endTime += 200;", "endTime += 1024;")
    text = text.replace("endTime += 50;", "endTime += 256;")
    if "hbios" in text or "while(true)" in text or "while (true)" in text:
        raise SystemExit("patched diskio_sd.c still has hbios or while(true)")
    if text.count("+= 1024") != 1 or text.count("+= 256") != 3:
        raise SystemExit("patched diskio_sd.c timeout counts are wrong")
    if "prt_ticks" not in text or "STA_NODISK" not in text:
        raise SystemExit("patched diskio_sd.c lost the tick or the card error")
    (build / "diskio_sd.c").write_text(text)
    print(f"wrote {build / 'diskio_sd.c'}")


def write_sdconst(build):
    text = (
        "; Generated tick scale. 256 Hz nucleus tick.\n"
        "; 4 seconds is 1024 ticks. 1 second is 256 ticks.\n"
        "; ERR_CARD_REMOVED is STA_NODISK from diskio_sd.h.\n"
        "defc SD_TICKS_4S       = 1024\n"
        "defc SD_TICKS_1S        = 256\n"
        "defc ERR_CARD_REMOVED   = 0x02\n"
    )
    (build / "sdconst.inc").write_text(text)
    print(f"wrote {build / 'sdconst.inc'}")


CPM_BDOS = pathlib.Path("/home/phillip/src/CPM-IDE/common/cpm22bdos.asm")

# Inclusive line numbers. The character path and the editor stay in the
# user bank. The disk ROM is the two ranges around ed_line, which the
# stub calls directly so it is not copied twice.
BDOS_RANGES = (
    ("bdos_fbase.inc", 170, 217, "_cpm_bdos_head", "jp      (hl)"),
    ("bdos_char.inc", 411, 597, "getchar:", "goback:"),
    ("bdos_edit.inc", 2278, 2459, "ed_line:", "jp      outchar"),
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


def extract_bdos(build):
    lines = CPM_BDOS.read_text().splitlines()
    for name, start, end, head, tail in BDOS_RANGES:
        body = extract_range(lines, start, end, head, tail, name)
        if "rom_enter" in body or "ed_mesg:" in body:
            raise SystemExit(f"{name}: range captured ROM or ed_mesg")
        header = (
            f"; Copied from CPM-IDE common/cpm22bdos.asm lines {start}-{end}.\n"
            "; Do not edit.\n"
        )
        (build / name).write_text(header + body)
        print(f"wrote {build / name} ({end - start + 1} lines)")

    disk_head = extract_range(lines, 731, 2271, "romfns:", 'defm    "Select$"', "bdos_disk.inc")
    disk_tail = extract_range(lines, 2461, 4024, "ed_mesg:", "bit7:", "bdos_disk.inc")
    disk = (
        "; Copied from CPM-IDE common/cpm22bdos.asm lines 731-2271 and 2461-4024.\n"
        "; Do not edit. ed_line is the stub's copy, not a second one.\n"
        + disk_head
        + "\n"
        + disk_tail
    )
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
    write_sdconst(build)
    write_asci(build, config_text)
    write_sdio(build, config_text)
    write_fat(build)
    write_diskio(build)
    extract_bdos(build)


if __name__ == "__main__":
    main()
