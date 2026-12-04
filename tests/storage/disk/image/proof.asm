; tests/storage/disk/image/proof.asm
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
; Disk server proof. Enter at start; proof runs from proof_main.
; The shipped server is src/disk/disk.asm (disk_thread).
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for the increment-8 disk server.
;
; Logical map after CBAR = 0xF0. Both task banks are a DMA copy of
; 0x0000-0xEFFF from the loaded image. Common is one physical copy.
;
;   0x0000-0x01FF   reset stub. jp proof_main.
;   0x0200-0x03FF   ready lists and TCBs, written after the copy,
;                   and only while BBR is the system bank.
;   0x0400-0xEFFF   mini-FAT, the RAM-disk backend, the card wait,
;                   the disk thread, and the client.
;   0xF000-0xFFFF   ASCI rings, the nucleus, this proof.
;
; The disk thread is priority 2 in BANK_0. The client is priority 1
; in the user bank. Mount, the named read, and the card wait all run
; with the ASCI0 flood armed. Writes stay deferred.

        INCLUDE "z180.inc"
        INCLUDE "sdconst.inc"

        ; The stock preambles are not linked. docs/z88dk-additions.md
        ; preamble-mmu, preamble-timer, preamble-device-init.
        ; code_lib, code_driver, code_clib, code_l, and bss_compiler
        ; are introduced here with no ORG so the published objects
        ; append after code_bank0. tools/z88dk_link.py lists this file
        ; first. It does not assign those origins.

        SECTION code_reset
        ORG 0

start:
        di
        ld a, IO_BASE
        out0 (ICR_RESET), a
        ld a, 0xF0
        out0 (CBAR), a
        xor a
        out0 (BBR), a
        ; Copy common into physical 0xFF000 before any fetch from it.
        ; The loop stays below 0xF000. Host proofs leave MK_SEAL unset.
        xor a
        out0 (CBR), a
        ld hl, CA1_ORIGIN
        ld bc, 0x1000
copy_ca1:
        ld a, (hl)
        ld e, a
        ld a, 0xF0
        out0 (CBR), a
        ld a, e
        ld (hl), a
        xor a
        out0 (CBR), a
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, copy_ca1
        ld a, 0xF0
        out0 (CBR), a
        ld sp, STACK_TOP
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        im 2
        jp proof_main

        SECTION bss_bank0
        ORG KDATA

        defs CODE_ORIGIN - KDATA

        SECTION code_bank0
        ORG CODE_ORIGIN

; Bank-resident disk server. The copy places this in both banks.
; mini-FAT and CSI/O follow in the sections named below.
        INCLUDE "ramdisk.asm"
        INCLUDE "sdtime.asm"
        INCLUDE "disk.asm"
        INCLUDE "client.asm"

        SECTION code_lib
        SECTION code_driver
        SECTION code_clib
        SECTION code_l
        SECTION bss_compiler

        SECTION data_asci0_rx
        ORG CA1_ORIGIN

asci0RxBuffer:  defs 0x100, 0

        SECTION data_asci0_tx
        ORG CA1_ORIGIN + 0x100

asci0TxBuffer:  defs 0x080, 0

        SECTION data_asci1_rx
        ORG CA1_ORIGIN + 0x200

asci1RxBuffer:  defs 0x100, 0

        SECTION data_asci1_tx
        ORG CA1_ORIGIN + 0x300

asci1TxBuffer:  defs 0x080, 0

        SECTION code_common
        ORG CA1_ORIGIN + 0x380

        INCLUDE "asci.inc"
        INCLUDE "nucleus.asm"

proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ; SP is already STACK_TOP from the reset stub. IFF is still off.
        ld a, 1
        ld (in_kernel), a
        call asm_asci0_init
        call asm_asci1_init
        ; Shipped asm_asci1_init programs 9600. The board rate is 115200.
        ld a, 0x01
        out0 (CNTLB1), a
        ld a, PRT_RELOAD & 0xFF
        out0 (RLDR0L), a
        ld a, PRT_RELOAD / 256
        out0 (RLDR0H), a
        ld a, TCR_RUN
        out0 (TCR), a

; Cycle-steal copies the bank window into BANK_0 and the user bank.
; in_kernel is set and SP is the kernel stack. The copy runs enabled
; so the host poll can advance the DMA. A strike is kernel mode and
; does not save a task SP.
install_ei:
        ei
        ld a, BBR_SYSTEM
        ld hl, 0
        ld bc, CA1_ORIGIN
        call dma_copy
        call dma_wait
        ld a, BBR_CLIENT
        ld hl, 0
        ld bc, CA1_ORIGIN
        call dma_copy
        call dma_wait
        di

        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP

        ld ix, READY0
        call list_init
        ld ix, READY1
        call list_init
        ld ix, READY2
        call list_init
        ld ix, READY3
        call list_init

        ld hl, disk_thread
        ld (frame_pc), hl
        ld c, BBR_SYSTEM
        ld hl, DISK_STACK
        ld de, TCB_DISK
        call build_frame
        ld a, PRIO_DISK
        ld (TCB_DISK + TCB_PRIO), a

        ld hl, client_task
        ld (frame_pc), hl
        ld c, BBR_CLIENT
        ld hl, CLIENT_STACK
        ld de, TCB_CLIENT
        call build_frame
        ld a, PRIO_USER
        ld (TCB_CLIENT + TCB_PRIO), a

        ld hl, idle_task
        ld (frame_pc), hl
        ld c, BBR_SYSTEM
        ld hl, IDLE_STACK
        ld de, TCB_IDLE
        call build_frame
        ld a, PRIO_IDLE
        ld (TCB_IDLE + TCB_PRIO), a

        ld iy, READY2
        ld ix, TCB_DISK_ITEM
        ld de, TCB_DISK
        call insert_end
        ld iy, READY1
        ld ix, TCB_CLIENT_ITEM
        ld de, TCB_CLIENT
        call insert_end
        ld iy, READY0
        ld ix, TCB_IDLE_ITEM
        ld de, TCB_IDLE
        call insert_end

