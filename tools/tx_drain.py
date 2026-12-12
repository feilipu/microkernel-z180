#!/usr/bin/env python3
# tools/tx_drain.py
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
"""Send more than one queued byte from a transmit interrupt.

The generated service writes TDR once and leaves. TDRE on this UART
clears for one character time, so a second status read usually finds
the transmitter busy and the service still ends after one byte. The
budget is eight so a model that leaves TDRE set cannot empty the ring
while interrupts are off. The recheck jumps to the receive status read,
which services the FIFO before it looks at TDRE again. No enable is
put back: TIE is still set, and an enable there stacks another kernel
frame.
"""

import pathlib
import sys


def _code(line: str) -> str:
    return line.split(";", 1)[0].strip()


def _insert_budget(lines: list[str], port: int) -> None:
    label = f"asm_asci{port}_interrupt:"
    for i, line in enumerate(lines):
        if _code(line) != label:
            continue
        for j in range(i + 1, min(i + 8, len(lines))):
            if _code(lines[j]) == "push hl":
                lines.insert(j + 1, f"        ld a,8\n")
                lines.insert(j + 2, f"        ld (tx{port}_left),a\n")
                return
        raise SystemExit(f"no push hl after {label}")
    raise SystemExit(f"missing {label}")


def _recheck(lines: list[str], port: int) -> None:
    mark = f"jr NZ,asci{port}_tx_end"
    tie = f"asci{port}_tx_tie{port}_clear"
    rx = f"asci{port}_rx_check"
    end = f"asci{port}_tx_end"
    repl = [
        f"        jr Z,{tie}\n",
        f"        ld hl,tx{port}_left\n",
        f"        dec (hl)\n",
        f"        jr NZ,{rx}\n",
        f"        jr {end}\n",
    ]
    hits = 0
    out: list[str] = []
    for line in lines:
        if _code(line) == mark:
            out.extend(repl)
            hits += 1
        else:
            out.append(line)
    if hits != 1:
        raise SystemExit(f"{mark}: expected 1, found {hits}")
    lines[:] = out


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: tx_drain.py BUILD")
    path = pathlib.Path(sys.argv[1]) / "asci.inc"
    lines = path.read_text().splitlines(keepends=True)
    _insert_budget(lines, 0)
    _insert_budget(lines, 1)
    _recheck(lines, 0)
    _recheck(lines, 1)
    path.write_text("".join(lines))
    print(f"tx drain in {path}")


if __name__ == "__main__":
    main()
