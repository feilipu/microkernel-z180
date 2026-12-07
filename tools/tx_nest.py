#!/usr/bin/env python3
# tools/tx_nest.py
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
#
"""Keep one transmit service from stacking a kernel frame per byte.

The generated driver enables at `asci0_tx_check` and `asci1_tx_check`
before it sends the byte. TIE is still set, so a strike there re-enters
the same service. Each re-entry pushes a kernel frame on top of the
live `call serve` and the driver's `push af` / `push hl`. The fourth
kernel entry then writes the canary at `0xFF5D`.

Drop those two enables. The nucleus enables after `serve` returns, with
that frame already popped.
"""

import pathlib
import sys


def main() -> None:
    path = pathlib.Path(sys.argv[1]) / "asci.inc"
    lines = path.read_text().splitlines(keepends=True)
    out = []
    removed = 0
    i = 0
    while i < len(lines):
        out.append(lines[i])
        if "_tx_check:" in lines[i] and i + 1 < len(lines) and lines[i + 1].strip() == "ei":
            removed += 1
            i += 2
            continue
        i += 1
    if removed != 2:
        sys.exit(f"expected to drop 2 transmit-check ei instructions, dropped {removed}")
    path.write_text("".join(out))


if __name__ == "__main__":
    main()
