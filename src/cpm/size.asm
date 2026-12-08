; src/cpm/size.asm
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
; Measures the stub. code_bdos is ORG 0, so bdos_block_end is the
; byte length. The page pad in bdos.asm holds that length at 0x700,
; so the base is 0xE900 and the standard entry is 0xE906. The
; dummies stay in this section and are not part of the length.
; The real bad-sector vectors live in the disk ROM, which this link omits.
; tools/bank_org.py reads the map this link writes and publishes CCP_ORG.

        INCLUDE "z180.inc"

        SECTION code_bdos
        ORG 0
        INCLUDE "bdos.asm"

; syscall. Size-link stub. Satisfies the reference for the measure link;
; the shipped link resolves it to the nucleus gate. Call. Never in this
; link. Return. At once.
syscall:
        ret

; nu_fail. Size-link stub. Returns at once in the measure link.
nu_fail:
        ret

com_mode:
        defb 0
; badsctr. Size-link stub for the bad-sector vector. Returns at once.
badsctr:
        ret

; badslct. Size-link stub for the bad-select vector. Returns at once.
badslct:
        ret

; rodisk. Size-link stub for the read-only disk vector. Returns at once.
rodisk:
        ret

; rofile. Size-link stub for the read-only file vector. Returns at once.
rofile:
        ret

