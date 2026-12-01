#!/usr/bin/env python3
"""Link published z88dk modules into a flat 64 KB image.

z88dk-z80asm -b writes one binary per contiguous section run, and a
zero-length combined binary when more than one section is present.
This script places the library sections from a measured pass, links
again, and stitches those runs into proof.bin. The z88dk tree is only
read. Objects land under the build directory (-O).

The sections whose ORG lives in proof.asm are code_reset, code_lib,
code_common, and (drives) code_bdos. $ in that file is the origin of
the section that contains the expression, so those ORGs stay there.
"""

import argparse
import pathlib
import re
import subprocess
import sys

Z88DK_DEFAULT = pathlib.Path("/home/phillip/src/z88dk")

# Order is the pack order after code_lib. An empty section is not placed.
PACKED = ("code_driver", "code_l", "bss_compiler")

# ORG is in proof.asm. The link script must not emit a second one.
ANCHORED = ("code_reset", "code_lib", "code_common", "code_bdos")

# Pass 1 keeps each packed section in its own slot so its size is not
# absorbed into code_lib. The slots sit in the gap under the ceiling.
SLOT = {
    "code_driver": 0x200,
    "code_l": 0x40,
    "bss_compiler": 0x400,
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
    parser.add_argument("--root", type=pathlib.Path, default=Z88DK_DEFAULT)
    parser.add_argument("--stem", default="proof")
    parser.add_argument("--ceiling", default=None)
    parser.add_argument("--ceiling-file", type=pathlib.Path)
    parser.add_argument("--ceiling-symbol", default="CCP_ORG")
    parser.add_argument("--ceiling-minus", default="0")
    parser.add_argument("--z80asm", default="z88dk-z80asm")
    return parser.parse_args()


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


def load_map(path):
    syms = {}
    for line in path.read_text().splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
            try:
                syms[parts[0]] = int(parts[2][1:], 16)
            except ValueError:
                pass
    return syms


def sections_of(syms):
    found = {}
    for name, value in syms.items():
        if not name.startswith("__"):
            continue
        for suffix in ("_head", "_size", "_tail"):
            if name.endswith(suffix) and name != f"__{suffix[1:]}":
                sec = name[2 : -len(suffix)]
                if sec:
                    found.setdefault(sec, {})[suffix[1:]] = value
    out = {}
    for name, info in found.items():
        if set(info) != {"head", "size", "tail"}:
            continue
        if info["tail"] != info["head"] + info["size"]:
            raise SystemExit(
                f"{name} head {info['head']:#x} size {info['size']:#x} "
                f"tail {info['tail']:#x}"
            )
        out[name] = info
    return out


def write_place(path, origins):
    lines = [
        "; Generated by mk/z88dk_link.py. Library section origins.",
        "; proof.asm owns code_reset, code_lib, code_common, code_bdos.",
    ]
    for name, origin in origins:
        lines.append(f"SECTION {name}")
        lines.append(f"ORG {origin:#06x}")
        lines.append(f"place_{name}:")
    path.write_text("\n".join(lines) + "\n")


def pass1_origins(ceiling):
    need = sum(SLOT[name] for name in PACKED)
    if need > ceiling:
        raise SystemExit(f"pass-1 slots {need:#x} do not fit under {ceiling:#x}")
    cursor = ceiling - need
    origins = []
    for name in PACKED:
        origins.append((name, cursor))
        cursor += SLOT[name]
    if cursor > ceiling:
        raise SystemExit("pass-1 slots ran past the ceiling")
    return origins


def assemble(args, modules, place, fat_bytes, out_bin):
    root = args.root
    includes = [
        "-I.",
        f"-I{args.build}",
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
        str(place),
        *[str(root / rel) for rel in modules],
        str(args.build / "bss_end.asm"),
        f"{args.stem}.asm",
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


def stitch(build, stem, sections):
    live = [
        (name, info)
        for name, info in sections.items()
        if info["size"] > 0
    ]
    live.sort(key=lambda item: item[1]["head"])
    runs = []
    for name, info in live:
        if runs and info["head"] == runs[-1][-1][1]["tail"]:
            runs[-1].append((name, info))
            continue
        if runs and info["head"] < runs[-1][-1][1]["tail"]:
            prev = runs[-1][-1]
            raise SystemExit(
                f"{name} at {info['head']:#x} overlaps {prev[0]} "
                f"ending {prev[1]['tail']:#x}"
            )
        runs.append([(name, info)])

    image = bytearray(65536)
    for run in runs:
        start = run[0][1]["head"]
        end = run[-1][1]["tail"]
        span = end - start
        blob = run_blob(build, stem, run, span)
        if start < 0 or end > 65536:
            raise SystemExit(f"run {run[0][0]}..{run[-1][0]} is outside 64 KB")
        image[start:end] = blob
    return image


def run_blob(build, stem, run, span):
    matches = []
    for name, _info in run:
        path = build / f"{stem}_{name}.bin"
        if path.exists() and path.stat().st_size == span:
            matches.append(path)
    if len(matches) == 1:
        return matches[0].read_bytes()
    parts = []
    for name, info in run:
        path = build / f"{stem}_{name}.bin"
        if not path.exists():
            raise SystemExit(f"missing {path.name} for {name}")
        data = path.read_bytes()
        if len(data) != info["size"]:
            raise SystemExit(
                f"{path.name} is {len(data)} bytes, section {name} is {info['size']}"
            )
        parts.append(data)
    blob = b"".join(parts)
    if len(blob) != span:
        raise SystemExit(
            f"run {run[0][0]} stitched {len(blob)} bytes, span is {span}"
        )
    return blob


def check_layout(sections, ceiling, ccp):
    allowed = set(ANCHORED) | set(PACKED) | {"code_clib"}
    for name, info in sections.items():
        if info["size"] == 0:
            continue
        if name not in allowed:
            raise SystemExit(
                f"unexpected section {name} size {info['size']:#x} "
                f"at {info['head']:#x}"
            )
    for name in PACKED:
        info = sections.get(name)
        if info and info["size"] and info["tail"] > ceiling:
            raise SystemExit(
                f"{name} ends at {info['tail']:#x}, ceiling is {ceiling:#x}"
            )
    lib = sections.get("code_lib")
    if lib is None or lib["size"] == 0:
        raise SystemExit("code_lib is empty")
    if lib["tail"] > ceiling:
        raise SystemExit(
            f"code_lib ends at {lib['tail']:#x}, ceiling is {ceiling:#x}"
        )
    common = sections.get("code_common")
    if common is None or common["head"] != 0xF000 or common["tail"] != 0x10000:
        raise SystemExit(f"code_common is {common}")
    reset = sections.get("code_reset")
    if reset is None or reset["head"] != 0 or reset["tail"] != 0x0400:
        raise SystemExit(f"code_reset is {reset}")
    if ccp is not None:
        bdos = sections.get("code_bdos")
        if bdos is None or bdos["head"] != ccp:
            raise SystemExit(f"code_bdos is {bdos}, CCP_ORG is {ccp:#x}")
        if bdos["tail"] > 0xF000:
            raise SystemExit(f"code_bdos ends at {bdos['tail']:#x}")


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
    place = args.build / "place.asm"
    out_bin = args.build / f"{args.stem}.bin"
    map_path = args.build / f"{args.stem}.map"

    clear_bins(args.build, args.stem)
    write_place(place, pass1_origins(ceiling))
    assemble(args, modules, place, 0, out_bin)
    if not map_path.is_file():
        raise SystemExit(f"missing {map_path}")
    first = sections_of(load_map(map_path))
    bss = first.get("bss_compiler")
    if bss is None or bss["size"] < 2:
        raise SystemExit(f"bss_compiler missing in pass 1: {bss}")
    fat_bytes = bss["size"] - 1

    cursor = first["code_lib"]["tail"]
    packed = []
    for name in PACKED:
        info = first.get(name)
        if info is None or info["size"] == 0:
            continue
        packed.append((name, cursor))
        cursor += info["size"]
    if cursor > ceiling:
        raise SystemExit(
            f"packed library ends at {cursor:#x}, ceiling is {ceiling:#x}"
        )

    clear_bins(args.build, args.stem)
    write_place(place, packed)
    assemble(args, modules, place, fat_bytes, out_bin)
    second = sections_of(load_map(map_path))
    bss2 = second.get("bss_compiler")
    if bss2 is None or bss2["size"] != bss["size"]:
        raise SystemExit(
            f"bss size changed between passes: {bss['size']:#x} then "
            f"{None if bss2 is None else bss2['size']:#x}"
        )
    check_layout(second, ceiling, ccp)
    image = stitch(args.build, args.stem, second)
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
