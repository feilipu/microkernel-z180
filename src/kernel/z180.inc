; src/kernel/z180.inc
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
; SC131 constants for the shipped system. Internal I/O is relocated to 0xC0.
; The bank window is 0x0000-0xEFFF and common is 0xF000-0xFFFF.
; CBAR is 0xF0, CBR is 0xF0, and the system BBR is 0x80.
; Sections below: reset and I/O ports, PRT, ASCI, MMU, memory map, TCB and
; list layout, syscall function numbers, frame layout, host model ports,
; and queue sizes. Values are read by the static checkers out of this file,
; so a rename here renames the proof contract too.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc TMDR0L             = 0xCC
defc RLDR0L             = 0xCE
defc RLDR0H             = 0xCF
defc TCR                = 0xD0
defc IL                 = 0xF3
defc ITC                = 0xF4
defc CBR                = 0xF8
defc BBR                = 0xF9
defc CBAR               = 0xFA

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
defc DMODE_MMOD         = 0x02
defc DSTAT_DE0          = 0x40

defc TCR_TIE0           = 0x10
defc TCR_TDE0           = 0x01
defc TCR_RUN            = TCR_TIE0 | TCR_TDE0

; PHI = 36.864 MHz. PRT /20, reload 7199 is 256 Hz. 115200 8N2 is 3520 T.
defc PHI_HZ             = 36864000
defc CHAR_T             = 3520
defc PRT_RELOAD         = 7199
defc TICK_T             = (PRT_RELOAD + 1) * 20
defc TICK_HZ            = 256

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
; Initial SP. push writes the two bytes below SP, so the vector table stays put.
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128
defc KERNEL_CANARY      = STACK_TOP - STACK_BYTES - 1
defc CANARY_KERNEL      = 0x5A
defc CANARY_TASK        = 0xA5

defc BBR_SYSTEM         = 0x80
defc BBR_A              = 0x90
defc BBR_B              = 0xA0
defc BBR_C              = 0xB0
defc BBR_SPARE          = 0xC0

; Hole below the filesystem. Ready lists and TCBs are written here
; after the bank copy, and only while BBR is the system bank.
defc KDATA              = 0x0200
defc CODE_ORIGIN        = 0x0400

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
defc PRIO_DISK          = 2
; Monitor task. Highest task priority. Hardware interrupt service
; stays above every task. Boot inserts this task ready.
defc PRIO_SHELL         = 3
; Proof image. These words sit in the system bank.
; The product image defines the same names in common RAM.
IFNDEF PRODUCT
        defc PRODUCT    = 0
ENDIF
; Seven client banks. The task table and the disk reap table are
; sized from this count in both images.
defc CLIENT_N           = 7
        IF PRODUCT
; Shell client bank. Physical 0xF0000-0xFEFFF. Common RAM stays
; at 0xFF000. A stack frame in the ROM window does not stick.
defc BBR_SHELL          = 0xF0
defc BBR_ROM            = 0x00
; Seven CP/M banks. Physical 0x80000-0xEEFFF. The shell is not one.
defc BBR_CL0            = 0x80
defc BBR_CL1            = 0x90
defc BBR_CL2            = 0xA0
defc BBR_CL3            = 0xB0
defc BBR_CL4            = 0xC0
defc BBR_CL5            = 0xD0
defc BBR_CL6            = 0xE0
; CP/M image in the socket file. Page 0x20 is physical 0x20000.
defc CPM_SRC_BBR        = 0x20
defc CPM_DST            = 0xE000
defc CPM_LEN            = 0x0F7E
        ENDIF
        IF !PRODUCT
defc READY0             = KDATA
defc READY1             = READY0 + LIST_SIZE
defc READY2             = READY1 + LIST_SIZE
defc READY3             = READY2 + LIST_SIZE
defc READY_TOP          = READY0 + (READY_LISTS - 1) * LIST_SIZE
        ENDIF

