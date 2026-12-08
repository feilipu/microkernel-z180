; src/boot/planload.asm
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
; Plan payload at physical 0x1000. The boot ROM jumps here when the
; header matches. This code copies the kernel into common RAM and the
; shell page into bank 0xF0, then enters proof_main. The packer patches
; plan_go_at. Sector 0 replaces the kernel reset stub, so this file
; selects interrupt mode 2 before that entry. This file is not the stub
; payload.

        INCLUDE "z180.inc"

defc SAR0L              = 0xE0
defc SAR0H              = 0xE1
defc SAR0B              = 0xE2
defc DAR0L              = 0xE3
defc DAR0H              = 0xE4
defc DAR0B              = 0xE5
defc BCR0L              = 0xE6
defc BCR0H              = 0xE7
defc DSTAT              = 0xF0
defc DMODE              = 0xF1
defc DSTAT_DE0          = 0x40

        SECTION code_payload
        ORG 0x1000

; Header. The packer fills the length and the CRC.
planload:
        jp plan_start
        defm "SCB1"
        defb 0, 0, 0
        defw 0

; plan_start. DMA the kernel and the shell page. No stack.
plan_start:
        di
        ld a, 0xF0
        out0 (CBAR), a
        ld a, 0xF0
        out0 (CBR), a
        xor a
        out0 (BBR), a
        xor a
        out0 (SAR0L), a
        ld a, 0xF0
        out0 (SAR0H), a
        xor a
        out0 (SAR0B), a
        xor a
        out0 (DAR0L), a
        ld a, 0xF0
        out0 (DAR0H), a
        ld a, 0x0F
        out0 (DAR0B), a
        xor a
        out0 (BCR0L), a
        ld a, 0x10
        out0 (BCR0H), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a

plan_kern:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, plan_kern
        xor a
        out0 (SAR0L), a
        out0 (SAR0H), a
        ld a, 0x01
        out0 (SAR0B), a
        xor a
        out0 (DAR0L), a
        out0 (DAR0H), a
        ; Physical 0xF0000. Length 0xF000 stops at 0xFEFFF.
        ; A 64 KB copy would write the kernel at 0xFF000.
        ld a, 0x0F
        out0 (DAR0B), a
        xor a
        out0 (BCR0L), a
        ld a, 0xF0
        out0 (BCR0H), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a

plan_shell:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, plan_shell
; mode_go. I, IL, and IM 2. The kernel stub does this before proof_main.
; ASCI init enables interrupts. Mode 0 restarts at 0x0000.
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        im 2
plan_go:
        defb 0xC3
plan_go_at:
        defw 0
