; tests/storage/disk/image/z180.inc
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
; Frozen proof fixture for storage-disk.
; Stage register file. The shipped constants are src/kernel/z180.inc.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; SC131 constants for the increment-8 disk server.
; Internal I/O is relocated to 0xC0. The ASCI rings and asm_sd_* are
; the shipped drivers, adapted in at build time. Mini-FAT is the
; filesystem. The SD card timeouts are PRT ticks, not HBIOS ticks.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc TMDR0L             = 0xCC
defc RLDR0L             = 0xCE
defc RLDR0H             = 0xCF
defc TCR                = 0xD0
defc IL                 = 0xF3
; CNTLB1 comes from the generated asci.inc. Do not defc it here.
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
defc DSTAT_DE0          = 0x40

defc TCR_TIE0           = 0x10
defc TCR_TDE0           = 0x01
defc TCR_RUN            = TCR_TIE0 | TCR_TDE0

; PHI = 36.864 MHz. PRT counts PHI/20. Reload 7199 is 256 Hz.
; 115200 8N2 is 3520 T-states. 1024 ticks is 4 seconds.
defc PHI_HZ             = 36864000
defc CHAR_T             = 3520
defc PRT_RELOAD         = 7199
defc TICK_T             = (PRT_RELOAD + 1) * 20
defc TICK_HZ            = 256

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128
defc KERNEL_CANARY      = STACK_TOP - STACK_BYTES - 1
defc CANARY_KERNEL      = 0x5A
defc CANARY_TASK        = 0xA5

defc BBR_SYSTEM         = 0x80
defc BBR_CLIENT         = 0x90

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
defc READY0             = KDATA
defc READY1             = READY0 + LIST_SIZE
defc READY2             = READY1 + LIST_SIZE
defc READY3             = READY2 + LIST_SIZE
defc READY_TOP          = READY0 + (READY_LISTS - 1) * LIST_SIZE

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

defc TCB_DISK           = 0x0300
defc TCB_CLIENT         = TCB_DISK + TCB_BYTES
defc TCB_IDLE           = TCB_CLIENT + TCB_BYTES
defc TCB_DISK_ITEM      = TCB_DISK + TCB_ITEM
defc TCB_CLIENT_ITEM    = TCB_CLIENT + TCB_ITEM
defc TCB_IDLE_ITEM      = TCB_IDLE + TCB_ITEM

defc DISK_STACK         = 0xE000
defc CLIENT_STACK       = 0xE000
defc IDLE_STACK         = 0xC000

defc VEC_PRT0           = 0xE4
defc VEC_ASCI0          = 0xEE
defc VEC_ASCI1          = 0xF0

defc SRC_PRT            = 1
defc SRC_ASCI0          = 2
defc SRC_ASCI1          = 3
defc SRC_SYSCALL        = 4

; C is the function. E is the small argument.
defc FN_ACCEPT          = 1
defc FN_SUBMIT          = 2
defc FN_DONE            = 3

defc REQ_READ           = 1
defc REQ_TIMEOUT        = 2

defc Q_SLOTS            = 2
defc Q_STRIDE           = 16

; Named file the RAM disk image holds. 64 bytes, byte i is 0x5A+i.
defc FILE_BYTES         = 64
defc PATTERN0           = 0x5A

defc FRAME_BYTES        = 22
defc FRAME_A            = 21

defc NEST_LIMIT         = 4

defc PORT_OFF           = 0x20
defc PORT_HOLD          = 0x21
defc PORT_PHASE         = 0x22
defc PORT_STOP          = 0x23
defc PORT_BANNER        = 0x28
; Mount-probe select for the GPT hostile vectors. The model reads
; MK_DISK_GPT_PROBE: 0 serves the FAT16 card on the default path,
; nonzero reports the mount L/FS and stops (stage disk.asm disk_probe).
defc PORT_GPT_PROBE     = 0x29

; 1 start of the card wait, 2 end of it, 3 start of the named read,
; 4 end of the named read. The model records cycles and bytes.
defc PORT_MARK          = 0x37

defc PORT_DISK_E        = 0x30
defc PORT_DISK_D        = 0x31
defc PORT_DISK_C        = 0x32
defc PORT_DISK_B        = 0x33
defc PORT_DISK_L        = 0x34
defc PORT_DISK_H        = 0x35
defc PORT_DISK_CMD      = 0x36

defc PHASE_FLOOD        = 2
