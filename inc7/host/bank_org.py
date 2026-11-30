#!/usr/bin/env python3
"""CCP_ORG from the measured stub. The 611-byte block then ends at 0xF000."""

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
    pathlib.Path(sys.argv[2]).write_text(text)
    print(f"CCP_ORG={ccp:#06x} STUB_BYTES={end:#06x} FCB={0xF000 - 611:#06x}")


if __name__ == "__main__":
    main()
