; src/kernel/system.asm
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
; Shipped-system image definition and proof entry. The reset stub,
; install, threads, and proof below make the socket image.
;
; Logical map after CBAR = 0xF0. Five banks are a DMA copy of
; 0x0000-0xEFFF from the loaded image. Common is one physical copy.
;
;   0x0000-0x01FF   reset stub and the task DMA buffers
;   0x0200-0x03FF   ready lists, TCBs, and queue lists, system bank only
;   0x0400-CCP      mini-FAT, the disk ROM, the disk thread, tasks
;   CCP-0xF000      per-bank BDOS stub
;   0xC000-0xC37F   ASCI ring bytes in the system bank
;   0xF000-0xFFFF   nucleus, kernel stack, vectors. Counts stay here.

        INCLUDE "host.inc"
        INCLUDE "z180.inc"
        INCLUDE "bank.inc"

        IF PRODUCT
; Disk stack in the shell bank. Idle is 0x400 below CCP_ORG.
; The shell stack is CCP_ORG. 0x800 keeps the three frames apart.
defc DISK_STACK         = CCP_ORG - 0x800
        ENDIF

        ; The stock preambles are not linked.
        ; docs/upstream/z88dk-additions.md preamble-mmu, preamble-timer,
        ; preamble-device-init.
        ; code_lib and bss_compiler have no ORG. The published minifat
        ; objects append after code_bank0. The pack must end at or
        ; below CCP_ORG-0x800. tools/z88dk_link.py checks that.

        SECTION code_reset
        ORG 0

; start. Reset entry. Programs ICR/CBAR/BBR/CBR, copies Common Area 1
; into physical RAM, loads the kernel stack, selects IM2, and jumps to
; proof_main. Call. Hardware reset. Return. Never returns.
; Clobber. AF, BC, DE, HL.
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
; copy_ca1. Common Area 1 copy loop. Bounce-copies 4 KB through CBR so
; common code is in RAM before any fetch from it. Call. BC holds the
; remaining count, HL the address, CBR select in A. Return. Copied.
; Clobber. AF, BC, DE, HL.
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

; Product kernel data. Shell bank, not common. The scheduler maps
; BBR_SHELL before a walk. tick_count stays in common: the PRT stub
; increments it before that map. The proof image keeps the same names
; at these addresses with BBR_SYSTEM.
        IF PRODUCT
READY0:
        defs LIST_SIZE
READY1:
        defs LIST_SIZE
READY2:
        defs LIST_SIZE
READY3:
READY_TOP:
        defs LIST_SIZE
TCB_DISK:
        defs TCB_ITEM
TCB_DISK_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_A:
        defs TCB_ITEM
TCB_A_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_B:
        defs TCB_ITEM
TCB_B_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_C:
        defs TCB_ITEM
TCB_C_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_D:
        defs TCB_ITEM
TCB_D_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_E:
        defs TCB_ITEM
TCB_E_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_F:
        defs TCB_ITEM
TCB_F_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_G:
        defs TCB_ITEM
TCB_G_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_IDLE:
        defs TCB_ITEM
TCB_IDLE_ITEM:
        defs TCB_BYTES - TCB_ITEM
TCB_SHELL:
        defs TCB_ITEM
TCB_SHELL_ITEM:
        defs TCB_BYTES - TCB_ITEM
PORT_TASK0:
        defs 2
PORT_TASK1:
        defs 2
SHELL_FROM:
        defs 2
SHELL_RAN:
        defs 1
q_count:
        defs 1
q_head:
        defs 1
q_tail:
        defs 1
q_waiters:
        defs Q_SLOTS * 2
disk_waiter:
        defs 2
cq0_head:
        defs 2
cq1_head:
        defs 2
conin_port:
        defs 1
wait_tx0:
        defs 2
wait_tx1:
        defs 2
SHELL_WAIT:
        defs 1
CLIENT_HAVE:
        defs 7
; $ here is the offset from KDATA, not the absolute address.
        defs (CODE_ORIGIN - KDATA) - $
        ELSE
        defs CODE_ORIGIN - KDATA
        ENDIF

        SECTION code_bank0
        IF PRODUCT
        ORG 0x1000
