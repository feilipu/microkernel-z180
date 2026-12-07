#!/usr/bin/env python3
# tools/rx_order.py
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
"""Keep one ASCI receive burst in FIFO order.

z88dk_adapt.py enables interrupts after `in0 RDR` and before the ring
store, so a strike cannot lose the byte. A nested serve in that window
reads the rest of the hardware FIFO and stores it before the byte that
is still in L. The lead-in walker then sees the tail backwards: a
Ctrl-^ digit and Ctrl-^ R typed together relogs whichever bank still
owns the console, and only then selects the requested bank.

Drop those two enables. The receive loop is entered with interrupts
already off. The system image then runs tools/tx_nest.py, which drops
the enable after `asci0_tx_check` and `asci1_tx_check`. A transmit
burst must not stack a frame per byte.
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
        if "in0 l,(RDR" in lines[i] and i + 1 < len(lines) and lines[i + 1].strip() == "ei":
            removed += 1
            i += 2
            continue
        i += 1
    if removed != 2:
        sys.exit(f"expected to drop 2 RDR ei instructions, dropped {removed}")
    path.write_text("".join(out))


if __name__ == "__main__":
    main()
