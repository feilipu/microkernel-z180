#!/usr/bin/env python3
# tools/rx_rie.py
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
"""Keep RIE set across a TIE read-modify-write.

A STAT read does not always return RIE. The transmit path writes that
value back with TIE changed, and the receive interrupt then stays off.
This pass is product-only. The proof driver is left as generated.
"""

import pathlib
import sys

MARKS = (
    ("and ~STAT0_TIE", "STAT0_RIE"),
    ("or STAT0_TIE", "STAT0_RIE"),
    ("and ~STAT1_TIE", "STAT1_RIE"),
    ("or STAT1_TIE", "STAT1_RIE"),
)


def keep(text: str) -> str:
    out = []
    hits = 0
    for line in text.splitlines(keepends=True):
        out.append(line)
        code = line.split(";", 1)[0].strip()
        for mark, symbol in MARKS:
            if code == mark:
                out.append(f"        or {symbol}                ; keep receive interrupt\n")
                hits += 1
                break
    if hits != 4:
        raise SystemExit(f"expected 4 TIE updates, found {hits}")
    return "".join(out)


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: rx_rie.py BUILD")
    path = pathlib.Path(sys.argv[1]) / "asci.inc"
    path.write_text(keep(path.read_text()))
    print(f"kept RIE in {path}")


if __name__ == "__main__":
    main()
