; tests/io/personality/image/proof.asm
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
; CP/M console personality proof. Enter at start; proof runs from
; proof_main. The shipped stub is src/cpm (bdos.asm, page0.asm).
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for the increment-7 CP/M console.
;
; User-bank logical map, filled from the link before either task runs.
; CCP_ORG comes from the stub measurement (bank.inc). The 611-byte
; block is bdos_fcb through open_drv and ends at 0xF000.
;
;   0x0000-0x00FF   page zero. jp wboot at 0 and at 0x66, IOBYTE at 3,
;                   jp _cpm_bdos_fbase at 5. BIOS word is wboot at 1.
;   0x0100-CCP_ORG  COM. SP is ccp, the top of the TPA.
;   CCP_ORG-0xEFFF  per-bank CCP plus the BDOS stub and the 611-byte block.
;   0xF000-0xFFFF   common area. One physical copy.
;
; Ready lists and TCBs are written in the system bank at the same
; logical addresses as code_task. They are not a section: a second
; section there would overlap the per-bank program. User banks keep
; the program. The system bank overwrites it after the copy.
;
; Task A (BBR 0x90, ASCI0) runs functions 1, 2, 6, 9, 10, 11, 12 and
; the drive, user, and DMA calls. Task B (BBR 0xA0, ASCI1) keeps its
; own drive, user, and DMA. Warm boot recopies ccp..0xF000 with
; cycle-steal DMA while both consoles are flooded.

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

        SECTION code_user
        ORG COM_ORIGIN

; The COM lives in the bank image. Warm boot does not copy below ccp,
; so this program and its result record survive. Bytes after this nop
; through RES_ORIGIN are the stitch hole.

        nop

        SECTION data_user
        ORG RES_ORIGIN

res_magic:      defb 0
res_drive:      defb 0
res_user:       defb 0
res_dma:        defw 0
res_drive2:     defb 0
res_user2:      defb 0
res_dma2:       defw 0
res_sp:         defw 0
res_stackok:    defb 0
res_ver:        defw 0
res_n:          defb 0
res_c0:         defb 0
res_c1:         defb 0
res_disk:       defb 0
res_fn14:       defb 0
res_fn11e:      defb 0
res_fn11f:      defb 0
res_fn6:        defb 0
res_fn1:        defb 0

line_buf:       defb 8, 0
                defs 8, 0
msg_ok:         defm "OK$"

        SECTION code_task
        ORG 0x0300

        INCLUDE "page0.asm"

; C = function, DE = argument. Page zero is jp _cpm_bdos_fbase.
task_a:
        ld hl, bdos_fcb
        ld b, 36
        ld a, CANARY_TASK
ta_fill:
        ld (hl), a
        inc hl
        djnz ta_fill

        ld c, 32
        ld e, 3
        call 0x0005
        ld c, 26
        ld de, 0x1111
        call 0x0005
        ld c, 25
        call 0x0005
        ld (res_drive), a
        ld c, 32
        ld e, 0xFF
        call 0x0005
        ld (res_user), a
        ld hl, (bdos_dma)
        ld (res_dma), hl

        ld b, 8
ta_peer:
        push bc
        ld c, 11
        call 0x0005
        pop bc
        djnz ta_peer

        ld c, 25
        call 0x0005
        ld (res_drive2), a
        cp 2
        jp nz, fail_state
        ld c, 32
        ld e, 0xFF
        call 0x0005
        ld (res_user2), a
        cp 3
        jp nz, fail_state
        ld hl, (bdos_dma)
        ld (res_dma2), hl
        ld de, 0x1111
        or a
        sbc hl, de
        jp nz, fail_state

        ld c, 12
        call 0x0005
        ld (res_ver), hl
        ld a, l
        cp 0x22
        jp nz, fail_fn
        ld a, h
        or a
        jp nz, fail_fn

        ld c, 2
        ld e, TAB
        call 0x0005
        ld c, 9
        ld de, msg_ok
        call 0x0005
        ld c, 2
        ld e, 'Z'
        call 0x0005
        ld c, 6
        ld e, TAB
        call 0x0005
        ld c, 6
        ld e, 0xFF
        call 0x0005
        ld (res_fn6), a
        or a
        jp nz, fail_fn

        ld c, 15
        ld de, 0x005C
        call 0x0005
        ld (res_disk), a
        cp 0xFF
        jp nz, fail_fn
        ld c, 25
        call 0x0005
        cp 2
        jp nz, fail_fn

        ld c, 14
        ld e, 4
        call 0x0005
        ld (res_fn14), a
        cp 0xFF
        jp nz, fail_fn
        ld c, 25
        call 0x0005
        cp 2
        jp nz, fail_fn

        ld c, 11
        call 0x0005
        ld (res_fn11e), a
        or a
        jp nz, fail_fn

        ld a, PHASE_LINE
        out (PORT_PHASE), a
        ld c, 10
        ld de, line_buf
        call 0x0005
        xor a
        out (PORT_PHASE), a
        ld a, (line_buf + 1)
        ld (res_n), a
        cp 2
        jp nz, fail_line
        ld a, (line_buf + 2)
        ld (res_c0), a
        cp 'H'
        jp nz, fail_line
        ld a, (line_buf + 3)
        ld (res_c1), a
        cp 'i'
        jp nz, fail_line

        ld a, 'Q'
        out (PORT_ONE), a
        ld b, 0
