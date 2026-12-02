; Host proof for increment 9.
;
; Logical map after CBAR = 0xF0. Five banks are a DMA copy of
; 0x0000-0xEFFF from the loaded image. Common is one physical copy.
;
;   0x0000-0x01FF   reset stub and the task DMA buffers
;   0x0200-0x03FF   ready lists and TCBs, system bank only
;   0x0400-CCP      mini-FAT, the disk ROM, the disk thread, tasks
;   CCP-0xF000      per-bank BDOS stub
;   0xF000-0xFFFF   ASCI rings, the nucleus, this proof

        INCLUDE "z180.inc"
        INCLUDE "bank.inc"

        ; The stock preambles are not linked. docs/z88dk-additions.md
        ; preamble-mmu, preamble-timer, preamble-device-init.
        ; code_lib and bss_compiler have no ORG. The published minifat
        ; objects append after code_bank0. The pack must end at or
        ; below CCP_ORG-0x800. mk/z88dk_link.py checks that.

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
        ; The loop stays below 0xF000. CBR is 0 for the read and 0xF0
        ; for the store. Host proofs leave MK_SEAL unset, so seal()
        ; cannot hide a missing copy.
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
        INCLUDE "disk.asm"
        INCLUDE "page0.asm"
        INCLUDE "spawn.asm"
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
        ; Shipped asm_asci1_init programs 9600. The board rate is 115200.
        ld a, 0x01
        out0 (CNTLB1), a
        ld a, PRT_RELOAD & 0xFF
        out0 (RLDR0L), a
        ld a, PRT_RELOAD / 256
        out0 (RLDR0H), a
        ld a, TCR_RUN
        out0 (TCR), a

        ; in_kernel is set and SP is STACK_TOP. The copies run enabled
        ; so the host poll can advance the DMA. A strike is kernel mode
        ; and does not save a task SP.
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
        ld a, BBR_SPARE
        call install_bank
        call spawn_prove
        di

        ld a, BBR_A
        call plant_page0
        ld a, BBR_B
        call plant_page0
        ld a, BBR_C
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
        ld iy, READY0
        ld ix, TCB_IDLE_ITEM
        ld de, TCB_IDLE
        call insert_end

        ld a, PHASE_FLOOD
        out (PORT_PHASE), a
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

; A = bank. RST slots return through rst_land. The default FCB is
; 36 bytes at 0x005C, which overlaps the Z180 NMI vector at 0x0066,
; so the NMI jump is written after the FCB is zeroed. The default
; DMA buffer begins at 0x0080.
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
        ; Entering halt is the last step of committing to idle. EI is
        ; immediately before it, so a pending interrupt is the one that
        ; ends this halt. An instruction between them consumes that
        ; interrupt, and halt then waits for another.
        ld a, 0xE0
        out0 (IL), a
idle_ei:
        ei
        halt
        jr idle_task

; Programmed from dma_src_bbr, dma_dst_bbr, dma_src, dma_dst, dma_len.
; Bank nibble is BBR >> 4. DMODE is 0, cycle-steal.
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
probe_byte:     defb 0

frame_top:      defw 0
frame_tcb:      defw 0
frame_ksp:      defw 0
frame_sp:       defw 0
frame_pc:       defw 0
frame_bbr:      defb 0

spawn_over:     defb 0
spawn_fit:      defb 0
canary_byte:    defb 0
spare_byte:     defb 0
a_phase:        defb 0
b_phase:        defb 0
b_count:        defw 0
c_count:        defw 0
b_snap:         defw 0
c_snap:         defw 0
dir_hello:      defb 0
dir_onlyb:      defb 0
dir_n:          defw 0
dir_idx:        defb 0
srch_ok:        defb 0
hello_ok:       defb 0
copy_ok:        defb 0
cs_ok:          defb 0
grow_ok:        defb 0
bd_ok:          defb 0
cd_ok:          defb 0
bonly_ok:       defb 0
a_oth:          defb 0
a_n:            defw 0
hello_rc:       defb 0
copy_rc:        defb 0
wait_mask:      defb 0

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
