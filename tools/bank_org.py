#!/usr/bin/env python3
"""CCP_ORG from the measured stub. bdos_block_end then lands on 0xF000."""

import argparse
import pathlib
import sys


def load_map(path):
    syms = {}
    for line in pathlib.Path(path).read_text().splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] == "=" and parts[2].startswith("$"):
            try:
                syms[parts[0]] = int(parts[2][1:], 16)
            except ValueError:
                pass
    return syms


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", choices=("cpm", "system"), default="system")
    parser.add_argument("size_map", type=pathlib.Path)
    parser.add_argument("bank_inc", type=pathlib.Path)
    return parser.parse_args()


def main():
    args = parse_args()
    syms = load_map(args.size_map)
    end = syms["bdos_block_end"]
    if args.profile == "cpm":
        fcb = syms["bdos_fcb"]
        if end - fcb != 611:
            raise SystemExit(f"bdos block is {end - fcb} bytes, not 611")
        if end == 0 or end > 0xF000:
            raise SystemExit(f"stub length {end:#x} does not fit under 0xF000")
        ccp = 0xF000 - end
        if ccp < 0x0300:
            raise SystemExit(f"CCP_ORG {ccp:#x} overlaps the COM")
        text = (
            "; Generated from the stub link. Do not edit.\n"
            "; User-bank logical map, filled before the two tasks are linked:\n"
            ";   0x0000 page zero, 0x0100 COM, SP = ccp\n"
            f";   ccp = {ccp:#06x}\n"
            f";   bdos_fcb = {0xF000 - 611:#06x} (0xF000 - 611)\n"
            ";   bdos_block_end = 0xF000, then common area\n"
            f"defc CCP_ORG = {ccp:#06x}\n"
            f"defc STUB_BYTES = {end:#06x}\n"
        )
        args.bank_inc.write_text(text)
        print(f"CCP_ORG={ccp:#06x} STUB_BYTES={end:#06x} FCB={0xF000 - 611:#06x}")
        return

    if "ccp" not in syms:
        raise SystemExit("size map has no ccp")
    if syms["ccp"] != 0:
        raise SystemExit(f"ccp is {syms['ccp']:#x}, size.asm is not ORG 0")
    if end == 0 or end > 0xF000:
        raise SystemExit(f"stub length {end:#x} does not fit under 0xF000")
    ccp = 0xF000 - end
    if ccp < 0x4000:
        raise SystemExit(f"CCP_ORG {ccp:#x} leaves no room for fat and the disk ROM")
    text = (
        "; Generated from the stub link. Do not edit.\n"
        "; The user-bank stub is placed so bdos_block_end is 0xF000.\n"
        f"; ccp = {ccp:#06x}, stub = {end:#06x} bytes.\n"
        f"defc CCP_ORG = {ccp:#06x}\n"
        f"defc STUB_BYTES = {end:#06x}\n"
    )
    args.bank_inc.write_text(text)
    print(f"CCP_ORG={ccp:#06x} STUB_BYTES={end:#06x}")


if __name__ == "__main__":
    main()
