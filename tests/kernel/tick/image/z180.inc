; tests/kernel/tick/image/z180.inc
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
; Frozen proof fixture for kernel-tick.
; Stage register file. The shipped constants are src/kernel/z180.inc.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; SC131 constants for the increment-5 preemptive tick.
; Internal I/O is relocated to 0xC0. ICR is written at the reset
; address 0x3F before that move. Port numbers match the z88dk SCZ180
; headers (config_scz180_public.inc).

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

; PHI = 36.864 MHz. PRT counts PHI/20. Reload 7199 is 256 Hz:
; (7199 + 1) * 20 = 144000 T-states, and 36864000 / 144000 = 256.
; 115200 8N2 is 11 bit times: 36864000 / 115200 * 11 = 3520 T-states.
; That is the one-character interrupts-off budget.
defc CHAR_T             = 3520
defc PRT_RELOAD         = 7199
defc TICK_HZ            = 256
defc TEN_MIN_S          = 600
defc PROOF_TICKS        = TICK_HZ * TEN_MIN_S
defc PROOF_B0           = PROOF_TICKS & 0xFF
defc PROOF_B1           = (PROOF_TICKS / 256) & 0xFF
defc PROOF_B2           = (PROOF_TICKS / 65536) & 0xFF
defc PROOF_B3           = (PROOF_TICKS / 16777216) & 0xFF

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128

; Byte immediately below the 128-byte kernel stack.
defc KERNEL_CANARY      = STACK_TOP - STACK_BYTES - 1
defc CANARY_KERNEL      = 0x5A
defc CANARY_TASK        = 0xA5

defc BBR_SYSTEM         = 0x80
defc BBR_A              = 0x90
defc BBR_B              = 0xA0

; Per-bank spin counter and the task stack, both below Common Area 1.
; The same logical addresses in bank A, bank B, and BANK_0 are distinct
; physical bytes. Idle's stack is low in BANK_0, away from the lists.
defc COUNTER            = 0x0100
defc TASK_STACK_TOP     = 0xEF00
defc TASK_CANARY        = TASK_STACK_TOP - STACK_BYTES - 1
defc IDLE_STACK_TOP     = 0x0800

; Hardware PC plus the FreeRTOS image is not stored in the TCB.
; The image is 11 words on the task stack. SP in the TCB points at it.
defc FRAME_BYTES        = 22

; List shape from FreeRTOS list.c, 16-bit links, no integrity words.
; List_t: count, pxIndex, then the end marker (value, next, prev).
; ListItem_t: value, next, prev, owner, container.
defc LIST_SIZE          = 10
defc LIST_COUNT         = 0
defc LIST_INDEX         = 2
defc LIST_END           = 4
defc ITEM_VALUE         = 0
defc ITEM_NEXT          = 2
defc ITEM_PREV          = 4
defc ITEM_OWNER         = 6
defc ITEM_LIST          = 8
defc ITEM_SIZE          = 10

; Four bands. 0 idle, 1 the two spinning banks, 2 disk, 3 device.
; Lists live in BANK_0. READY_TOP is the highest list the walk starts at.
;
; Pre-authorized fallback (review item 5): only if the flood sets OVRN
; or the measured interrupts-off window reaches CHAR_T. Lower
; READY_LISTS (4, then 2, then 1) and insert both user TCBs on the
; highest list that remains. List_t and ListItem_t do not change.
defc READY_LISTS        = 4
defc PRIO_IDLE          = 0
defc PRIO_USER          = 1
defc READY0             = 0x0300
defc READY1             = READY0 + LIST_SIZE
defc READY2             = READY1 + LIST_SIZE
defc READY3             = READY2 + LIST_SIZE
defc READY_TOP          = READY0 + (READY_LISTS - 1) * LIST_SIZE

; TCB in BANK_0. SP, BBR, I, priority, one pad, then ListItem_t.
defc TCB_SP             = 0
defc TCB_BBR            = 2
defc TCB_I              = 3
defc TCB_PRIO           = 4
defc TCB_ITEM           = 6
defc TCB_BYTES          = 16
defc TCB_A              = 0x0400
defc TCB_B              = TCB_A + TCB_BYTES
defc TCB_IDLE           = TCB_B + TCB_BYTES
defc TCB_A_ITEM         = TCB_A + TCB_ITEM
defc TCB_B_ITEM         = TCB_B + TCB_ITEM
defc TCB_IDLE_ITEM      = TCB_IDLE + TCB_ITEM

defc VEC_PRT0           = 0xE4
defc VEC_ASCI0          = 0xEE
defc VEC_ASCI1          = 0xF0

defc SRC_PRT            = 1
defc SRC_ASCI0          = 2
defc SRC_ASCI1          = 3

; Host ports. Not on-chip addresses. The ticks model watches them.
; 0x30 is left for the ticks -iotimer hook if a later run wants it.
; PORT_HOLD asks the model to skip one poll. ticks has no Z80 EI-delay,
; so EI / RETI would otherwise nest on the kernel stack.
defc PORT_OFF           = 0x20
defc PORT_HOLD          = 0x21
defc PORT_FLOOD         = 0x22
defc PORT_STOP          = 0x23
defc PORT_WORST         = 0x24

defc NEST_LIMIT         = 4
