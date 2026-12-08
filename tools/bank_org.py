#!/usr/bin/env python3
# tools/bank_org.py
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
"""CCP_ORG from the measured stub. bdos_block_end then lands on 0xF000.

--page pins the system profile on that page. The stub must already
be exactly 0xF000 minus the page, so a longer stub fails here.
"""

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
    parser.add_argument(
        "--page",
        default=None,
        help="pin the system-profile BDOS base (for example 0xE900)",
    )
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
    if args.page is not None:
        page = int(args.page, 0)
        span = 0xF000 - page
        if end != span:
            raise SystemExit(
                f"stub length {end:#x} is not {span:#x}; "
                f"the BDOS base stays at {page:#06x} and the tail stays at 0xF000"
            )
        ccp = page
        entry = page + 6
        note = (
            f"; The BDOS base is pinned at {page:#06x}.\n"
            f"; The standard entry is {entry:#06x}.\n"
            "; bdos_block_end = 0xF000.\n"
        )
    else:
        ccp = 0xF000 - end
        note = (
            "; The user-bank stub is placed so bdos_block_end is 0xF000.\n"
            f"; ccp = {ccp:#06x}, stub = {end:#06x} bytes.\n"
        )
    if ccp < 0x4000:
        raise SystemExit(f"CCP_ORG {ccp:#x} leaves no room for fat and the disk ROM")
    text = (
        "; Generated from the stub link. Do not edit.\n"
        + note
        + f"defc CCP_ORG = {ccp:#06x}\n"
        + f"defc STUB_BYTES = {end:#06x}\n"
    )
    args.bank_inc.write_text(text)
    print(f"CCP_ORG={ccp:#06x} STUB_BYTES={end:#06x}")


if __name__ == "__main__":
    main()
