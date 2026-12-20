; tests/kernel/interrupt/image/z180.inc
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
; Frozen proof fixture for kernel-interrupt.
; Stage register file. The shipped constants are src/kernel/z180.inc.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; SC131 constants for the increment-4 kernel-mode entry.
; Internal I/O is relocated to 0xC0. ICR is written at the reset
; address 0x3F before that move. Ports below are the relocated ones.
; Register addresses and status bits match the z88dk SCZ180 headers
; (config_scz180_public.inc).

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc CNTLA0             = 0xC0
defc CNTLA1             = 0xC1
defc CNTLB0             = 0xC2
defc CNTLB1             = 0xC3
defc STAT0              = 0xC4
defc STAT1              = 0xC5
defc TDR0               = 0xC6
defc RDR0               = 0xC8
defc RDR1               = 0xC9
defc TMDR0L             = 0xCC
defc RLDR0L             = 0xCE
defc RLDR0H             = 0xCF
defc TCR                = 0xD0
defc IL                 = 0xF3
defc CBR                = 0xF8
defc BBR                = 0xF9
defc CBAR               = 0xFA

defc CNTLA_RE           = 0x40
defc CNTLA_TE           = 0x20
defc CNTLA_EFR          = 0x08
defc CNTLA_MODE_8N2     = 0x05
defc CNTLA_8N2          = CNTLA_RE | CNTLA_TE | CNTLA_MODE_8N2
defc CNTLB_SS_DIV_2     = 0x01

defc STAT_RDRF          = 0x80
defc STAT_OVRN          = 0x40
defc STAT_PE            = 0x20
defc STAT_FE            = 0x10
defc STAT_RIE           = 0x08
defc STAT_ERR           = STAT_OVRN | STAT_PE | STAT_FE

defc TCR_TIE0           = 0x10
defc TCR_TDE0           = 0x01
defc TCR_RUN            = TCR_TIE0 | TCR_TDE0

; PHI = 36.864 MHz. PRT counts PHI/20.
; Reload 7199 is the 256 Hz tick. Ten times that rate is 2560 Hz:
; (719 + 1) * 20 = 14400 T-states, and 36864000 / 14400 = 2560.
defc PHI_HZ             = 36864000
defc PRT_RELOAD_256     = 7199
defc PRT_RELOAD         = 719
defc PRT_DIVIDE         = 20

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128

; Byte immediately below the 128-byte kernel stack. Error 0x40 if it moves.
defc KERNEL_CANARY      = STACK_TOP - STACK_BYTES - 1
defc CANARY_KERNEL      = 0x5A
defc CANARY_TASK        = 0xA5

defc BBR_SYSTEM         = 0x80
defc BBR_A              = 0x90

; Task stack in the bank window, below Common Area 1.
; The canary is the byte under a 128-byte stack.
defc TASK_STACK_TOP     = 0xEF00
defc TASK_CANARY        = TASK_STACK_TOP - STACK_BYTES - 1

; Hardware PC plus the FreeRTOS image: AF IFF BC DE HL AF' BC' DE' HL' IX IY.
defc FRAME_BYTES        = 24

; Saved task SP when the task itself has not pushed: top minus the frame.
defc SAVED_SP           = TASK_STACK_TOP - FRAME_BYTES

; TCB body in BANK_0. SP is the first word. BBR and I follow.
; pxCurrentTCB, in common memory, points here.
defc TCB1               = 0x0200
defc TCB_SP             = 0
defc TCB_BBR            = 2
defc TCB_I              = 3

; IM2 offsets from IL = 0xE0. The bus byte is IL plus the offset.
defc VEC_PRT0           = 0xE4
defc VEC_ASCI0          = 0xEE
defc VEC_ASCI1          = 0xF0

; Which stub entered. Not a task register.
defc SRC_PRT            = 1
defc SRC_ASCI0          = 2
defc SRC_ASCI1          = 3

; Host plant ports. Not on-chip addresses. The ticks model watches them.
defc PORT_ARM_A         = 0x10
defc PORT_ARM_B         = 0x11
defc PORT_ARM_WAKE      = 0x12
defc PORT_STRESS        = 0x13
defc PORT_FIRE_TICK     = 0x14
defc PORT_ARM_PAIR      = 0x15

; Test sizes. A and B repeat the planted interrupt. Wake is the
; design's thousand-byte block window. Stress is the 10x tick flood.
defc A_N                = 32
defc B_N                = 32
defc WAKE_N             = 1000
defc STRESS_TICKS       = 256

defc PHASE_A            = 1
defc PHASE_B            = 2
defc PHASE_WAKE         = 3
defc PHASE_C            = 4
defc PHASE_DONE         = 5

; Live pattern the stress task holds across every interrupt.
defc PAT_BC             = 0xBEEF
defc PAT_DE             = 0x1234
defc PAT_HL             = 0x5678
defc PAT_IX             = 0x9ABC
defc PAT_IY             = 0xDEF0
defc PAT_BC2            = 0x1111
defc PAT_DE2            = 0x2222
defc PAT_HL2            = 0x3333
defc PAT_A2             = 0x44
defc PAT_C              = PAT_BC & 0xFF
defc PAT_B              = PAT_BC / 256
defc PAT_E              = PAT_DE & 0xFF
defc PAT_D              = PAT_DE / 256
defc PAT_L              = PAT_HL & 0xFF
defc PAT_H              = PAT_HL / 256
defc PAT_C2             = PAT_BC2 & 0xFF
defc PAT_B2             = PAT_BC2 / 256
defc PAT_E2             = PAT_DE2 & 0xFF
defc PAT_D2             = PAT_DE2 / 256
defc PAT_L2             = PAT_HL2 & 0xFF
defc PAT_H2             = PAT_HL2 / 256

; Nesting deeper than this meets the canary. 5 frames are 120 bytes.
defc NEST_LIMIT         = 4
