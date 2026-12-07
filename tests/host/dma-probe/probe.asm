; tests/host/dma-probe/probe.asm
;
; Copyright (c) December 2026 Phillip Stevens (feilipu)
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
; No Lua model. 30 x ld a,a is 120 states. The enabling out0 leaves
; 1 state. 121 states move 40 bytes. The window is 120 + 40*6 = 360.
; rate_loop is the first ld a,a. rate_end is the disabling out0.

        SECTION code
        ORG 0

        PUBLIC rate_loop
        PUBLIC rate_end

        di
        ld hl, 0x0C00
        ld b, 64
plant:
        ld (hl), 0xA5
        inc hl
        djnz plant
        xor a
        out0 (0x20), a
        ld a, 0x0C
        out0 (0x21), a
        xor a
        out0 (0x22), a
        out0 (0x23), a
        ld a, 0x0C
        out0 (0x24), a
        ld a, 0x80
        out0 (0x23), a
        xor a
        out0 (0x25), a
        ld a, 64
        out0 (0x26), a
        xor a
        out0 (0x27), a
        out0 (0x31), a
        out0 (0x32), a
        ld a, 0x40
        out0 (0x30), a
rate_loop:
        REPT 30
        ld a, a
        ENDR
rate_end:
        xor a
        out0 (0x30), a
        jp rate_end
