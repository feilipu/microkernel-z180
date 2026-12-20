#!/usr/bin/env python3
# tools/z88dk_link.py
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
"""Link published z88dk modules into the storage-disk and system images.

The image file (system.asm, or proof.asm in a frozen stage) is listed
first so its SECTION order is the link order.
code_bank0, the rings, code_common, code_bdos, the canary, and the
vector table carry an ORG in that file. code_lib, code_driver,
code_clib, code_l, and bss_compiler do not. They append after
code_bank0 because the published sources have no ORG and this tree
does not patch them.

Two assembler passes remain. The storage-disk and system disk.asm files
load FAT_BSS_BYTES, and that immediate is __bss_compiler_size - 1.
The size does not depend on the immediate, so the second pass changes
the word and not the layout.

z88dk-z80asm -b still cannot emit one file for a section that sets
ORG. tools/section_image.py copies those runs into the 64 KB image.
That copy is the only stitch, and it does not choose an address.
"""

import argparse
import os
import pathlib
import re
import subprocess
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import section_image

PACKED = ("code_lib", "code_driver", "code_clib", "code_l", "bss_compiler")

OURS = (
    "code_reset",
    "bss_bank0",
    "code_bank0",
    "code_bdos",
    "data_asci0_rx",
    "data_asci0_tx",
    "data_asci1_rx",
    "data_asci1_tx",
    "data_perf",
    "code_common",
    "data_canary",
    "code_vectors",
)

RINGS = {
    "data_asci0_rx": 0xF000,
    "data_asci0_tx": 0xF100,
    "data_asci1_rx": 0xF200,
    "data_asci1_tx": 0xF300,
}

DISK_MODULES = (
    "libsrc/classic/minifat/fat_bss.asm",
    "libsrc/classic/minifat/z80/fatfs.asm",
    "libsrc/classic/minifat/z80/fat_mount.asm",
    "libsrc/classic/minifat/z80/dir_find.asm",
    "libsrc/classic/minifat/z80/fat_dir_open.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_read_byte.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_write_byte.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_read_block.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_write_block.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_clock.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_cs_lower.asm",
    "libsrc/target/scz180/device/csio/z180/csio_sd_cs_raise.asm",
    "libsrc/l/util/8-8080/l_mirror.asm",
)

DRIVES_MODULES = (
    "libsrc/classic/minifat/fat_bss.asm",
    "libsrc/classic/minifat/z80/fatfs.asm",
    "libsrc/classic/minifat/z80/fat_mount.asm",
    "libsrc/classic/minifat/z80/dir_create.asm",
    "libsrc/classic/minifat/z80/dir_zap.asm",
    "libsrc/classic/minifat/z80/fat_getfree.asm",
)

SETS = {
    "disk": DISK_MODULES,
    "drives": DRIVES_MODULES,
}


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--set", required=True, choices=sorted(SETS))
    parser.add_argument("--here", required=True, type=pathlib.Path)
    parser.add_argument("--build", required=True, type=pathlib.Path)
    parser.add_argument("--root", type=pathlib.Path)
    parser.add_argument("--stem", default="proof")
    parser.add_argument("--ceiling", default=None)
    parser.add_argument("--ceiling-file", type=pathlib.Path)
    parser.add_argument("--ceiling-symbol", default="CCP_ORG")
    parser.add_argument("--ceiling-minus", default="0")
    parser.add_argument("--common-head", default="0xF380")
    parser.add_argument("--ring-base", default=None)
    parser.add_argument("--bank-origin", default="0x400")
    parser.add_argument("--z80asm", default="z88dk-z80asm")
    parser.add_argument(
        "-I",
        "--include",
        action="append",
        default=[],
        type=pathlib.Path,
    )
    args = parser.parse_args()
    if args.root is None:
        value = os.environ.get("Z88DK", "")
        if not value:
            parser.error(
                "Set Z88DK to a z88dk checkout, or pass --root. "
                "Example: Z88DK=$HOME/src/z88dk"
            )
        args.root = pathlib.Path(value)
    return args


def parse_int(text):
    text = text.strip().lower()
    return int(text, 16) if text.startswith("0x") else int(text, 10)


def ceiling_of(args):
    if args.ceiling is not None:
        base = parse_int(args.ceiling)
    elif args.ceiling_file is not None:
        body = args.ceiling_file.read_text()
        match = re.search(
            rf"defc\s+{re.escape(args.ceiling_symbol)}\s*=\s*(\$?[0-9A-Fa-fx]+)",
            body,
        )
        if not match:
            raise SystemExit(
                f"{args.ceiling_file} has no defc {args.ceiling_symbol}"
            )
        raw = match.group(1)
        if raw.startswith("$"):
            base = int(raw[1:], 16)
        else:
            base = parse_int(raw)
    else:
        raise SystemExit("pass --ceiling or --ceiling-file")
    return base - parse_int(args.ceiling_minus)


