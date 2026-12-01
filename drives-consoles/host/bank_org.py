#!/usr/bin/env python3
"""CCP_ORG from the measured stub. bdos_block_end then lands on 0xF000."""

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


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: bank_org.py SIZE_MAP BANK_INC")
    syms = load_map(sys.argv[1])
    end = syms["bdos_block_end"]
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
    pathlib.Path(sys.argv[2]).write_text(text)
    print(f"CCP_ORG={ccp:#06x} STUB_BYTES={end:#06x}")


if __name__ == "__main__":
    main()
