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
;   0xC000-0xEFFF   shell and client RAM. Product rings are not here.
;   0xF000-0xFFFF   nucleus, kernel stack, vectors. Counts stay here.
;   0xFB80-0xFE7F   product ASCI rings. Common, so a client bank stays mapped.
;   0xFF00-0xFF32   product BIOS jump table. WBOOT is 0xFF03.
;   0xFF33-0xFF5E   product warm-boot tail. The canary is 0xFF5F.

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
        ld e, (hl)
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

        IF PRODUCT
; dma_rec. Burst copy kept for the product gate. The disk thread ships
; records with dma_span_burst. A client bank does not call this.
dma_rec:
        di
        in0 a, (BBR)
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        out0 (SAR0B), a
        out0 (DAR0B), a
        ld a, h
        out0 (SAR0H), a
        ld a, l
        out0 (SAR0L), a
        ld a, d
        out0 (DAR0H), a
        ld a, e
        out0 (DAR0L), a
        xor a
        out0 (BCR0H), a
        ld a, 128
        out0 (BCR0L), a
        ld a, DMODE_MMOD
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a
        ei
        ret
dma_rec_end:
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

        ; Each buffer stays aligned to its size. The driver rebuilds the
        ; low address with (ptr & (size-1)) | base. The count bytes stay
        ; in the generated driver. Product rings sit in common RAM, so
        ; an ASCI interrupt does not switch BBR and does not write a
        ; client bank. The proof image keeps the rings at 0xC000.
        IF PRODUCT
        SECTION data_asci0_rx
        ORG 0xFB80
        ELSE
        SECTION data_asci0_rx
        ORG 0xC000
        ENDIF

        IF PRODUCT
asci0RxBuffer:  defs 0x080, 0
        ELSE
asci0RxBuffer:  defs 0x100, 0
        ENDIF

        IF PRODUCT
        SECTION data_asci0_tx
        ORG 0xFC00
        ELSE
        SECTION data_asci0_tx
        ORG 0xC100
        ENDIF

asci0TxBuffer:  defs 0x080, 0

        IF PRODUCT
; Hole between the ASCI0 transmit ring and the ASCI1 receive ring.
; Every bank sees these bytes. port_cache is one byte per BBR from
; 0x80 through 0xF0: 0xFF is a miss, 0 or 1 is the port, 2 is unbound.
; The base is 0xFC80 so an index added to the low byte does not carry.
        SECTION data_perf
        ORG 0xFC80
alv_gen:        defs 16, 0
port_cache:     defs 8, 0xFF
tx0_left:       defb 0
tx1_left:       defb 0
led_mode_c:     defb 0
; The bytes above fill 0xFC80-0xFC9A. The routines below sit in the
; rest of the hole, through 0xFCFF, so code_common can end at 0xFB80.
; cpm_bios_reader_body. BIOS READER, BDOS 3, and BIOS CONIN. A blocking
; read with the console prefix bypassed. con_rdr marks the port while
; the read waits; port_turn delivers every byte unchanged and clears it.
; A task with no port returns 0: the BIOS caller retries and stays
; ready. The flag is also cleared on create, exit, clear, and a port
; move. XMODEM /X0 reads binary on BIOS CONIN, so that entry takes this
; body. BDOS 1 and BDOS 6 keep cpm_bios_conin_body and stay cooked, so
; the CCP still sees the Ctrl-\ prefix.
; Call. Any reader. Return. A holds the byte. Clobber. AF, BC, DE, HL.
cpm_bios_reader_body:
        call cpm_bios_port
        ld a, b
        inc a
        jp z, cpm_bios_none
        ld hl, con_rdr
        ld e, b
        ld d, 0
        add hl, de
        ld (hl), 1
        ld c, FN_CONIN
        jp syscall

; cpm_bios_err. Unimplemented BIOS entry. Disk I/O stays on BDOS.
; Call. Any other BIOS slot. Return. A holds 1. Clobber. AF.
cpm_bios_err:
        ld a, 1
        ret

