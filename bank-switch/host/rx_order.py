#!/usr/bin/env python3
"""Keep one ASCI receive burst in FIFO order.

z88dk_adapt.py enables interrupts after `in0 RDR` and before the ring
store, so a strike cannot lose the byte. A nested serve in that window
reads the rest of the hardware FIFO and stores it before the byte that
is still in L. The lead-in walker then sees the tail backwards: a
Ctrl-^ digit and Ctrl-^ R typed together relogs whichever bank still
owns the console, and only then selects the requested bank.

Drop those two enables. The receive loop is entered with interrupts
already off, and `asci0_tx_check` / `asci1_tx_check` enable again after
the FIFO is empty and every byte is in the ring.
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