ta_qwait:
        nop
        djnz ta_qwait
        ld b, 4
ta_qrep:
        push bc
        ld c, 11
        call 0x0005
        pop bc
        cp 0xFF
        jr z, ta_qgot
        djnz ta_qrep

ta_qgot:
        ld (res_fn11f), a
        cp 0xFF
        jp nz, fail_fn
        ld c, 1
        call 0x0005
        ld (res_fn1), a
        cp 'Q'
        jp nz, fail_fn

        ld hl, 0
        add hl, sp
        ld (res_sp), hl
        ld de, ccp
        or a
        sbc hl, de
        jp nz, fail_stack
        ld a, (ccp)
        cp 0xC3
        jp nz, fail_stack
        ld hl, bdos_fcb
        ld b, 36
ta_can:
        ld a, (hl)
        cp CANARY_TASK
        jp nz, fail_stack
        inc hl
        djnz ta_can
        ld a, 1
        ld (res_stackok), a

        di
        call task_canary_addr
        ld (hl), 0
        ld a, 1
        ld (canary_expect), a
        call task_canary_check
        ei
        ld a, (ovf_ok)
        or a
        jp z, fail_stack
        call page_prove
        ld a, PHASE_FLOOD
        out (PORT_PHASE), a
        ld c, 0
        call 0x0005
        jp fail_wboot

; Seven RSTs, CONST, CONOUT, and READ through the BIOS table,
; then the NMI epilogue and the TRAP handler. 0x0066 is retn.
; The proof records that check in nmi_hits. ticks does not
; raise the NMI pin or an illegal opcode.
page_prove:
        rst $08
        rst $10
        rst $18
        rst $20
        rst $28
        rst $30
        rst $38
        ld a, (rst_hits)
        cp 7
        jp nz, fail_fn
        ld hl, (1)
        ld de, bios_wboot
        or a
        sbc hl, de
        jp nz, fail_fn
        ld hl, (1)
        ld de, 3
        add hl, de
        call call_hl
        ld c, 'P'
        ld hl, (1)
        ld de, 9
        add hl, de
        call call_hl
        ld hl, (1)
        ld de, 36
        add hl, de
        call call_hl
        cp 1
        jp nz, fail_fn
        ld a, (0x0066)
        cp 0xED
        jp nz, fail_fn
        ld a, (0x0067)
        cp 0x45
        jp nz, fail_fn
        ld hl, nmi_hits
        inc (hl)
        call 0x0066
        ld a, (nmi_hits)
        or a
        jp z, fail_fn
        ld a, 0x80
        out0 (ITC), a
        call trap_dispatch
        ld a, (trap_ok)
        or a
        jp z, fail_fn
        ld a, 1
        ld (page_ok), a
        ret

call_hl:
        jp (hl)

task_b:
        ld c, 32
        ld e, 7
        call 0x0005
        ld c, 26
        ld de, 0x2222
        call 0x0005
        ld c, 25
        call 0x0005
        ld (res_drive), a
        ld c, 32
        ld e, 0xFF
        call 0x0005
        ld (res_user), a
        ld hl, (bdos_dma)
        ld (res_dma), hl
        ld a, 0x5A
        ld (res_magic), a
        ; The BDOS calls above each enter through syscall, which
        ; disables on the way in and returns with the epilogue enable.
        ; Nothing between them is shared with an ISR, so this path
        ; does not disable again.