; alv_try. Function 27 cache. The client bank is mapped. Z and HL =
; bdos_rec on a hit. NZ on a miss. Clobber. AF, HL.
alv_try:
        ld a, (bdos_drive)
        ld hl, alv_cache_drv
        cp (hl)
        ret nz
        and 0x0F
        ld hl, alv_gen
        add a, l
        jr c, alv_bad
        ld l, a
        ld a, (hl)
        ld hl, alv_cache_gen
        cp (hl)
        ret nz
        ld hl, bdos_rec
        xor a
        ret
alv_bad:
        or 1
        ret

; alv_note. Remember a successful function 27. A failure leaves the
; cache alone. Call. Client bank mapped, status set. Clobber. AF, DE, HL.
alv_note:
        ld a, (fn_save)
        cp 27
        ret nz
        ld hl, (status)
        ld de, bdos_rec
        or a
        sbc hl, de
        ret nz
        ld a, (bdos_drive)
        ld (alv_cache_drv), a
        and 0x0F
        ld hl, alv_gen
        add a, l
        ret c
        ld l, a
        ld a, (hl)
        ld (alv_cache_gen), a
        ret
        ENDIF

        IF PRODUCT
        SECTION data_asci1_rx
        ORG 0xFD00
        ELSE
        SECTION data_asci1_rx
        ORG 0xC200
        ENDIF

asci1RxBuffer:  defs 0x100, 0

        IF PRODUCT
        SECTION data_asci1_tx
        ORG 0xFE00
        ELSE
        SECTION data_asci1_tx
        ORG 0xC300
        ENDIF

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
        ; NMI is not handled. 0x0066 stays inside the zeroed FCB.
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
        ; ports. The copy stops at 0xF000. The rings are above that.
        ei
        ld a, BBR_SHELL
        call install_bank
        di
        ld a, BBR_SHELL
        out0 (BBR), a
        ; The common block is not zeroed. Clear the client-canary skip so
        ; the disk, idle, and shell frames keep their guard bytes.
        xor a
        ld (frame_no_canary), a
        ; install_bank copied logical 0x0000 for 0xF000 bytes from
        ; flash bank 0 into this RAM bank. KDATA is those ROM bytes.
        ; wait_tx0 is then a waiter. wake_tx would send that byte
        ; before the banner. Clear the block before the transmitter
        ; starts.
        ld hl, KDATA
        ld de, KDATA+1
        ld bc, CODE_ORIGIN - KDATA - 1
        ld (hl), 0
        ldir
        call asm_asci0_init
        call asm_asci1_init
        ld a, 0x01
        out0 (CNTLB1), a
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
; Shell page zero. The disk thread and idle share this bank.
; ITC bit 7 kills the current task. JP 0 while the shell is current
; reloads the shell stack, and restarts the command loop.
; JP 0 in the disk thread or idle kills that task.
        ld a, 0xC3
        ld (0x0000), a
        ld hl, shell_trap
        ld (0x0001), hl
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

        IF PRODUCT
; ccp_warm_shell. Drop this bank's write claims and the shared cluster
; cache, then copy the CCP. The copy lives in this bank. SP is the
; kernel stack, so interrupts stay off through the poll. C is the
; client BBR and stays. Call. JP from ccp_reload. Return. Never;
; jumps to ccp_warm_client. Clobber. AF, B, DE, HL.
ccp_warm_shell:
        ld a, c
        call reap_add
        push bc
        ld hl, clst_cache_sclust
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        call dma_burst_arm
        pop bc
        jp ccp_warm_client
        ENDIF

        SECTION code_common

