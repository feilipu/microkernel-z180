; tests/io/personality/image/z180.inc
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
; Stage register file. The shipped constants are src/kernel/z180.inc.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; SC131 constants for the increment-7 CP/M console.
; Internal I/O is relocated to 0xC0. The ASCI rings and their driver
; body are the shipped pieces, adapted in at build time.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc TMDR0L             = 0xCC
defc RLDR0L             = 0xCE
defc RLDR0H             = 0xCF
defc TCR                = 0xD0
defc IL                 = 0xF3
defc ITC                = 0xF4
; CNTLB1 comes from the generated asci.inc. Do not defc it here.
defc CBR                = 0xF8
defc BBR                = 0xF9
defc CBAR               = 0xFA

; DMA0. Cycle-steal memory++ to memory++ is DMODE 0. Burst would set
; the mode bit and is not what this increment writes.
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

defc TCR_TIE0           = 0x10
defc TCR_TDE0           = 0x01
defc TCR_RUN            = TCR_TIE0 | TCR_TDE0

; PHI = 36.864 MHz. PRT counts PHI/20. Reload 7199 is 256 Hz.
; 115200 8N2 is 11 bit times: 36864000 / 115200 * 11 = 3520 T-states.
defc PHI_HZ             = 36864000
defc CHAR_T             = 3520
defc PRT_RELOAD         = 7199
defc TICK_T             = (PRT_RELOAD + 1) * 20

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128
defc KERNEL_CANARY      = STACK_TOP - STACK_BYTES - 1
defc CANARY_KERNEL      = 0x5A
defc CANARY_TASK        = 0xA5

defc BBR_SYSTEM         = 0x80
defc BBR_A              = 0x90
defc BBR_B              = 0xA0

defc IDLE_STACK_TOP     = 0x0800

; Hardware PC plus the FreeRTOS image. SP in the TCB points at it.
defc FRAME_BYTES        = 22
; Saved AF is the 11th word. A is the high byte of that word.
defc FRAME_A            = 21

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

defc READY_LISTS        = 4
defc PRIO_IDLE          = 0
defc PRIO_USER          = 1
defc READY0             = 0x0300
defc READY1             = READY0 + LIST_SIZE
defc READY2             = READY1 + LIST_SIZE
defc READY3             = READY2 + LIST_SIZE
defc READY_TOP          = READY0 + (READY_LISTS - 1) * LIST_SIZE

; TCB in the system bank. SP first, then BBR, I, priority, state.
defc TCB_SP             = 0
defc TCB_BBR            = 2
defc TCB_I              = 3
defc TCB_PRIO           = 4
defc TCB_STATE          = 5
defc TCB_SVC            = 6
defc TCB_RES            = 7
defc TCB_ITEM           = 8
defc TCB_BYTES          = 18

defc STATE_READY        = 0
defc STATE_BLOCKED      = 1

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
defc SRC_SYSCALL        = 4

; C is the function. B is the ASCI port. E is the CONOUT byte.
defc FN_CONST           = 1
defc FN_CONIN           = 2
defc FN_CONOUT          = 3

; The block window is still in the nucleus. The host model ignores
; PORT_WIN so a console read does not inject a lost-wakeup byte.
defc WAKE_N             = 1000

defc PORT_OFF           = 0x20
defc PORT_HOLD          = 0x21
defc PORT_PHASE         = 0x22
defc PORT_STOP          = 0x23
defc PORT_LAT           = 0x24
defc PORT_WIN           = 0x25
defc PORT_ASLEEP        = 0x26
defc PORT_AWAKE         = 0x27
defc PORT_BANNER        = 0x28
defc PORT_ONE           = 0x29
; Arms one PRT edge for the warm-boot window. The model holds it
; until IFF is on again.
defc PORT_WBOOT         = 0x2A

defc PHASE_WINDOW       = 0
defc PHASE_TYPED        = 1
defc PHASE_FLOOD        = 2
defc PHASE_LINE         = 3

defc NEST_LIMIT         = 4

defc BLOCK_BYTES        = 611
defc COM_ORIGIN         = 0x0100
defc RES_ORIGIN         = 0x0200
