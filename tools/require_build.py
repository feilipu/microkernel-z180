#!/usr/bin/env python3
# tools/require_build.py
#
# Copyright (c) December 2026 Phillip Stevens (feilipu)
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
"""Check the CPM-IDE and z88dk checkouts before z88dk-z80asm runs.

z88dk-z80asm opens cpm22ccp.asm in the working directory before any -I
path. A Digital Research listing dropped beside the sources is assembled
instead of common/cpm22ccp.asm, and the assembler then reports
"invalid character constant" on title, a syntax error on "equ not",
and "ORG redefined" on org 0d000h.
"""

import argparse
import pathlib
import re
import sys

CCP_URL = "https://github.com/feilipu/CPM-IDE"
Z88DK_URL = "https://github.com/z88dk/z88dk"
EXAMPLE = (
    "make -C src/kernel plan "
    "CPM_IDE=$HOME/src/CPM-IDE Z88DK=$HOME/src/z88dk"
)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cpm-ide", required=True)
    parser.add_argument("--z88dk")
    parser.add_argument("--bdos", action="store_true")
    parser.add_argument("--shadow", action="append", default=[])
    args = parser.parse_args()
    fail = []
    for name in args.shadow:
        path = pathlib.Path(name)
        if path.is_file():
            fail.append(
                f"{path} hides the CPM-IDE CCP. "
                "z88dk-z80asm reads cpm22ccp.asm in the working directory "
                "before the -I path. Remove that file."
            )
    root = pathlib.Path(args.cpm_ide)
    ccp = root / "common" / "cpm22ccp.asm"
    if not ccp.is_file():
        fail.append(
            f"CPM_IDE={args.cpm_ide} has no common/cpm22ccp.asm. "
            f"Clone {CCP_URL} and pass that directory as CPM_IDE. "
            f"Example: {EXAMPLE}"
        )
    else:
        text = ccp.read_text(errors="replace")
        dri = re.search(r"(?im)^\s*title\b", text) or re.search(
            r"(?i)\bequ\s+not\b", text
        )
        z88 = (
            "Converted to z88dk z80asm" in text
            and "SECTION rodata_lib" in text
        )
        if dri or not z88:
            fail.append(
                f"{ccp} is not the z88dk CCP. "
                "z88dk-z80asm rejects a Digital Research listing: "
                "title is an invalid character constant, "
                "equ not is a syntax error, and org 0d000h redefines ORG. "
                f"Use common/cpm22ccp.asm from {CCP_URL}. "
                "That file contains 'Converted to z88dk z80asm'."
            )
    if args.bdos:
        bdos = root / "common" / "cpm22bdos.asm"
        if not bdos.is_file():
            fail.append(
                f"CPM_IDE={args.cpm_ide} has no common/cpm22bdos.asm. "
                f"Clone {CCP_URL}. Example: {EXAMPLE}"
            )
    if args.z88dk is not None:
        fat = pathlib.Path(args.z88dk) / "libsrc/classic/minifat/z80"
        if not fat.is_dir():
            fail.append(
                f"Z88DK={args.z88dk} has no libsrc/classic/minifat/z80. "
                f"Clone {Z88DK_URL} and pass that directory as Z88DK. "
                f"Example: {EXAMPLE}"
            )
    if fail:
        print("\n".join(fail), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