b_loop:
        ld c, 11
        call 0x0005
        jr b_loop

; Runs in the bank that warm-booted. The COM was not copied, so this
; record and this code are the ones the task wrote.
report:
        ld a, 1
        out (PORT_BANNER), a
        call print_results
        ld a, (bdos_fcb)
        or a
        jp nz, fail_warm
        ld a, (bdos_drive)
        or a
        jp nz, fail_warm
        ld hl, (bdos_dma)
        ld de, 0x0080
        or a
        sbc hl, de
        jp nz, fail_warm
        ld a, (ccp)
        cp 0xC3
        jp nz, fail_warm
        ld a, (wboot_hits)
        or a
        jp z, fail_wgap
        ld a, (res_stackok)
        cp 1
        jp nz, fail_stack
        ld a, (res_drive)
        cp 2
        jp nz, fail_state
        ld a, (res_user)
        cp 3
        jp nz, fail_state
        ld a, BBR_B
        out0 (BBR), a
        ld a, (res_magic)
        cp 0x5A
        jp nz, fail_peer
        ld a, (res_drive)
        cp 5
        jp nz, fail_peer
        ld a, (res_user)
        cp 7
        jp nz, fail_peer
        ld hl, (res_dma)
        ld de, 0x2222
        or a
        sbc hl, de
        jp nz, fail_peer
        ld a, (bdos_drive)
        cp 5
        jp nz, fail_peer
        ld a, (bdos_user)
        cp 7
        jp nz, fail_peer
        ld hl, (bdos_dma)
        ld de, 0x2222
        or a
        sbc hl, de
        jp nz, fail_peer
        ld hl, s_pass
        call puts
        jp proof_stop

print_results:
        ld hl, s_drv
        call puts
        ld a, (res_drive)
        call puthex8
        ld hl, s_usr
        call puts
        ld a, (res_user)
        call puthex8
        ld hl, s_dma
        call puts
        ld hl, (res_dma)
        call puthex16
        ld hl, s_drv2
        call puts
        ld a, (res_drive2)
        call puthex8
        ld hl, s_usr2
        call puts
        ld a, (res_user2)
        call puthex8
        ld hl, s_dma2
        call puts
        ld hl, (res_dma2)
        call puthex16
        ld hl, s_stk
        call puts
        ld a, (res_stackok)
        call puthex8
        ld hl, s_ver
        call puts
        ld hl, (res_ver)
        call puthex16
        ld hl, s_n
        call puts
        ld a, (res_n)
        call puthex8
        ld hl, s_c0
        call puts
        ld a, (res_c0)
        call puthex8
        ld hl, s_c1
        call puts
        ld a, (res_c1)
        call puthex8
        ld hl, s_dsk
        call puts
        ld a, (res_disk)
        call puthex8
        ld hl, s_f14
        call puts
        ld a, (res_fn14)
        call puthex8
        ld hl, s_f11
        call puts
        ld a, (res_fn11e)
        call puthex8
        ld hl, s_f1f
        call puts
        ld a, (res_fn11f)
        call puthex8
        ld hl, s_f6
        call puts
        ld a, (res_fn6)
        call puthex8
        ld hl, s_f1
        call puts
        ld a, (res_fn1)
        call puthex8
        ld hl, s_sp
        call puts
        ld hl, (res_sp)
        call puthex16
        ld a, 10
        call putc

        ld hl, s_wfcb
        call puts
        ld a, (bdos_fcb)
        call puthex8
        ld hl, s_wdma
        call puts
        ld hl, (bdos_dma)
        call puthex16
        ld hl, s_wdrv
        call puts
        ld a, (bdos_drive)
        call puthex8
        ld hl, s_wccp
        call puts
        ld a, (ccp)
        call puthex8
        ld hl, s_wgap
        call puts
        ld a, (wboot_hits)
        call puthex8
        ld hl, s_ovf
        call puts
        ld a, (ovf_ok)
        call puthex8
        ld hl, s_rst
        call puts
        ld a, (rst_hits)
        call puthex8
        ld hl, s_nmi
        call puts
        ld a, (nmi_hits)
        call puthex8
        ld hl, s_trap
        call puts
        ld a, (trap_ok)
        call puthex8
        ld hl, s_bios
        call puts
        ld a, (page_ok)
        call puthex8
        ld a, 10
        call putc

        ld a, BBR_B
        out0 (BBR), a
        ld hl, s_bdrv
        call puts
        ld a, (res_drive)
        call puthex8
        ld hl, s_busr
        call puts
        ld a, (res_user)
        call puthex8
        ld hl, s_bdma
        call puts
        ld hl, (res_dma)
        call puthex16
        ld hl, s_bmag
        call puts
        ld a, (res_magic)
        call puthex8
        ld hl, s_bblk
        call puts
        ld a, (bdos_drive)
        call puthex8
        ld hl, s_busrb
        call puts
        ld a, (bdos_user)
        call puthex8
        ld hl, s_bdma2
        call puts
        ld hl, (bdos_dma)
        call puthex16
        ld a, 10
        call putc
        ld a, BBR_A
        out0 (BBR), a
        ret

