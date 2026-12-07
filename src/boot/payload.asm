; src/boot/payload.asm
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
; Payload entry at physical 0x1000. The boot ROM jumps here when the
; header matches. This code copies the kernel image into common RAM and
; the shell client into bank 0x80, then enters the kernel.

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
payload:
        jp payload_start
        defm "SCB1"
        defb 0, 0, 0
        defw 0

; payload_start. DMA the kernel and the shell, then enter the kernel.
; The kernel copy lands on common RAM, so this path does not use the stack.
payload_start:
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

dma_kern:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_kern
        xor a
        out0 (SAR0L), a
        out0 (SAR0H), a
        ld a, 0x01
        out0 (SAR0B), a
        xor a
        out0 (DAR0L), a
        out0 (DAR0H), a
        ld a, 0x08
        out0 (DAR0B), a
        xor a
        out0 (BCR0L), a
        out0 (BCR0H), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a

dma_shell:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_shell
        ld sp, 0xFF00
        jp 0xF000