; A = bank. Proof RST slots return through rst_land. Product RST slots
; return through rst_idle in this section. The default FCB is 36 bytes
; at 0x005C. Address 0x0066 is inside that block.
; NMI is not handled. The image does not write there.
; The default DMA buffer begins at 0x0080.
; plant_page0. Plant a CP/M page zero. Writes the warm jump and the BDOS
; jump, the RST slots, the zeroed default FCB, and the default DMA byte
; into the mapped bank. The product warm jump is the common BIOS entry
; at base+3, so a caller can replace the low byte and land on a slot.
; Address 0x0035 holds the CCP stack. Other images warm-boot through
; bios_wboot. The caller's BBR is restored before the return.
; Call. A holds the bank BBR. Return. Planted. Clobber. AF, BC, DE, HL.
        IF PRODUCT
; rst_idle. Client RST. The slot is planted in the client bank. This
; return is common, so the fetch does not need shell-bank code.
rst_idle:
        ret
        ENDIF
plant_page0:
        ld b, a
        in0 a, (BBR)
        push af
        out0 (BBR), b
        ld a, 0xC3
        ld (0x0000), a
        IF PRODUCT
        ld hl, cpm_bios_wboot
        ELSE
        ld hl, bios_wboot
        ENDIF
        ld (0x0001), hl
        IF PRODUCT
        ld hl, _cpm_ccp_data_tail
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
; plant_rst. Plant the seven RST slots. Proof jumps to rst_land.
; The product returns through rst_idle.
plant_rst:
        ld (hl+), 0xC3
        IF PRODUCT
        ld (hl+), rst_idle & 0xFF
        ld (hl), rst_idle / 256
        ELSE
        ld (hl+), rst_land & 0xFF
        ld (hl), rst_land / 256
        ENDIF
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
        xor a
        ld (0x0080), a
        IF PRODUCT
; The bank-0 CCP returns through JP CMMND1. Plant JP ccp_reload at the
; same three bytes client_load used to DMA. The client bank is mapped.
        ld a, 0xC3
        ld (_cpm_ccp_head + 0x75A), a
        ld hl, ccp_reload
        ld (_cpm_ccp_head + 0x75A + 1), hl
        ENDIF
        pop af
        out0 (BBR), a
        ret

; C = bank, HL = stack top, DE = tcb. IFF is off.
; build_frame. Frame a thread. Plants the task canary and builds a
; FreeRTOS-order register image (PC, AF, synthesized IFF word, the rest)
; on the thread's stack. The image is then copied into the TCB's
; kernel-owned frame slot; only the 2-byte return PC stays on the task
; stack. Records SP/BBR/I in the TCB.
; The syscall flag and the result byte are cleared. Priority and
; state are left for the caller.
; Call. C holds the bank, HL the stack top, DE the TCB, frame_pc set,
; IFF off. Return. TCB holds SP/BBR/I. Clobber. AF, BC, DE, HL, SP.
build_frame:
        ld (frame_top), hl
        ld (frame_tcb), de
        ld hl, sp+0
        ld (frame_ksp), hl
        ld a, c
        ld (frame_bbr), a
        out0 (BBR), a
        ld hl, (frame_top)
        IF PRODUCT
        ; A client TPA has no kernel canary. client_new sets this flag
        ; around its one build_frame call; the shell, disk, and idle
        ; leave it clear and still plant the guard byte.
        ld a, (frame_no_canary)
        or a
        jr nz, bf_no_canary
        ENDIF
        ld de, STACK_BYTES + 1
        or a
        sbc hl, de
        ld (hl), CANARY_TASK
        ld hl, (frame_top)