; shell_main. The linked image enters here. The boot ROM in sector 0
; jumps to 0x1000 when the payload header matches. Bytes through
; 0x1FFF are the socket payload window. Bank code begins at 0x2000.
shell_main:
        jp proof_main
        defs 0x0FFD, 0
        ELSE
        ORG CODE_ORIGIN
        ENDIF

        INCLUDE "ramdisk.asm"
        INCLUDE "bdos_disk.inc"
        INCLUDE "disk.asm"
        INCLUDE "page0.asm"
        INCLUDE "spawn.asm"
        INCLUDE "tasks.asm"
        IF PRODUCT
        INCLUDE "monitor.asm"
        ENDIF

        IF PRODUCT
; Page-zero addresses the CCP calls by name. The BDOS entry is the
; linked stub, not a constant. __Exit is the common wake below.
        PUBLIC _cpm_iobyte
        PUBLIC _cpm_cdisk
        PUBLIC _cpm_ccp_tfcb
        PUBLIC _cpm_ccp_tbuff
        PUBLIC _cpm_ccp_tbase
        defc _cpm_iobyte     = 3
        defc _cpm_cdisk      = 4
        defc _cpm_ccp_tfcb   = 0x5C
        defc _cpm_ccp_tbuff  = 0x80
        defc _cpm_ccp_tbase  = 0x100
        ENDIF

; bank_code_end. End of the bank-window code region marker for the map.
; The packed library opens here, before the CCP section, so code_lib
; stays on the bank tail. The CCP is a separate section at 0xE000.
bank_code_end:
        SECTION code_lib
        SECTION bss_compiler

        IF PRODUCT
        SECTION rodata_lib
        ORG 0xE000
        INCLUDE "cpm22ccp.asm"
        ENDIF

        SECTION code_bdos
        ORG CCP_ORG

        INCLUDE "bdos.asm"

        ; Ring bytes live in the system bank. Each buffer stays aligned
        ; to its size: the driver rebuilds the low address with
        ; (ptr & (size-1)) | base. The four count bytes stay in common,
        ; inside the generated driver, so a client can read them.
        SECTION data_asci0_rx
        ORG 0xC000

asci0RxBuffer:  defs 0x100, 0

        SECTION data_asci0_tx
        ORG 0xC100

asci0TxBuffer:  defs 0x080, 0

        SECTION data_asci1_rx
        ORG 0xC200

asci1RxBuffer:  defs 0x100, 0

        SECTION data_asci1_tx
        ORG 0xC300

asci1TxBuffer:  defs 0x080, 0

        SECTION code_common
        ORG CA1_ORIGIN

        INCLUDE "asci.inc"
        INCLUDE "nucleus.asm"

; proof_main. System install and proof entry. Stores the kernel canary,
; starts PRT0, and DMA-copies the loaded bank into the system bank.
; It then maps that bank, starts both ASCI ports, copies the other
; banks, plants CP/M pages, proves spawn rules, frames
; the disk thread, idle, and the monitor. The monitor starts ready.
; It creates the client tasks. Then the decision runs.
; Call. Kernel stack live, in_kernel set, interrupts enabled for the copy.
; Return. Never returns; ends at proof_done. Clobber. AF, BC, DE, HL, IX, IY.
proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a
        ld a, PRT_RELOAD & 0xFF
        out0 (RLDR0L), a
        ld a, PRT_RELOAD / 256
        out0 (RLDR0H), a
        ld a, TCR_RUN
        out0 (TCR), a

        ; in_kernel is set and SP is STACK_TOP. The copies run enabled
        ; so the host poll can advance the DMA. A strike is kernel mode
        ; and does not save a task SP. BBR is still the loaded bank.
        ; install_bank lives in that bank until the copy finishes.