def assemble(args, modules, fat_bytes, out_bin):
    root = args.root
    includes = [
        "-I.",
        f"-I{args.build}",
        *[f"-I{inc.resolve()}" for inc in args.include],
        f"-I{root / 'libsrc/classic/minifat/z80'}",
        f"-I{root / 'libsrc/target/scz180/obj'}",
        f"-I{root / 'libsrc'}",
    ]
    cmd = [
        args.z80asm,
        "-mz180",
        "-b",
        "-m",
        "-s",
        f"-DFAT_BSS_BYTES={fat_bytes}",
        *includes,
        f"-O{args.build}",
        f"-o{out_bin}",
        str(args.here / f"{args.stem}.asm"),
        *[str(root / rel) for rel in modules],
        str(args.build / "bss_end.asm"),
    ]
    proc = subprocess.run(
        cmd,
        cwd=args.here,
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0 or proc.stderr.strip():
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise SystemExit(f"z88dk-z80asm failed ({proc.returncode})")
    return proc.stdout


def clear_bins(build, stem):
    for path in build.glob(f"{stem}*.bin"):
        path.unlink()


def sections_from(build, stem):
    records = section_image.load_records(build / f"{stem}.map")
    return section_image.sections_of(records)


def check_layout(sections, ceiling, ccp, common_head, ring_base, bank_origin):
    allowed = set(OURS) | set(PACKED)
    for name, info in sections.items():
        if info["size"] == 0 and name in PACKED:
            continue
        if info["size"] == 0:
            continue
        if name == "rodata_lib" or name == "code_flash" or name == "code_bios":
            continue
        if name not in allowed:
            raise SystemExit(
                f"unexpected section {name} size {info['size']:#x} "
                f"at {info['head']:#x}"
            )
    reset = sections.get("code_reset")
    if reset is None or reset["head"] != 0 or reset["tail"] > 0x200:
        raise SystemExit(f"code_reset is {reset}")
    bss = sections.get("bss_bank0")
    if bss is None or bss["head"] != 0x200 or bss["tail"] != 0x400:
        raise SystemExit(f"bss_bank0 is {bss}")
    bank = sections.get("code_bank0")
    if bank is None or bank["head"] != bank_origin or bank["size"] == 0:
        raise SystemExit(f"code_bank0 is {bank}")
    cursor = bank["tail"]
    for name in PACKED:
        info = sections.get(name)
        if info is None:
            continue
        if info["head"] != cursor:
            raise SystemExit(
                f"{name} head {info['head']:#x}, pack cursor {cursor:#x}"
            )
        cursor = info["tail"]
    if cursor > ceiling:
        raise SystemExit(f"packed library ends at {cursor:#x}, ceiling is {ceiling:#x}")
    rd = sections.get("rodata_lib")
    if rd is not None and rd["size"] != 0:
        if rd["head"] != 0xE000 or rd["tail"] != 0xE900:
            raise SystemExit(
                f"rodata_lib is {rd['head']:#x}..{rd['tail']:#x}, "
                "expected 0xe000..0xe900"
            )
        if cursor > rd["head"]:
            raise SystemExit(
                f"packed library ends at {cursor:#x}, CCP is at {rd['head']:#x}"
            )
    rings = dict(RINGS)
    if ring_base is not None:
        tx = (ring_base + 0x100) & ~0xFF
        rings = {
            "data_asci0_rx": ring_base,
            "data_asci0_tx": tx,
            "data_asci1_rx": tx + 0x100,
            "data_asci1_tx": tx + 0x200,
        }
    for name, addr in rings.items():
        info = sections.get(name)
        if info is None or info["head"] != addr:
            raise SystemExit(f"{name} is {info}")
    perf = sections.get("data_perf")
    if perf is not None and perf["size"] != 0:
        if perf["head"] != 0xFC80 or perf["tail"] > 0xFD00:
            raise SystemExit(
                f"data_perf is {perf['head']:#x}..{perf['tail']:#x}"
            )
    common = sections.get("code_common")
    if common is None or common["head"] != common_head or common["tail"] > 0xFF5F:
        raise SystemExit(f"code_common is {common}")
    if (
        ring_base is not None
        and ring_base >= common["head"]
        and common["tail"] > ring_base
    ):
        raise SystemExit(
            f"code_common ends at {common['tail']:#x}, "
            f"rings start at {ring_base:#x}"
        )
    canary = sections.get("data_canary")
    if canary is None or canary["head"] != 0xFF5F or canary["size"] != 1:
        raise SystemExit(f"data_canary is {canary}")
    vectors = sections.get("code_vectors")
    if vectors is None or vectors["head"] != 0xFFE0 or vectors["tail"] != 0x10000:
        raise SystemExit(f"code_vectors is {vectors}")
    flash = sections.get("code_flash")
    if flash is not None and flash["size"] != 0:
        if flash["head"] != 0xFB00 or flash["tail"] > 0xFF5F:
            raise SystemExit(f"code_flash is {flash}")
    bios = sections.get("code_bios")
    if bios is not None and bios["size"] != 0:
        if bios["head"] != 0xFF00 or bios["tail"] > 0xFF5F:
            raise SystemExit(f"code_bios is {bios}")
    if ccp is not None:
        bdos = sections.get("code_bdos")
        if bdos is None or bdos["head"] != ccp or bdos["tail"] != 0xF000:
            raise SystemExit(f"code_bdos is {bdos}, CCP_ORG is {ccp:#x}")


def main():
    args = parse_args()
    args.here = args.here.resolve()
    args.build = args.build.resolve()
    args.root = args.root.resolve()
    args.build.mkdir(parents=True, exist_ok=True)
    modules = SETS[args.set]
    for rel in modules:
        path = args.root / rel
        if not path.is_file():
            raise SystemExit(f"missing z88dk source {path}")
    ceiling = ceiling_of(args)
    ccp = None
    if args.ceiling_file is not None:
        ccp = ceiling + parse_int(args.ceiling_minus)

    (args.build / "bss_end.asm").write_text(
        "SECTION bss_compiler\n"
        "PUBLIC fat_bss_end\n"
        "fat_bss_end:\n"
    )
    out_bin = args.build / f"{args.stem}.bin"
    map_path = args.build / f"{args.stem}.map"

    clear_bins(args.build, args.stem)
    assemble(args, modules, 0, out_bin)
    if not map_path.is_file():
        raise SystemExit(f"missing {map_path}")
    first = sections_from(args.build, args.stem)
    bss = first.get("bss_compiler")
    if bss is None or bss["size"] < 2:
        raise SystemExit(f"bss_compiler missing in pass 1: {bss}")
    fat_bytes = bss["size"] - 1

    clear_bins(args.build, args.stem)
    assemble(args, modules, fat_bytes, out_bin)
    second = sections_from(args.build, args.stem)
    bss2 = second.get("bss_compiler")
    if bss2 is None or bss2["size"] != bss["size"]:
        raise SystemExit(
            f"bss size changed between passes: {bss['size']:#x} then "
            f"{None if bss2 is None else bss2['size']:#x}"
        )
    common_head = parse_int(args.common_head)
    ring_base = None if args.ring_base is None else parse_int(args.ring_base)
    bank_origin = parse_int(args.bank_origin)
    check_layout(second, ceiling, ccp, common_head, ring_base, bank_origin)
    rings = dict(RINGS)
    if ring_base is not None:
        tx = (ring_base + 0x100) & ~0xFF
        rings = {
            "data_asci0_rx": ring_base,
            "data_asci0_tx": tx,
            "data_asci1_rx": tx + 0x100,
            "data_asci1_tx": tx + 0x200,
        }
    ats = [
        ("code_reset", 0),
        ("bss_bank0", 0x200),
        ("code_bank0", bank_origin),
        *rings.items(),
        ("code_common", common_head),
        ("data_canary", 0xFF5F),
        ("code_vectors", 0xFFE0),
    ]
    if second.get("data_perf", {}).get("size"):
        ats.append(("data_perf", 0xFC80))
    tails = [("code_vectors", 0x10000), ("bss_bank0", 0x400)]
    if ccp is not None:
        ats.append(("code_bdos", ccp))
        tails.append(("code_bdos", 0xF000))
    rd = second.get("rodata_lib")
    if rd is not None and rd["size"] != 0:
        ats.append(("rodata_lib", 0xE000))
        tails.append(("rodata_lib", 0xE900))
    bios = second.get("code_bios")
    if bios is not None and bios["size"] != 0:
        ats.append(("code_bios", 0xFF00))
    image, _sections = section_image.build_image(
        args.build, args.stem, 65536, ats, tails, [("code_reset", 0x200)]
    )
    out_bin.write_bytes(image)

    print("z88dk-z80asm -mz180")
    for rel in modules:
        print(rel)
    print(
        f"ceiling={ceiling:#06x} fat_bss_bytes={fat_bytes} "
        f"image={len(image)}"
    )


if __name__ == "__main__":
    main()