bf_no_canary:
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
        ld hl, sp+0
        ld (frame_sp), hl
        ; Copy the 22-byte image to the common bounce. The copy
        ; survives the bank switch; the task stack keeps the PC.
        ld hl, (frame_sp)
        ld de, FRAME_TMP
        ld bc, FRAME_BYTES
        ldir
        ld hl, (frame_ksp)
        ld sp, hl
        IF PRODUCT
        ld a, BBR_SHELL
        ELSE
        ld a, BBR_SYSTEM
        ENDIF
        out0 (BBR), a
        ; Copy the bounce image into this TCB's frame slot.
        ld hl, (frame_tcb)
        ld bc, TCB_FRAME
        add hl, bc
        ex de, hl
        ld hl, FRAME_TMP
        ld bc, FRAME_BYTES
        ldir
        ; TCB_SP is the address of the return PC, not the frame base.
        ld hl, (frame_tcb)
        ld de, (frame_sp)
        ld bc, FRAME_BYTES
        ex de, hl
        add hl, bc
        ex de, hl
        ld (hl+), de
        ld a, (frame_bbr)
        ld (hl+), a
        ld (hl+), 0xFF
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
; A logical address at or above 0xF000 is common: CBR is 0xF0, so the
; bank byte is 0x0F. A lower address uses BBR >> 4. Product BBR values
; have a zero low nibble, so that shift is the physical page.
; A count of 0 would be a Z180 transfer of 65536 bytes. It copies nothing.
; DMODE is 0, cycle-steal.
; dma_span. Cycle-steal DMA copy. Programs channel 0 from the dma_*
; variables and polls DSTAT to completion. Call. dma_src/dst/len
; programmed. Return. Copied, or nothing when the count is 0.
; Clobber. AF, BC, HL.
dma_span:
        ld hl, (dma_len)
        ld a, h
        or l
        ret z
        ld a, (dma_src_bbr)
        ld c, a
        ld hl, (dma_src)
        call dma_nibble
        out0 (SAR0B), a
        ld hl, (dma_src)
        out0 (SAR0H), h
        out0 (SAR0L), l
        ld a, (dma_dst_bbr)
        ld c, a
        ld hl, (dma_dst)
        call dma_nibble
        out0 (DAR0B), a
        ld hl, (dma_dst)
        out0 (DAR0H), h
        out0 (DAR0L), l
        ld hl, (dma_len)
        out0 (BCR0H), h
        out0 (BCR0L), l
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
dma_span_end:

        IF PRODUCT
; dma_span_burst. Product burst copy. Programs channel 0 from the same
; dma_* variables as dma_span and selects memory-to-memory burst.
; dma_burst_arm polls DSTAT before it returns and leaves interrupts off.
; A count of 0 returns at once and does not change the interrupt flag.
; Call. dma_src/dst/len programmed. Return. Copied, or nothing when the
; count is 0. Clobber. AF, BC, HL. DE and the caller's BBR are kept.
dma_span_burst:
        ld hl, (dma_len)
        ld a, h
        or l
        ret z
        call dma_burst_arm
        ei
        ret
; dma_burst_arm. Same copy, without the final enable. Warm boot calls
; this while SP is the kernel stack. Call. Length is not 0. Return.
; Copied. Clobber. AF, BC, HL. DE and the caller's BBR are kept.
dma_burst_arm:
        di
        ld a, (dma_src_bbr)
        ld c, a
        ld hl, (dma_src)
        call dma_nibble
        out0 (SAR0B), a
        ld hl, (dma_src)
        out0 (SAR0H), h
        out0 (SAR0L), l
        ld a, (dma_dst_bbr)
        ld c, a
        ld hl, (dma_dst)
        call dma_nibble
        out0 (DAR0B), a
        ld hl, (dma_dst)
        out0 (DAR0H), h
        out0 (DAR0L), l
        ld hl, (dma_len)
        out0 (BCR0H), h
        out0 (BCR0L), l
        ld a, DMODE_MMOD
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a
        jp dma_wait
dma_span_burst_end:
        ENDIF

; dma_nibble. Physical bank byte for one logical pointer. C is the BBR.
; HL is the logical address. An address at or above 0xF000 is common.
; Call. C and HL set. Return. A holds the DMA bank byte. Clobber. AF.
dma_nibble:
        ld a, h
        cp 0xF0
        jr c, dn_bbr
        ld a, 0x0F
        ret

dn_bbr:
        ld a, c
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        ret

        SECTION code_common

        IF PRODUCT