; install_ei. Install enable. Copies run enabled so the host poll can
; advance the DMA; a strike is kernel mode and saves no task SP.
install_ei:
        IF !PRODUCT
        ei
        ld a, BBR_SYSTEM
        call install_bank
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ; plant_page0 does not run for this bank. The reset stub left
        ; 0x0066 as zero. retn is ED 45, stored little-endian.
        ld hl, 0x45ED
        ld (0x0066), hl
        call asm_asci0_init
        call asm_asci1_init
        ; Shipped asm_asci1_init programs 9600. The board rate is 115200.
        ld a, 0x01
        out0 (CNTLB1), a
        ld a, BBR_A
        call install_bank
        ld a, BBR_B
        call install_bank
        ld a, BBR_C
        call install_bank
        ld a, BBR_SPARE
        call install_bank
        call spawn_prove
        ELSE
        ; Copy the bank window into the shell bank, then start the
        ; ports. The copy includes the disk code. ASCI init follows
        ; so the ring bytes are not overwritten.
        ei
        ld a, BBR_SHELL
        call install_bank
        ld a, BBR_SHELL
        out0 (BBR), a
        call asm_asci0_init
        call asm_asci1_init
        ld a, 0x01
        out0 (CNTLB1), a
        di
        xor a
        out0 (BBR), a
        call shell_nmi
        ENDIF
        di

        IF !PRODUCT
        ld a, BBR_A
        call plant_page0
        ld a, BBR_B
        call plant_page0
        ld a, BBR_C
        call plant_page0
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ENDIF
        IF PRODUCT
        ld a, BBR_SHELL
        out0 (BBR), a
        ENDIF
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
        IF PRODUCT
        ld c, BBR_SHELL
        ld hl, DISK_STACK
        ELSE
        ld c, BBR_SYSTEM
        ld hl, CCP_ORG
        ENDIF
        ld de, TCB_DISK
        call build_frame
        ld a, PRIO_DISK
        ld (TCB_DISK + TCB_PRIO), a

        ld hl, idle_task
        ld (frame_pc), hl
        IF PRODUCT
        ld c, BBR_SHELL
        ELSE
        ld c, BBR_SYSTEM
        ENDIF
        ld hl, CCP_ORG - 0x400
        ld de, TCB_IDLE
        call build_frame
        ld a, PRIO_IDLE
        ld (TCB_IDLE + TCB_PRIO), a

        ld iy, READY2
        ld ix, TCB_DISK_ITEM
        ld de, TCB_DISK
        call insert_end
        ld iy, READY0
        ld ix, TCB_IDLE_ITEM
        ld de, TCB_IDLE
        call insert_end

; The monitor is the boot task. shell_bind frames it ready in the
; spare bank and inserts it. Client banks are not tasks yet.
        call shell_bind

        IF HOST_BUILD
        ld a, PHASE_FLOOD
        out (PORT_PHASE), a
        ENDIF
        ld a, 1
        ld (in_kernel), a
        jp nu_decision

        SECTION code_bank0

; A = destination BBR. Copies the loaded image's bank window.
; install_bank. Copy the loaded image's bank window. Programs a
; CA1_ORIGIN-byte DMA from bank 0 into the destination bank.
; Call. A holds the destination BBR. Return. Copied. Clobber. AF, HL.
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

        SECTION code_common

; A = bank. RST slots return through rst_land. The default FCB is
; 36 bytes at 0x005C, which overlaps the Z180 NMI vector at 0x0066,
; so the NMI epilogue is written after the FCB is zeroed. The bytes
; are retn (ED 45). RETN copies IFF2 to IFF1 (UM0050).
; The default DMA buffer begins at 0x0080.
; plant_page0. Plant a CP/M page zero. Writes the warm jump and the BDOS
; jump, the RST slots, the zeroed default FCB, the NMI epilogue after
; the FCB, and the default DMA byte into the mapped bank. The product
; warm jump is the CCP head and 0x0035 holds the CCP stack. Other
; images warm-boot through bios_wboot. The caller's BBR is restored
; before the return.
; Call. A holds the bank BBR. Return. Planted. Clobber. AF, BC, DE, HL.
plant_page0:
        ld b, a
        in0 a, (BBR)
        push af
        ld a, b
        out0 (BBR), a
        ld a, 0xC3
        ld (0x0000), a
        IF PRODUCT
        ld hl, _cpm_ccp_head
        ELSE
        ld hl, bios_wboot
        ENDIF
        ld (0x0001), hl
        IF PRODUCT
        ld hl, 0xE900
        ld (0x0035), hl
        ENDIF
        xor a
        ld (0x0003), a
        ld (0x0004), a
        ld a, 0xC3
        ld (0x0005), a
        ld hl, _cpm_bdos_fbase
        ld (0x0006), hl
        ld hl, 0x0008
        ld b, 7
; plant_rst. Plant the seven RST slots. Each is JP to rst_land.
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
; plant_fcb. Zero the 36-byte default FCB at 0x005C.
plant_fcb:
        ld (hl+), a
        djnz plant_fcb
        ld hl, 0x45ED
        ld (0x0066), hl
        xor a
        ld (0x0080), a
        pop af
        out0 (BBR), a
        ret

