; tests/io/personality/image/wboot.asm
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
; Frozen proof fixture for io-personality.
; Cycle-steal warm boot under proof. Enter at wboot via JP 0.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Warm boot and the bank install share one DMA copy.
; Source is the loaded image at physical 0 (SAR0B = 0). Destination
; is the bank in A, at the same logical address. DMODE is 0: memory++
; to memory++, cycle-steal. Burst (MMOD) is not programmed.
;
; ticks calls interrupt() only while IFF is on, and the host model
; advances the copy from that poll. The wait stays enabled.

dma_copy:
        ld (dma_len), bc
        ld (dma_ptr), hl
        ld b, a
        xor a
        out0 (SAR0B), a
        ld hl, (dma_ptr)
        ld a, h
        out0 (SAR0H), a
        ld a, l
        out0 (SAR0L), a
        ld a, b
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        out0 (DAR0B), a
        ld a, h
        out0 (DAR0H), a
        ld a, l
        out0 (DAR0L), a
        ld hl, (dma_len)
        ld a, h
        out0 (BCR0H), a
        ld a, l
        out0 (BCR0L), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a
        ret

dma_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_wait
        ret

; Does not return. SP is the common stack, not bdos_stack, because the
; copy overwrites the bank's stub. in_kernel keeps the serial ISR from
; saving a task SP while the copy runs.
; DI covers the stack switch. A strike in that window would take the
; task path with SP already in common. PORT_WBOOT arms a PRT edge while
; IFF is clear; the first sample is the instruction after EI, and that
; sample must see in_kernel already set.
wboot:
        di
        ld a, 1
        ld (wboot_arm), a
        out (PORT_WBOOT), a
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a
        ; Capture the bank and the copy bounds while IFF is clear.
        ; The copy and the wait run enabled so a poll can advance
        ; the DMA. A strike takes kernel mode and does not save a
        ; task SP or write BBR.
        in0 a, (BBR)
        ld hl, ccp
        ld bc, CA1_ORIGIN - CCP_ORG
wboot_ei:
        ei
wboot_copy:
        call dma_copy
wboot_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, wboot_wait
        jp ccp

dma_len:        defw 0
dma_ptr:        defw 0
wboot_arm:      defb 0
wboot_hits:     defb 0