; __Exit. CCP exit command. EXIT has cleared CBR, so this entry
; runs from the ROM copy of common until CBR is restored. The shell
; stays in its command loop. Call. JP from the CCP. Return. Never.
PUBLIC __Exit
__Exit:
        di
        ld a, 0xF0
        out0 (CBR), a
        xor a
        out0 (BBR), a
        ld sp, STACK_TOP
        jp client_exit

; flash_enter. Leave the kernel for the ROM burner at 0x0003.
; Interrupts off. BBR is 0. CBR stays the common window so this
; jump still fetches from RAM. burn_enter builds its own RAM image.
; A finished program cold-boots through fl_reset. Call. Return. Never.
flash_enter:
        di
        xor a
        out0 (BBR), a
        ld a, 0xF0
        out0 (CBR), a
        jp 0x0003

; cold_reset. Shell cold restart. Ctrl-Alt-Backspace reaches the
; product prompt as DEL (0x7F); the shell calls this. BBR 0 maps the
; boot ROM at 0 and 0x1000, and this fetch is in common RAM, so the
; write cannot unmap it. The ROM checks the payload header and starts
; the kernel again, exactly as a power-on reset. The card is not
; touched. Call. Return. Never.
cold_reset:
        di
        xor a
        out0 (BBR), a
        jp 0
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
frame_no_canary: defb 0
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

        IF PRODUCT
; cpm_bios_wboot_body. Product warm boot. A TRAP still kills the task.
; Otherwise the common reloader copies the CCP back and packs the user
; and drive. Call. JP 0 or BIOS WBOOT. Return. Never. Clobber. AF, BC.
cpm_bios_wboot_body:
        in0 a, (ITC)
        bit 7, a
        jr nz, cpm_trap_kill
        jp ccp_reload

; cpm_trap_kill. Illegal opcode. ITC bit 7 is set. Clear it and stop
; only this task. A warm boot leaves the bit clear and does not come here.
; Call. TRAP through page zero. Return. Never.
cpm_trap_kill:
        di
        in0 a, (ITC)
        and 0x7F
        out0 (ITC), a
        ld c, FN_KILL
        jp syscall

; cpm_bios_const_body. BIOS CONST. No port returns 00. A port reads
; the receive count in this bank. Empty is 00 and does not yield.
; A waiting byte returns FF. BDOS function 11 yields once itself.
; Call. BIOS CONST. Return. A holds the status. Clobber. AF, BC, HL.
cpm_bios_const_body:
        call cpm_bios_port
        ld a, b
        inc a
        jr z, cpm_bios_none
        dec a
        jr z, cbc0
        ld a, (asci1RxCount)
        jr cbcn
cbc0:
        ld a, (asci0RxCount)
cbcn:
        or a
        ret z
        ld a, 0xFF
        ret

cpm_bios_none:
        xor a
        ret

; cpm_bios_conin_body. BIOS CONIN. Yields until this task owns a port,
; then reads that port. The client stays ready, so a port switch does
; not stop the bank. A port change means the returned byte was not
; taken from the ring. The wait runs again on the new port.
; D holds the function across that wait. Call. BIOS CONIN.
; Return. A holds the byte. Clobber. AF, BC, D, HL.
cpm_bios_conin_body:
        ld c, FN_CONIN
        ld d, c

; cpm_io_loop. One console syscall. NZ retries after a port change.
; Call. C and D hold FN_CONIN or FN_CONOUT. E holds the output byte.
; Return. A holds the byte. E is kept. Clobber. AF, BC, HL.
cpm_io_loop:
        call cpm_io_wait
        call cpm_io_call
        jr nz, cpm_io_loop
        ret

; cpm_bios_conout_body. BIOS CONOUT. The character arrives in C.
; A port queues the byte. No port stores it and returns, so the
; client keeps running. The stored bytes go out when a port arrives.
; Call. C holds the byte. Return. Sent or stored. Clobber. AF, BC, DE, HL.
cpm_bios_conout_body:
        push bc
        call cpm_bios_port
        pop de
        ld c, FN_CONOUT
        call syscall
        ret