; C = bank, HL = stack top, DE = tcb. IFF is off.
; build_frame. Frame a thread. Plants the task canary and pushes a
; FreeRTOS-order register image (PC, AF, synthesized IFF word, the rest)
; on the thread's stack, then records SP/BBR/I in the TCB.
; The syscall flag and the result byte are cleared. Priority and
; state are left for the caller.
; Call. C holds the bank, HL the stack top, DE the TCB, frame_pc set,
; IFF off. Return. TCB holds SP/BBR/I. Clobber. AF, BC, DE, HL, SP.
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
        ld hl, 0
        ld b, 9
; build_push. Push nine zero words for the remaining registers.
; push af would store the Z flag in the low byte, and the CCP
; reads that byte as the drive number.
build_push:
        push hl
        djnz build_push
        ld hl, 0
        add hl, sp
        ld (frame_sp), hl
        ld hl, (frame_ksp)
        ld sp, hl
        IF PRODUCT
        ld a, BBR_SHELL
        ELSE
        ld a, BBR_SYSTEM
        ENDIF
        out0 (BBR), a
        ld hl, (frame_tcb)
        ld de, (frame_sp)
        ld (hl+), e
        ld (hl+), d
        ld a, (frame_bbr)
        ld (hl+), a
        ld (hl), 0xFF
        inc hl
        inc hl
        inc hl
        xor a
        ld (hl+), a
        ld (hl), a
        ret

        SECTION code_bank0

; idle_task. Idle thread. Halts until the next interrupt; the ready thread
; of last resort. Entering halt is the last step of committing to idle.
; Call. Ready list 0 owner. Return. Never; loops through idle_ei.
idle_task:
        ; Entering halt is the last step of committing to idle. EI is
        ; immediately before it, so a pending interrupt is the one that
        ; ends this halt. An instruction between them consumes that
        ; interrupt, and halt then waits for another.
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
; idle_ei. Idle enable. EI is immediately before halt so a pending
; interrupt ends the halt. Call. IL restored. Return. Never; halts.
idle_ei:
        ei
        halt
        jr idle_task

; Programmed from dma_src_bbr, dma_dst_bbr, dma_src, dma_dst, dma_len.
; Bank nibble is BBR >> 4. DMODE is 0, cycle-steal.
; dma_span. Cycle-steal DMA copy. Programs channel 0 from the dma_*
; variables and polls DSTAT to completion. Bank nibble is BBR >> 4;
; DMODE is 0, cycle-steal. Call. dma_src/dst/len programmed. Return.
; Copied. Clobber. AF, HL.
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
; dma_wait. DMA completion poll. Spins until DSTAT_DE0 clears.
dma_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_wait
        ret

        SECTION code_common

        IF PRODUCT

; shell_nmi. Plant retn at 0x0066 in the shell bank. Call. BBR is 0.
; Return. BBR is 0. Clobber. AF, HL.
shell_nmi:
        ld a, BBR_SHELL
        out0 (BBR), a
        ld hl, 0x45ED
        ld (0x0066), hl
        xor a
        out0 (BBR), a
        ret

; __Exit. CCP exit command. EXIT has cleared CBR, so this entry
; runs from the ROM copy of common until CBR is restored. The shell
; is blocked in FN_RELEASE. Call. JP from the CCP. Return. Never.
PUBLIC __Exit
__Exit:
        di
        ld a, 0xF0
        out0 (CBR), a
        xor a
        out0 (BBR), a
        ld sp, STACK_TOP
        jp client_exit

; flash_enter. Enter the boot ROM burner. Call. From common.
; Return. Never.
flash_enter:
        di
        xor a
        out0 (BBR), a
        jp 0x0003
        ENDIF

; proof_done. Proof end. Disables interrupts and halts. The ticks run
; stops at this address (-end proof_done). Call. Proof complete.
; Return. Never.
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
; sh_bits. Packed share-phase bits. Bit 0 share_ready, bit 1 deny_ok,
; bit 2 read_ok, bit 3 other_ok, bit 4 priv_ok, bit 5 srcb_ok,
; bit 6 sh_b_done, bit 7 usel_ok. Set once, never cleared. It lives
; here, not beside svc_arg: the syscall entry stores DE there, so the
; caller's D would rewrite it on every call. The set helper masks
; interrupts so the read-modify-write cannot lose a bit; the wait
; helper is task-side, in src/cpm/tasks.asm.
sh_bits:        defb 0

; tick_count. PRT0 increments this before the scheduler maps the
; shell bank, so it stays in common.
        IF PRODUCT
tick_count:
        defw 0
        ENDIF

common_code_end:
        IF PRODUCT
        SECTION code_flash
        ORG 0xFB00
        INCLUDE "flashstream.asm"
        ENDIF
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