; The entry frame a running task's interrupt or CALL would otherwise
; push on the task stack. The kernel saves it in the TCB's own slot and
; leaves only the 2-byte hardware return PC on the task stack, so the
; program owns every byte of its TPA below 0xE906.
defc FRAME_BYTES        = 22
defc FRAME_A            = 21
; Common-RAM bounce for build_frame. The gap is above the product
; ASCI1 transmit ring (ends 0xFE7F) and below the BIOS table (0xFF00).
defc FRAME_TMP          = 0xFE80
; Entry AF scratch. A stub saves AF here before it switches SP, so it
; never writes over the hardware return PC at the interrupted SP.
defc ENTRY_AF_TOP       = 0xFE9A

defc TCB_SP             = 0
defc TCB_BBR            = 2
defc TCB_I              = 3
defc TCB_PRIO           = 4
defc TCB_STATE          = 5
defc TCB_SVC            = 6
defc TCB_RES            = 7
defc TCB_ITEM           = 8
; Kernel-owned copy of the register image. The layout is the task-stack
; order: IY, IX, HL', DE', BC', AF', HL, DE, BC, IFF, AF.
defc TCB_FRAME          = TCB_ITEM + ITEM_SIZE
defc TCB_BYTES          = TCB_FRAME + FRAME_BYTES

defc STATE_READY        = 0
defc STATE_BLOCKED      = 1

        IF !PRODUCT
; The proof image packs six TCBs, each with its 22-byte frame slot,
; from 0x0228 to 0x0317. The ready lists end at 0x0227.
defc TCB_DISK           = 0x0228
defc TCB_A              = TCB_DISK + TCB_BYTES
defc TCB_B              = TCB_A + TCB_BYTES
defc TCB_C              = TCB_B + TCB_BYTES
defc TCB_IDLE           = TCB_C + TCB_BYTES
defc TCB_SHELL          = TCB_IDLE + TCB_BYTES
; Port binding and the taker. System-bank RAM, after the last TCB.
defc PORT_TASK0         = TCB_SHELL + TCB_BYTES
defc PORT_TASK1         = PORT_TASK0 + 2
defc SHELL_FROM         = PORT_TASK1 + 2
defc SHELL_RAN          = SHELL_FROM + 2
defc TCB_DISK_ITEM      = TCB_DISK + TCB_ITEM
defc TCB_A_ITEM         = TCB_A + TCB_ITEM
defc TCB_B_ITEM         = TCB_B + TCB_ITEM
defc TCB_C_ITEM         = TCB_C + TCB_ITEM
defc TCB_IDLE_ITEM      = TCB_IDLE + TCB_ITEM
defc TCB_SHELL_ITEM     = TCB_SHELL + TCB_ITEM
        ENDIF

defc VEC_PRT0           = 0xE4
defc VEC_ASCI0          = 0xEE
defc VEC_ASCI1          = 0xF0

defc SRC_PRT            = 1
defc SRC_ASCI0          = 2
defc SRC_ASCI1          = 3
defc SRC_SYSCALL        = 4