; cpm_io_wait. Stay ready until this task owns a port. FN_YIELD
; leaves the client on its ready list. FN_PWAIT would block it, and
; banks would name that block stopped. The yield overwrites C.
; D still holds the function. Call. D holds the function.
; Return. B holds 0 or 1. DE is kept. Clobber. AF, BC, HL.
cpm_io_wait:
        call cpm_bios_port
        ld a, b
        inc a
        ret nz
        ld c, FN_YIELD
        call syscall
        jr cpm_io_wait

; cpm_io_call. One console syscall, then compare the port. E is kept.
; D holds the function: the wait path overwrites C, and the port
; lookup uses C for the caller's bank. A completed CONIN has already
; taken the byte. A completed CONOUT has already queued it.
; A turn key rebinds the port before this call returns. That return
; has A = 0 and the port differs, so the wait runs again. A return
; after the task lost the port has A = 0: the byte was not taken
; and the CONOUT was not queued. NZ makes the caller use the port
; it owns now. Call. B holds the port, D the function, E the byte.
; Return. Z when the task still owns that port.
; A holds the syscall byte. E is kept. Clobber. AF, BC, HL.
cpm_io_call:
        ld c, d
        call syscall
        ld l, a
        ld h, b
        push hl
        call cpm_bios_port
        pop hl
        ld a, h
        cp b
        ld a, l
        ret

; cpm_bios_port. Port bound to the current task. B is 0, 1, or
; 0xFF when neither word names this task. A hit reads port_cache.
; A miss maps the shell and cbp_scan fills the byte. The caller's
; BBR is held in C. DE is kept. Clobber. AF, C, HL.
cpm_bios_port:
        push de
        ld a, i
        push af
        di
        in0 c, (BBR)
        ld a, c
        cp 0x80
        jr c, cbp_none
        rlca
        rlca
        rlca
        rlca
        and 0x0F
        sub 8
        ld hl, port_cache
        add a, l
        ld l, a
        ld a, (hl)
        cp 0xFF
        jr z, cbp_miss
        cp 2
        jr z, cbp_none
        ld b, a
        jr cbp_out
cbp_none:
        ld b, 0xFF
        jr cbp_out
cbp_miss:
        ld a, BBR_SHELL
        out0 (BBR), a
        call cbp_scan
cbp_out:
        out0 (BBR), c
        pop af
        pop de
        jp po, cbp_iff
        ei
cbp_iff:
        ret

        IF PRODUCT
; cpm_bios_peek. Byte at the head of this task's receive ring. Call.
; Any console caller. Return. A holds the byte, or 0xFF when the ring
; is empty or no port names the task. Clobber. AF, BC, HL.
cpm_bios_peek:
        call cpm_bios_port
        ld a, b
        cp 1
        jr z, cbpk1
        inc a
        jr z, cbpk_none
        ld a, (asci0RxCount)
        or a
        jr z, cbpk_none
        ld hl, (asci0RxOut)
        ld a, (hl)
        ret
cbpk1:
        ld a, (asci1RxCount)
        or a
        jr z, cbpk_none
        ld hl, (asci1RxOut)
        ld a, (hl)
        ret
cbpk_none:
        ld a, 0xFF
        ret
        ENDIF

; ccp_reload. One warm boot for a program return, BDOS function 0, and
; JP 0. Interrupts are off before SP moves. The shell map records this
; bank's claims, drops the shared cluster cache, and copies the CCP.
; Login, the read-only vector, and the open file are cleared. DMA is
; 0080h. The user and drive already stored at 0004 become current, and
; that drive's login bit is set. Address 0004 is not written. Function
; 13 does not run: that walk must not run before the prompt exists.
; ccp_warm_enter replants page zero and jumps to the CMMND1 address the
; fresh image held at CCP_RET. A TRAP does not come here.
; Call. JP from cpm_bios_wboot_body. Return. Never.
defc CCP_RET = _cpm_ccp_head + 0x75A