s_drv:          defm "DRV="
                defb 0
s_usr:          defm " USR="
                defb 0
s_dma:          defm " DMA="
                defb 0
s_drv2:         defm " DRV2="
                defb 0
s_usr2:         defm " USR2="
                defb 0
s_dma2:         defm " DMA2="
                defb 0
s_stk:          defm " STK="
                defb 0
s_ver:          defm " VER="
                defb 0
s_n:            defm " N="
                defb 0
s_c0:           defm " C0="
                defb 0
s_c1:           defm " C1="
                defb 0
s_dsk:          defm " DSK="
                defb 0
s_f14:          defm " F14="
                defb 0
s_f11:          defm " F11="
                defb 0
s_f1f:          defm " F1F="
                defb 0
s_f6:           defm " F6="
                defb 0
s_f1:           defm " F1="
                defb 0
s_sp:           defm " SP="
                defb 0
s_wfcb:         defm "WFCB="
                defb 0
s_wdma:         defm " WDMA="
                defb 0
s_wdrv:         defm " WDRV="
                defb 0
s_wccp:         defm " WCCP="
                defb 0
s_wgap:         defm " WGAP="
                defb 0
s_ovf:          defm " OVF="
                defb 0
s_rst:          defm " RST="
                defb 0
s_nmi:          defm " NMI="
                defb 0
s_trap:         defm " TRAP="
                defb 0
s_bios:         defm " BIOS="
                defb 0
s_bdrv:         defm "BDRV="
                defb 0
s_busr:         defm " BUSR="
                defb 0
s_bdma:         defm " BDMA="
                defb 0
s_bmag:         defm " BMAG="
                defb 0
s_bblk:         defm " BBLK="
                defb 0
s_busrb:        defm " BUSRB="
                defb 0
s_bdma2:        defm " BDMAB="
                defb 0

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
        INCLUDE "wboot.asm"

proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP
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

        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_ccp
        call puts
        ld hl, ccp
        call puthex16
        ld hl, s_bdos
        call puts
        ld hl, bdos
        call puthex16
        ld hl, s_fcb
        call puts
        ld hl, bdos_fcb
        call puthex16
        ld hl, s_bend
        call puts
        ld hl, bdos_block_end
        call puthex16
        ld a, 10
        call putc
        xor a
        out (PORT_BANNER), a

        ld ix, READY0
        call list_init
        ld ix, READY1
        call list_init
        ld ix, READY2
        call list_init
        ld ix, READY3
        call list_init

        ld a, 1
        ld (in_kernel), a
        ; Bank byte while IFF is clear. The copy runs enabled so the
        ; host poll can advance the DMA. A strike is kernel mode and
        ; does not save a task SP or write BBR.
        ld a, BBR_A