; C is the function. E is the small argument. B is the console port
; for the console calls: 0 is ASCI0, 1 is ASCI1.
defc FN_ACCEPT          = 1
defc FN_DONE            = 3
defc FN_CONST           = 4
defc FN_CONIN           = 5
defc FN_CONOUT          = 6
defc FN_DISK            = 7
defc FN_YIELD           = 8
; Block the disk thread until another FN_DISK is queued. The in-service
; disk_waiter is left alone. The pair proof uses this to open a window
; a lower-priority user can enter.
defc FN_PAUSE           = 9
; Stop the calling task. Warm boot and TRAP use this so one bank
; exits and the others keep running.
defc FN_KILL            = 10
; Copy the COM at com_image into banks B and C and ready those tasks.
defc FN_COM             = 11
; The caller is the task bound to a serial port. Block it and ready
; the monitor. Any other caller is refused with A = 0xFF.
defc FN_SHELL           = 12
; Monitor only. Block the monitor and ready the task that took it.
; A release with no taker only blocks the monitor.
defc FN_RELEASE         = 13
; Monitor only. Create one client task. The proof accepts 0, 1, or 2.
; The product accepts 0 through 6 for banks 0x80 through 0xE0.
; The proof binds bank A to ASCI0 and bank B to ASCI1.
; The product binds ASCI0 to the shell in shell_bind and leaves
; ASCI1 clear. cpm n on a running client binds this port to it.
; The shell steps one with Ctrl-[ and Ctrl-]; a client owner
; receives those bytes as data and steps with the Ctrl-\ prefix.
; port_wake_new readies a blocked task that gains the port, unless
; it is the disk waiter or already on a console chain. A client
; with no port yields in BIOS CONIN and stays ready. The shell
; with no port parks in the console gate.
defc FN_CLIENT          = 14
; Monitor only. E selects disk, A, B, C, idle, or the monitor.
; A returns that task's state. A client that has not been created
; returns 0xFF.
defc FN_LOOK            = 15
; Monitor only. E is 0, 1, or 2. Clear that client. A is 0, or
; 0xFF when that client has not been created.
defc FN_CLEAR           = 16
; Monitor only. B is the ASCI port, 0 or 1. E is the client 0 through
; 6, or 0xFF for the shell. A is 0 when the port is bound, or 0xFF
; on a bad argument. The shell may be left with no port.
; The shell steps that port with Ctrl-[ (0x1B) and Ctrl-] (0x1D).
; A client owner receives both as data and steps with Ctrl-\ first.
defc FN_BIND            = 17
; Block until this task owns a serial port. The client BIOS does
; not call this. A client with no port yields and stays ready.
defc FN_PWAIT           = 20

; One nested frame is the hardware PC plus FRAME_BYTES, 24 bytes.
; Five frames are 120 bytes. SP is then 0xFF68, nine bytes above the
; canary. The sixth frame writes through KERNEL_CANARY. Depth 5
; refuses another enable. The receive drain does not enable inside
; the FIFO, so one port is one entry. The transmit check does not
; enable either. A burst does not stack a frame per byte.
defc NEST_LIMIT         = 5

defc PORT_OFF           = 0x20
defc PORT_HOLD          = 0x21
defc PORT_PHASE         = 0x22
defc PORT_STOP          = 0x23
defc PORT_WAIT          = 0x24
defc PORT_BANNER        = 0x28

defc PORT_DISK_E        = 0x30
defc PORT_DISK_D        = 0x31
defc PORT_DISK_C        = 0x32
defc PORT_DISK_B        = 0x33
defc PORT_DISK_L        = 0x34
defc PORT_DISK_H        = 0x35
defc PORT_DISK_CMD      = 0x36
defc PORT_MARK          = 0x37

defc PHASE_IDLE         = 0
defc PHASE_FLOOD        = 2

; Waiters besides the one disk_waiter currently in service.
defc Q_SLOTS            = 2

; Disk queue and serial waiter lists.
; Proof: system-bank RAM. The tick maps that bank before the walk.
; Product: the same names are labels in the shell bank at KDATA.
; The rings are common RAM at 0xFB80. serve does not switch BBR
; and does not write the shell bank to store a byte.
        IF !PRODUCT
defc q_count            = SHELL_RAN + 1
defc q_head             = q_count + 1
defc q_tail             = q_head + 1
defc q_waiters          = q_tail + 1
defc disk_waiter        = q_waiters + (Q_SLOTS * 2)
; One chain per port. The head word is zero when nobody is waiting.
; A blocked task's ITEM_NEXT is the next waiter. Ready-list insert
; uses that word only after the task has left the chain.
defc cq0_head           = disk_waiter + 2
defc cq1_head           = cq0_head + 2
defc conin_port         = cq1_head + 2
defc wait_tx0           = conin_port + 1
defc wait_tx1           = wait_tx0 + 2
; SHELL_WAIT is 1 while the monitor is blocked in FN_RELEASE.
; CLIENT_HAVE is one byte per client. The proof leaves both at zero.
defc SHELL_WAIT         = wait_tx1 + 2
defc CLIENT_HAVE        = SHELL_WAIT + 1
        ENDIF
defc TCB_LINK           = TCB_ITEM + ITEM_NEXT