ccp_reload:
        di
        ld sp, STACK_TOP
        in0 c, (BBR)
        xor a
        ld (dma_src_bbr), a
        ld a, c
        ld (dma_dst_bbr), a
        ld hl, _cpm_ccp_head
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, 0x0900
        ld (dma_len), hl
        ld a, BBR_SHELL
        out0 (BBR), a
        jp ccp_warm_shell

; ccp_warm_client. Client bank again. The CCP copy has finished.
; SP is bdos_stack before interrupts are enabled. and 0x0F sets Z
; when the drive is 0; the two loads leave that flag.
; Call. JP from ccp_warm_shell. Return. Never.
ccp_warm_client:
        ld a, c
        out0 (BBR), a
        ld sp, bdos_stack
        xor a
        ld h, a
        ld l, a
        ld (bdos_ro), hl
        ld (open_ok), a
        ld l, 0x80
        ld (bdos_dma), hl
        ld a, (0x0004)
        ld c, a
        and 0x0F
        ld (bdos_drive), a
        ld hl, 1
        jr z, ccp_warm_bit
ccp_warm_sh:
        add hl, hl
        dec a
        jr nz, ccp_warm_sh
ccp_warm_bit:
        ld (bdos_login), hl
        ld a, c
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        ld (bdos_user), a
        ei
        jp ccp_warm_enter
ccp_reload_end:
        ENDIF

common_code_end:
        IF PRODUCT
        IF common_code_end > 0xFB80
        ERROR "common code overlaps the serial rings"
        ENDIF
        ENDIF

        IF PRODUCT
; The second slot is WBOOT. (0001) points here, so the low byte is 0x03.
; A BIOS caller replaces that low byte and jumps. Do not insert bytes
; above cpm_bios_wboot.
        SECTION code_bios
        ORG 0xFF00

cpm_bios_base:
        jp cpm_bios_wboot_body

cpm_bios_wboot:
        jp cpm_bios_wboot_body

cpm_bios_const:
        jp cpm_bios_const_body

cpm_bios_conin:
        jp cpm_bios_reader_body

cpm_bios_conout:
        jp cpm_bios_conout_body

cpm_bios_list:
        jp cpm_bios_err

cpm_bios_punch:
        jp cpm_bios_conout_body

cpm_bios_reader:
        jp cpm_bios_reader_body

cpm_bios_home:
        jp cpm_bios_err

cpm_bios_seldsk:
        jp cpm_bios_err

cpm_bios_settrk:
        jp cpm_bios_err

cpm_bios_setsec:
        jp cpm_bios_err

cpm_bios_setdma:
        jp cpm_bios_err

cpm_bios_read:
        jp cpm_bios_err

cpm_bios_write:
        jp cpm_bios_err

cpm_bios_listst:
        jp cpm_bios_err

cpm_bios_sectran:
        jp cpm_bios_err

; ccp_warm_enter. The copy has finished. Replant JP 0 and JP 5, then
; take the CMMND1 address out of the fresh image and point that slot
; back at ccp_reload. C is the user and drive already stored at 0004.
; The image BATCH byte is 0, so CMMND1 prints the prompt and reads the
; keyboard. Do not insert bytes above cpm_bios_wboot; this tail sits
; after the jump table.
; Call. JP from ccp_warm_client. Return. Never. Clobber. AF, BC, DE, HL.
ccp_warm_enter:
        ld a, 0xC3
        ld (0x0000), a
        ld (0x0005), a
        ld hl, cpm_bios_wboot
        ld (0x0001), hl
        ld hl, _cpm_bdos_fbase
        ld (0x0006), hl
        ld hl, (CCP_RET+1)
        ld a, 0xC3
        ld (CCP_RET), a
        ld de, ccp_reload
        ld (CCP_RET+1), de
        ld a, (0x0004)
        ld c, a
        jp (hl)
ccp_warm_enter_end:
        IF ccp_warm_enter_end > KERNEL_CANARY
        ERROR "warm boot overlaps the kernel canary"
        ENDIF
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