install_ei:
        ei
        ld hl, COM_ORIGIN
        ld bc, CA1_ORIGIN - COM_ORIGIN
        call dma_copy
        call dma_wait
        ld a, BBR_B
        ld hl, COM_ORIGIN
        ld bc, CA1_ORIGIN - COM_ORIGIN
        call dma_copy
        call dma_wait
        di

        ld a, BBR_A
        out0 (BBR), a
        call plant_page0
        ld a, 2
        ld (bdos_drive), a
        ld a, BBR_B
        out0 (BBR), a
        call plant_page0
        ld a, 5
        ld (bdos_drive), a
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP

        ld hl, TCB_A
        ld (hl), ccp & 0xFF
        inc hl
        ld (hl), ccp / 256
        inc hl
        ld (hl), BBR_A
        inc hl
        ld (hl), 0xFF

        ld hl, task_b
        ld (frame_pc), hl
        ld c, BBR_B
        ld hl, ccp
        ld de, TCB_B
        call build_frame
        ld hl, idle_task
        ld (frame_pc), hl
        ld c, BBR_SYSTEM
        ld hl, IDLE_STACK_TOP
        ld de, TCB_IDLE
        call build_frame

        ld a, PRIO_USER
        ld (TCB_A + TCB_PRIO), a
        ld (TCB_B + TCB_PRIO), a
        ld a, PRIO_IDLE
        ld (TCB_IDLE + TCB_PRIO), a

        ld iy, READY1
        ld ix, TCB_A_ITEM
        ld de, TCB_A
        call insert_end
        ld iy, READY1
        ld ix, TCB_B_ITEM
        ld de, TCB_B
        call insert_end
        ld iy, READY0
        ld ix, TCB_IDLE_ITEM
        ld de, TCB_IDLE
        call insert_end

        ld hl, TCB_A
        ld (pxCurrentTCB), hl
        xor a
        ld (in_kernel), a
        ld a, BBR_A
        out0 (BBR), a
        ld sp, ccp
        ld hl, ccp - STACK_BYTES - 1
        ld (hl), CANARY_TASK
startup_ei:
        ; in_kernel is clear and SP is the CCP stack. The jp is the
        ; transfer to the task. A strike is an ordinary task entry.
        ei
        jp task_a

; RST slots return through rst_land. The 36-byte default FCB at
; 0x005C overlaps the Z180 NMI vector, so the NMI epilogue is
; planted after the zeros. The bytes are retn (ED 45).
; The default DMA buffer begins at 0x0080.
plant_page0:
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
        ld hl, 0x45ED
        ld (0x0066), hl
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
idle_ei:
        ei
        halt
        jr idle_task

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

puthex16:
        ld a, h
        call puthex8
        ld a, l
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

fail_canary_task:
        ld hl, s_canary_task
        jp fail_msg

fail_canary_kernel:
        ld hl, s_canary_kernel
        jp fail_msg

fail_sp:
        ld hl, s_spbad
        jp fail_msg

fail_nest:
        ld hl, s_nestbad
        jp fail_msg

fail_svc:
        ld hl, s_svc
        jp fail_msg

fail_empty:
        ld hl, s_empty
        jp fail_msg

fail_spin:
        ld hl, s_spinbad
        jp fail_msg

fail_state:
        ld hl, s_state
        jp fail_msg

fail_fn:
        ld hl, s_fnbad
        jp fail_msg

fail_line:
        ld hl, s_linebad
        jp fail_msg

fail_stack:
        ld hl, s_stackbad
        jp fail_msg

fail_wboot:
        ld hl, s_wbootbad
        jp fail_msg

fail_wgap:
        ld hl, s_wgapbad
        jp fail_msg

fail_warm:
        ld hl, s_warmbad
        jp fail_msg

fail_peer:
        ld hl, s_peerbad
        jp fail_msg

fail_msg:
        di
        ld a, 1
        out (PORT_BANNER), a
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP
        push hl
        ld hl, s_fail
        call puts
        pop hl
        call puts
        ld a, 10
        call putc
        jp proof_stop

proof_stop:
        di
        out (PORT_STOP), a
proof_done:
        halt

s_ccp:          defm "CCP="
                defb 0
s_bdos:         defm " BDOS="
                defb 0
s_fcb:          defm " FCB="
                defb 0
s_bend:         defm " END="
                defb 0
s_pass:         defm "PASS"
                defb 10, 0
s_fail:         defm "FAIL "
                defb 0
s_canary_task:  defm "CANARY TASK"
                defb 0
s_canary_kernel: defm "CANARY KERNEL"
                defb 0
s_spbad:        defm "SP"
                defb 0
s_nestbad:      defm "NEST"
                defb 0
s_svc:          defm "SVC"
                defb 0
s_empty:        defm "EMPTY"
                defb 0
s_spinbad:      defm "SPIN"
                defb 0
s_state:        defm "STATE"
                defb 0
s_fnbad:        defm "FN"
                defb 0
s_linebad:      defm "LINE"
                defb 0
s_stackbad:     defm "STACK"
                defb 0
s_wbootbad:     defm "WBOOT"
                defb 0
s_wgapbad:      defm "WGAP"
                defb 0
s_warmbad:      defm "WARM"
                defb 0
s_peerbad:      defm "PEER"
                defb 0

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
