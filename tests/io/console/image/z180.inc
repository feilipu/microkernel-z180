; tests/io/console/image/z180.inc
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
; Frozen proof fixture for io-console.
; Stage register file. The shipped constants are src/kernel/z180.inc.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; SC131 constants for the increment-6 blocking console.
; Internal I/O is relocated to 0xC0. Port numbers match the z88dk
; SCZ180 headers. The ASCI rings and their driver body are the shipped
; pieces, adapted in at build time; this file is the nucleus around them.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

; ASCI port numbers and status bits come from the adapted driver.
defc TMDR0L             = 0xCC
defc RLDR0L             = 0xCE
defc RLDR0H             = 0xCF
defc TCR                = 0xD0
defc IL                 = 0xF3
; CNTLB1 comes from the generated asci.inc. Do not defc it here.
defc CBR                = 0xF8
defc BBR                = 0xF9
defc CBAR               = 0xFA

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

defc TASK_STACK_TOP     = 0xEF00
defc TASK_CANARY        = TASK_STACK_TOP - STACK_BYTES - 1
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

; TCB in BANK_0. SP first, then BBR, I, priority, state, the pending
; syscall, and the list item. State BLOCKED means the item is off the
; ready list. SVC non-zero means resume patches A and returns with RET.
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

; BIOS-shaped functions on the one common entry. C is the function.
; CONOUT takes the byte in E. CONST is the other console and yields
; when its ring is empty. CONIN blocks on ASCI0.
defc FN_CONST           = 1
defc FN_CONIN           = 2
defc FN_CONOUT          = 3

; Thousand lost-wakeup injections, then a typed line, then a paced
; flood the echo task must reproduce. YIELD_NEED is the empty-ring
; CONST proof before any of that.
defc WAKE_N             = 1000
defc TYPED_N            = 18
defc FLOOD_N            = 64
defc ECHO_N             = WAKE_N + TYPED_N + FLOOD_N
defc YIELD_NEED         = 32

defc PORT_OFF           = 0x20
defc PORT_HOLD          = 0x21
defc PORT_PHASE         = 0x22
defc PORT_STOP          = 0x23
defc PORT_LAT           = 0x24
defc PORT_WIN           = 0x25
defc PORT_ASLEEP        = 0x26
defc PORT_AWAKE         = 0x27
defc PORT_BANNER        = 0x28

defc PHASE_WINDOW       = 0
defc PHASE_TYPED        = 1
defc PHASE_FLOOD        = 2

defc NEST_LIMIT         = 4
