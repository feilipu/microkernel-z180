; tests/consoles/bank-switch/image/size.asm
;
; Copyright (c) November 2026 Phillip Stevens (feilipu)
;
; Permission is hereby granted, free of charge, to any person obtaining a copy
; of this software and associated documentation files (the "Software"), to deal
; in the Software without restriction, including without limitation the rights
; to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
; copies of the Software, and to permit persons to whom the Software is
; furnished to do so, subject to the following conditions:
;
; The above copyright notice and this permission notice shall be included in all
; copies or substantial portions of the Software.
;
; THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
; IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
; FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
; AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
; LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
; OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
; SOFTWARE.
;
;
; Frozen proof fixture for consoles-bank-switch.
; Stage size measure under proof.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Measures the stub. code_bdos is ORG 0, so bdos_block_end is the
; byte length. CCP_ORG is 0xF000 minus that length. The dummies stay
; in this section and are not part of the length.
; The real bad-sector vectors live in the disk ROM, which this link omits.

        INCLUDE "z180.inc"

        SECTION code_bdos
        ORG 0
        INCLUDE "bdos.asm"

syscall:
        ret

nu_fail:
        ret

com_mode:
        defb 0
bank_cons:
        defs 7, 0
badsctr:
        ret

badslct:
        ret

rodisk:
        ret

rofile:
        ret