; Flood before the first decision, so mount, the read, and the card
; wait all run while ASCI0 is receiving. RTS stops the model.
        ld a, PHASE_FLOOD
        out (PORT_PHASE), a
        ld a, 1
        ld (in_kernel), a
        jp nu_decision

; C = bank, HL = stack top, DE = tcb. IFF is off. The frame matches
; the nucleus image: PC under 11 words, IFF word has overflow set.
build_frame:
        ld (frame_top), hl
        ld (frame_tcb), de
        ld hl, 0
        add hl, sp
        ld (frame_ksp), hl
        ld a, c
        ld (frame_bbr), a
        out0 (BBR), a
        ld a, CANARY_TASK
        ld (task_canary), a
        ld hl, (frame_top)
        ld sp, hl
        ld hl, (frame_pc)
        push hl
        xor a
        push af
        ld a, 0x7F
        inc a
        push af
        xor a
        ld b, 9
build_push:
        push af
        djnz build_push
        ld hl, 0
        add hl, sp
        ld (frame_sp), hl
        ld hl, (frame_ksp)
        ld sp, hl
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld hl, (frame_tcb)
        ld de, (frame_sp)
        ld (hl), e
        inc hl
        ld (hl), d
        inc hl
        ld a, (frame_bbr)
        ld (hl), a
        inc hl
        ld (hl), 0xFF
        ret

idle_task:
        ; Entering halt is the last step of committing to idle. EI is
        ; immediately before it, so a pending interrupt is the one that
        ; ends this halt. An instruction between them consumes that
        ; interrupt, and halt then waits for another.
idle_ei:
        ei
        halt
        jr idle_task

; A = bank. HL = logical source and destination. BC = byte count.
; SAR bank is 0, the loaded image. DAR bank is BBR >> 4. DMODE is 0,
; memory++ to memory++, cycle-steal. The model moves the bytes.
dma_copy:
        ld (dma_len), bc
        ld (dma_ptr), hl
        ld b, a
        xor a
        out0 (SAR0B), a
        ld hl, (dma_ptr)
        ld a, h
        out0 (SAR0H), a
        ld a, l
        out0 (SAR0L), a
        ld a, b
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        out0 (DAR0B), a
        ld a, h
        out0 (DAR0H), a
        ld a, l
        out0 (DAR0L), a
        ld hl, (dma_len)
        ld a, h
        out0 (BCR0H), a
        ld a, l
        out0 (BCR0L), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a
        ret

dma_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_wait
        ret

puts:
        ld a, (hl)
        or a
        ret z
        call putc
        inc hl
        jr puts

putc:
        out (TDR0), a
        ret

; HL unsigned, no leading zeros. The last digit is always printed.
putdec:
        push bc
        ld c, 0
        ld de, 10000
        call putdec_dig
        ld de, 1000
        call putdec_dig
        ld de, 100
        call putdec_dig
        ld de, 10
        call putdec_dig
        ld a, l
        add a, '0'
        call putc
        pop bc
        ret

putdec_dig:
        ld a, '0' - 1
putdec_loop:
        inc a
        or a
        sbc hl, de
        jr nc, putdec_loop
        add hl, de
        cp '0'
        jr nz, putdec_emit
        ld a, c
        or a
        ret z
        ld a, '0'
putdec_emit:
        ld c, 1
        jp putc

putdec8:
        push hl
        ld l, a
        ld h, 0
        call putdec
        pop hl
        ret

puthex8:
        push af
        rrca
        rrca
        rrca
        rrca
        call puthex_nib
        pop af
puthex_nib:
        and 0x0F
        add a, 0x30
        cp 0x3A
        jr c, putc
        add a, 7
        jr putc

proof_done:
        di
        halt

dma_len:        defw 0
dma_ptr:        defw 0
frame_top:      defw 0
frame_tcb:      defw 0
frame_ksp:      defw 0
frame_sp:       defw 0
frame_pc:       defw 0
frame_bbr:      defb 0

common_code_end:

        SECTION data_canary
        ORG KERNEL_CANARY

        defb CANARY_KERNEL

        SECTION code_vectors
        ORG VEC_BASE

        defw spur_isr
        defw spur_isr
        defw prt0_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw asci0_isr
        defw asci1_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
