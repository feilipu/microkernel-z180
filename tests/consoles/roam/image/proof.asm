; tests/consoles/bank-switch/image/proof.asm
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
; Frozen proof fixture for consoles-bank-switch.
; Console attach, drive map, and relog proof. Enter at start; proof runs
; from proof_main. Roam proof entry: console roam, drop-to-shell, and
; start-via-shell. This image is the roam stage.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for console bank-switch and per-bank drives.
;
; Logical map after CBAR = 0xF0. Four banks are a DMA copy of
; 0x0000-0xEFFF from the loaded image. Common is one physical copy.
;
;   0x0000-0x01FF   reset stub and the task DMA buffers
;   0x0200-0x03FF   ready lists, detached-console bytes, and TCBs
;   0x0400-CCP      mini-FAT, the disk ROM, policy, tasks
;   CCP-0xF000      per-bank BDOS stub
;   0xF000-0xFFFF   ASCI rings, the nucleus, this proof

        INCLUDE "z180.inc"
        INCLUDE "bank.inc"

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

        INCLUDE "ramdisk.asm"
        INCLUDE "bdos_disk.inc"
        INCLUDE "policy.asm"
        INCLUDE "disk.asm"
        INCLUDE "page0.asm"
        INCLUDE "tasks.asm"

bank_code_end:

        SECTION code_lib
        SECTION bss_compiler

        SECTION code_bdos
        ORG CCP_ORG

        INCLUDE "bdos.asm"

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
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a
        call asm_asci0_init
        call asm_asci1_init
        ld a, 0x01
        out0 (CNTLB1), a
        ld a, PRT_RELOAD & 0xFF
        out0 (RLDR0L), a
        ld a, PRT_RELOAD / 256
        out0 (RLDR0H), a
        ld a, TCR_RUN
        out0 (TCR), a

install_ei:
        ei
        ld a, BBR_SYSTEM
        call install_bank
        ld a, BBR_A
        call install_bank
        ld a, BBR_B
        call install_bank
        ld a, BBR_C
        call install_bank
        ld a, BBR_D
        call install_bank
        ld a, BBR_E
        call install_bank
        ld a, BBR_F
        call install_bank
        ld a, BBR_G
        call install_bank
        di

        ld a, BBR_A
        call plant_page0
        ld a, BBR_B
        call plant_page0
        ld a, BBR_C
        call plant_page0
        ld a, BBR_D
        call plant_page0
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
        ld hl, CCP_ORG
        ld de, TCB_DISK
        call build_frame
        ld a, PRIO_DISK
        ld (TCB_DISK + TCB_PRIO), a

        ld hl, task_a
        ld (frame_pc), hl
        ld c, BBR_A
        ld hl, CCP_ORG
        ld de, TCB_A
        call build_frame
        ld a, PRIO_USER
        ld (TCB_A + TCB_PRIO), a

        ld hl, task_b
        ld (frame_pc), hl
        ld c, BBR_B
        ld hl, CCP_ORG
        ld de, TCB_B
        call build_frame
        ld a, PRIO_USER
        ld (TCB_B + TCB_PRIO), a

        ld hl, task_c
        ld (frame_pc), hl
        ld c, BBR_C
        ld hl, CCP_ORG
        ld de, TCB_C
        call build_frame
        ld a, PRIO_USER
        ld (TCB_C + TCB_PRIO), a

        ld hl, task_shell
        ld (frame_pc), hl
        ld c, BBR_D
        ld hl, CCP_ORG
        ld de, TCB_D
        call build_frame
        ld a, PRIO_USER
        ld (TCB_D + TCB_PRIO), a

        ld hl, idle_task
        ld (frame_pc), hl
        ld c, BBR_SYSTEM
        ld hl, CCP_ORG - 0x400
        ld de, TCB_IDLE
        call build_frame
        ld a, PRIO_IDLE
        ld (TCB_IDLE + TCB_PRIO), a

        ld iy, READY2
        ld ix, TCB_DISK_ITEM
        ld de, TCB_DISK
        call insert_end
        ld iy, READY1
        ld ix, TCB_A_ITEM
        ld de, TCB_A
        call insert_end
        ld iy, READY1
        ld ix, TCB_B_ITEM
        ld de, TCB_B
        call insert_end
        ld iy, READY1
        ld ix, TCB_C_ITEM
        ld de, TCB_C
        call insert_end
        ld iy, READY1
        ld ix, TCB_D_ITEM
        ld de, TCB_D
        call insert_end
        ld iy, READY0
        ld ix, TCB_IDLE_ITEM
        ld de, TCB_IDLE
        call insert_end

        ld a, 1
        ld (in_kernel), a
        jp nu_decision

; A = destination BBR. Copies the loaded image's bank window.
install_bank:
        ld (dma_dst_bbr), a
        xor a
        ld (dma_src_bbr), a
        ld hl, 0
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, CA1_ORIGIN
        ld (dma_len), hl
        jp dma_span

; A = bank. RST slots return through rst_land. The default FCB overlaps
; the Z180 NMI vector, so the NMI jump is written after the FCB is zeroed.
plant_page0:
        out0 (BBR), a
        ld a, 0xC3
        ld (0x0000), a
        ld hl, bios_wboot
        ld (0x0001), hl
        xor a
        ld (0x0003), a
        ld (0x0004), a
        ld a, 0xC3
        ld (0x0005), a
        ld hl, _cpm_bdos_fbase
        ld (0x0006), hl
        ld hl, 0x0008
        ld b, 7
plant_rst:
        ld (hl), 0xC3
        inc hl
        ld (hl), rst_land & 0xFF
        inc hl
        ld (hl), rst_land / 256
        inc hl
        ld de, 5
        add hl, de
        djnz plant_rst
        ld hl, 0x005C
        ld b, 36
        xor a
plant_fcb:
        ld (hl), a
        inc hl
        djnz plant_fcb
        ld a, 0xC3
        ld (0x0066), a
        ld hl, nmi_land
        ld (0x0067), hl
        xor a
        ld (0x0080), a
        ret

; C = bank, HL = stack top, DE = tcb. IFF is off.
build_frame:
        ld (frame_top), hl
        ld (frame_tcb), de
        ld hl, 0
        add hl, sp
        ld (frame_ksp), hl
        ld a, c
        ld (frame_bbr), a
        out0 (BBR), a
        ld hl, (frame_top)
        ld de, STACK_BYTES + 1
        or a
        sbc hl, de
        ld (hl), CANARY_TASK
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
        ld a, 0xE0
        out0 (IL), a
idle_ei:
        ei
        halt
        jr idle_task

dma_span:
        ld a, (dma_src_bbr)
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        out0 (SAR0B), a
        ld hl, (dma_src)
        ld a, h
        out0 (SAR0H), a
        ld a, l
        out0 (SAR0L), a
        ld a, (dma_dst_bbr)
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        out0 (DAR0B), a
        ld hl, (dma_dst)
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

proof_done:
        di
        halt

dma_src_bbr:    defb 0
dma_dst_bbr:    defb 0
dma_src:        defw 0
dma_dst:        defw 0
dma_len:        defw 0

frame_top:      defw 0
frame_tcb:      defw 0
frame_ksp:      defw 0
frame_sp:       defw 0
frame_pc:       defw 0
frame_bbr:      defb 0

; One copy, in common. Started banks share these counters with the
; model. Relog zeroes a bank and must not clear these.
a_sent:         defb 0
b_sent:         defb 0
flush_n:        defb 0
g_sent:         defb 0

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
