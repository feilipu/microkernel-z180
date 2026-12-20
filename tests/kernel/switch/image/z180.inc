; tests/kernel/switch/image/z180.inc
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
; Frozen proof fixture for kernel-switch.
; Stage register file. The shipped constants are src/kernel/z180.inc.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; SC131 constants for the increment-3 register switch.
; Internal I/O is relocated to 0xC0. ICR is written at the reset
; address 0x3F before that move. Ports below are the relocated ones.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc TDR0               = 0xC6
defc IL                 = 0xF3
defc CBR                = 0xF8
defc BBR                = 0xF9
defc CBAR               = 0xFA

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128

; Byte immediately below the 128-byte kernel stack. Error 0x40 if it moves.
defc KERNEL_CANARY      = STACK_TOP - STACK_BYTES - 1
defc CANARY_KERNEL      = 0x5A
defc CANARY_TASK        = 0xA5

; SC131 bank register values. System bank, then two application banks.
defc BBR_SYSTEM         = 0x80
defc BBR_A              = 0x90
defc BBR_B              = 0xA0

; Per-task interrupt-table register. Each page holds the planted vector.
; Both pages sit in Common Area 1, above the switch code.
defc I_A                = 0xFC
defc I_B                = 0xFD
defc VEC_A              = 0xFC00
defc VEC_B              = 0xFD00

; Task stack in the bank window, below Common Area 1.
; The canary is the byte under a 128-byte stack.
defc TASK_STACK_TOP     = 0xEF00
defc TASK_CANARY        = TASK_STACK_TOP - STACK_BYTES - 1

; Initial frame: IY IX HL' DE' BC' AF' HL DE BC IFF AF RET = 12 words.
defc FRAME_BYTES        = 24
defc INIT_SP            = TASK_STACK_TOP - FRAME_BYTES

; TCB bodies live in BANK_0. SP is the first word. The bank register and
; the table register follow it. pxCurrentTCB, in common memory, points here.
defc TCB1               = 0x0200
defc TCB2               = 0x0204
defc TCB_SP             = 0
defc TCB_BBR            = 2
defc TCB_I              = 3
defc TCB_SIZE           = 4

; Private block, same logical address in each application bank.
defc PRIV               = 0x1000
defc PRIV_TAG           = PRIV
defc PRIV_WARM          = PRIV + 1
defc PRIV_ITER          = PRIV + 2
defc PRIV_PAT           = PRIV + 5
defc PRIV_EXPECT        = PRIV + 32
defc PRIV_GOT           = PRIV + 64

defc PAT_BYTES          = 19
defc SNAP_BYTES         = 21

; Host plant. Not an on-chip port. The ticks model arms on this write.
defc PORT_TAIL          = 0x10

; One minute at PHI = 36.864 MHz. The host check requires at least this
; many T-states of yields. CHECKS_EACH is tuned in proof.asm.
defc PHI_HZ             = 36864000
