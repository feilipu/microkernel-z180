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
; One-byte DMA0 program with no Lua model. The six host models copy DMA0
; themselves. If z88dk-ticks also copies, this destination becomes 0xA5
; and the image stops at probe_dma. check.sh treats that as a failure.

        SECTION code
        ORG 0

        PUBLIC probe_quiet
        PUBLIC probe_dma

        di
        ld a, 0x02
        call fire_raw
        ld a, 0x02
        call fire_reloc
        call sample
        jr z, probe_dma
        xor a
        call fire_raw
        xor a
        call fire_reloc
        ld b, 64
pace:
        nop
        djnz pace
        call sample
        jr z, probe_dma
        ld a, 1
        ld (0x0102), a
probe_quiet:
        jp probe_quiet

probe_dma:
        ld a, 0xFF
        ld (0x0102), a
probe_dma_spin:
        jp probe_dma_spin

; A = DMODE. Unrelocated internal block at 0x20, then DE0.
fire_raw:
        out0 (0x31), a
        ld a, 0x00
        out0 (0x20), a
        ld a, 0x01
        out0 (0x21), a
        xor a
        out0 (0x22), a
        ld a, 0x01
        out0 (0x23), a
        ld a, 0x01
        out0 (0x24), a
        xor a
        out0 (0x25), a
        ld a, 0x01
        out0 (0x26), a
        xor a
        out0 (0x27), a
        ld a, 0x40
        out0 (0x30), a
        ret

; A = DMODE. ICR 0xC0, then the relocated block the kernel uses.
fire_reloc:
        push af
        ld a, 0xC0
        out0 (0x3F), a
        pop af
        out0 (0xF1), a
        ld a, 0x00
        out0 (0xE0), a
        ld a, 0x01
        out0 (0xE1), a
        xor a
        out0 (0xE2), a
        ld a, 0x01
        out0 (0xE3), a
        ld a, 0x01
        out0 (0xE4), a
        xor a
        out0 (0xE5), a
        ld a, 0x01
        out0 (0xE6), a
        xor a
        out0 (0xE7), a
        ld a, 0x40
        out0 (0xF0), a
        ret

sample:
        ld a, (0x0101)
        cp 0xA5
        ret

        defs 0x0100 - ASMPC
        defb 0xA5
        defb 0x00
        defb 0x00
