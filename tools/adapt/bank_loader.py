#!/usr/bin/env python3
# tools/adapt/bank_loader.py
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
"""Adapt the shipped z88dk page-zero template and ASCI0 driver for this image.

The sources stay in the z88dk tree. This writes two includable fragments
under the build directory:

- page0.inc: crt_page_zero_z180.inc without the reset `push af`, and with
  three `nop` bytes at 0x0066 in place of `jp l_retn`. NMI is not
  handled. On the SC131 that push stores through logical 0xFFFE while
  CBR is still 0, which is flash. The trap test does not use the stack.
  The omission is page0-reset-push in docs/upstream/z88dk-additions.md.
- asci_ca1.inc: the ASCI0 init/putc path and its buffers, with SECTION and
  INCLUDE removed so the bytes land in Common Area 1 of this one module.
"""

import os
import pathlib
import sys

_z88dk = os.environ.get("Z88DK", "")
if not _z88dk:
    raise SystemExit(
        "Set Z88DK to a z88dk checkout. Example: Z88DK=$HOME/src/z88dk"
    )
Z88DK = pathlib.Path(_z88dk)
PAGE0 = Z88DK / "lib/crt/newlib/crt_page_zero_z180.inc"
ASCI = Z88DK / "libsrc/target/scz180/device/asci/z180"
Z180 = Z88DK / "libsrc/arch/z180/z180"

ASCI_FILES = [
    Z180 / "asm_z180_push_di.asm",
    Z180 / "asm_z180_pop_ei.asm",
    ASCI / "__asci0_data_Rx.asm",
    ASCI / "__asci0_data_Tx.asm",
    ASCI / "asm_asci0_flush_Rx.asm",
    ASCI / "asm_asci0_flush_Tx.asm",
    ASCI / "asm_asci0_reset.asm",
    ASCI / "asm_asci0_init.asm",
    ASCI / "asm_asci0_putc.asm",
]


def strip_driver(text):
    kept = []
    for line in text.splitlines(True):
        stripped = line.strip()
        upper = stripped.upper()
        if upper.startswith("SECTION "):
            continue
        if upper.startswith("INCLUDE "):
            continue
        if upper.startswith("EXTERN "):
            continue
        if upper.startswith("DEFC NEED"):
            continue
        kept.append(line)
    return "".join(kept)


def adapt_page0(text):
    out = []
    removed_push = False
    replaced_nmi = False
    for line in text.splitlines(True):
        stripped = line.strip()
        if not removed_push and stripped == "push af":
            removed_push = True
            out.append("   ; push af removed: reset SP writes flash on the SC131\n")
            continue
        if stripped.replace(" ", "") == "jpl_retn":
            replaced_nmi = True
            out.append("   ; NMI is not handled. Three nops keep the template aligned.\n")
            out.append("   nop\n")
            out.append("   nop\n")
            out.append("   nop\n")
            continue
        if stripped in ("EXTERN l_ei_reti", "EXTERN __Unhandled_Trap"):
            out.append("   ; " + stripped + " — defined in loader.asm\n")
            continue
        out.append(line)
    if not removed_push:
        raise SystemExit("page zero has no reset push af")
    if not replaced_nmi:
        raise SystemExit("page zero has no NMI jp l_retn")
    return "".join(out)


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: z88dk_adapt.py BUILD_DIR")
    build = pathlib.Path(sys.argv[1])
    build.mkdir(parents=True, exist_ok=True)
    page = adapt_page0(PAGE0.read_text())
    header = (
        "; Generated from z88dk crt_page_zero_z180.inc. Do not edit.\n"
        "; The reset push af is omitted. 0x0066 is not a handler.\n"
        "; Gap: docs/upstream/z88dk-additions.md page0-reset-push.\n"
        "; See tools/adapt/bank_loader.py.\n"
    )
    (build / "page0.inc").write_text(header + page)
    parts = [
        "; Generated from the z88dk ASCI0 driver. Do not edit.\n",
        "; SECTION and INCLUDE lines are removed so this assembles inside\n",
        "; Common Area 1. Init frame is 8N2. See tools/adapt/bank_loader.py.\n",
    ]
    for path in ASCI_FILES:
        parts.append("\n; " + str(path) + "\n")
        body = strip_driver(path.read_text())
        if path.name == "asm_asci0_init.asm":
            body = body.replace("CNTLA0_MODE_8N1", "CNTLA0_MODE_8N2")
            body = body.replace("8n1", "8n2")
            if "CNTLA0_MODE_8N2" not in body or "MODE_8N1" in body:
                raise SystemExit("ASCI0 init was not pinned to 8N2")
        parts.append(body)
        if not parts[-1].endswith("\n"):
            parts.append("\n")
    (build / "asci_ca1.inc").write_text("".join(parts))


if __name__ == "__main__":
    main()
