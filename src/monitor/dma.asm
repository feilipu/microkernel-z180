; src/monitor/dma.asm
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
; DMA0 cycle-steal copies. Included in code_shell. Callers in code_common
; switch BBR to 0 first, because this body is fetched from the shell bank.
;
; Physical A19-A12 is (base + logical A15-A12) mod 256. A11-A0 pass
; through. Shell bases have a zero low nibble, so the bank byte is
; base >> 4 and the low 16 bits stay the logical address.
; Common uses CBR 0xF0. secbuf at 0xA370 is physical 0xFA370 in the
; shell bank.
;
; LDI is 12 T. LDIR is 14 T on a repeated byte and 12 T on the last,
; so n bytes cost 14n-2 T with no memory wait.
; Memory-to-memory DMA is 6 T per byte in burst with no waits.
; Cycle steal inserts one 3 T CPU machine cycle, so the wall is 9 T.
; This program sequence is 275 T at no waits before the channel runs.
; Three LD rr,nn plus LDIR are 14n+25 T. DMA wins when n is at least 51.
; One memory wait and three I/O waits raise that point to about 58.
; Counts below 64 stay on LDIR. The product record and CCP copies use
; chunked bursts of at most 128 bytes: one burst is under one character
; time, and the CPU and interrupts run between chunks. A single long
; burst (or this cycle-steal path for the whole copy) can overrun a
; second console.

defc DMA_MIN            = 64

; dma_run. Program DMA0 and wait until BCR0 is done.
; Call. A is the window BBR. HL is the source. DE is the destination.
; BC is the count and is at least DMA_MIN. Carry set enables interrupts
; during the wait. Carry clear leaves them disabled. An address at or
; above 0xF000 uses CBR 0xF0. A lower address uses A.
; Return. Copied. Interrupts disabled. Clobber. AF, BC, DE, HL.
dma_run:
        di
        push af
        push bc
        ld c, a
        ld a, h
        cp 0xF0
        jr c, dr_sb
        ld a, 0x0F
        jr dr_so

dr_sb:
        ld a, c
        rrca
        rrca
        rrca
        rrca
        and 0x0F
dr_so:
        out0 (SAR0B), a
        out0 (SAR0H), h
        out0 (SAR0L), l
        ld a, d
        cp 0xF0
        jr c, dr_db
        ld a, 0x0F
        jr dr_do

dr_db:
        ld a, c
        rrca
        rrca
        rrca
        rrca
        and 0x0F
dr_do:
        out0 (DAR0B), a
        out0 (DAR0H), d
        out0 (DAR0L), e
        pop hl
        out0 (BCR0H), h
        out0 (BCR0L), l
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a
        pop af
        jr nc, dr_di

dr_ei:
        ei
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dr_ei
        di
        ret

dr_di:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dr_di
        ret
dma_run_end:

; dma_bytes. Copy BC bytes from HL to DE in the current map.
; Call. HL is the source. DE is the destination. BC is the count.
; A count of 0 copies nothing. Counts below DMA_MIN use LDIR.
; Return. Copied. Interrupts enabled.
; Clobber. AF, BC, DE, HL.
dma_bytes:
        ld a, b
        or c
        ret z
        ld a, b
        or a
        jr nz, dby_go
        ld a, c
        cp DMA_MIN
        jr c, dby_ldi

dby_go:
        in0 a, (BBR)
        scf
        call dma_run
        ei
        ret

dby_ldi:
        ldir
        ret

; dma_to. Copy into the bank named by C. HL is the destination.
; DE is the source. copy_n is the count. BBR is already 0.
; Call. C holds the destination BBR. Return. BBR is 0.
; Interrupts stay disabled. The caller enables them.
; Clobber. AF, BC, DE, HL.
dma_to:
        ld a, c
        ld bc, (copy_n)
        push af
        ld a, b
        or c
        jr z, dto_none
        ld a, b
        or a
        jr nz, dto_dma
        ld a, c
        cp DMA_MIN
        jr c, dto_ldi

dto_dma:
        pop af
        ex de, hl
        scf
        call dma_run
        ret

dto_ldi:
        pop af
        ex de, hl
        jp ldir_window

dto_none:
        pop af
        ret

; dma_from. Copy out of the bank named by C. HL is the source.
; DE is the destination. copy_n is the count. BBR is already 0.
; Call. C holds the source BBR. Return. BBR is 0.
; Interrupts stay disabled. The caller enables them.
; Clobber. AF, BC, DE, HL.
dma_from:
        ld a, c
        ld bc, (copy_n)
        push af
        ld a, b
        or c
        jr z, dfr_none
        ld a, b
        or a
        jr nz, dfr_dma
        ld a, c
        cp DMA_MIN
        jr c, dfr_ldi

dfr_dma:
        pop af
        scf
        call dma_run
        ret

dfr_ldi:
        pop af
        jp ldir_window

dfr_none:
        pop af
        ret
