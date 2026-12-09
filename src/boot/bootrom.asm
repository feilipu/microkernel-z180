; src/boot/bootrom.asm
;
; Copyright (c) December 2026 Phillip Stevens (feilipu)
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
; Sector 0 of the SST39SF040. Cold boot is this sector. It decides whether
; the rest of the chip is bootable. A valid image continues at 0x1000.
; A burn receives the payload into SRAM and programs it only after that
; copy passes the same test. Cold boot does not enter the burn.
;
; The running copy uses logical 0x0000-0x0FFF with BBR 0x80. That window
; holds this code, the stack, and one 128-byte packet. The payload itself
; starts at physical 0x81000. One SST byte sequence is copied to logical
; 0xF000 because a BBR change unmaps this window.
;
; Address 0x0003 is the shell flash entry. The caller is in common RAM,
; interrupts are off, and BBR is already 0. This path does not call the
; shell xget command.

        INCLUDE "z180.inc"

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

defc PKT                = 0x0E00
defc STACK              = 0x0F80
defc CHUNK              = 0xFB00
defc DMA_SRC            = 0xFC00
defc DMA_DST            = 0xFC03
defc DMA_LEN            = 0xFC06
defc CUR                = 0xFC08
defc LEFT               = 0xFC0B
defc IDX                = 0xFC0E
defc CRCW               = 0xFC11
defc BASE               = 0xFC13
defc DCNTL_SAVE         = 0xFC16
defc CRC_EXP            = 0xFC18
defc NBYTE              = 0xFC1A
defc POLL_PG            = 0xFC28
defc POLL_OFF           = 0xFC29
defc PROG_DAT           = 0xFC30
defc PROG_PG            = 0xFC31

        SECTION code_boot
        ORG 0

        jp boot_main

; Shell flash enters here. BBR is already 0. SP is replaced below.
        jp burn_enter

; sst_op. One byte through the bank window. Runs at logical 0xF000.
; Call. B is the target BBR, HL is the offset, C is 0 to read or 1 to
; write, A is the byte. Return. A holds the byte. BBR is 0x80 again.
; The stack is not used while the target page is mapped.
sst_op:
        ld e, a
        out0 (BBR), b
        ld a, c
        or a

sst_wr:
        jr z, sst_rd
        ld (hl), e
        jr sst_fix

sst_rd:
        ld e, (hl)

sst_fix:
        ld a, 0x80
        out0 (BBR), a
        ld a, e
        ret

sst_end:

defc STUB_LEN           = sst_end - sst_op
defc SAVE_MAX           = 24

        defs 0x007B - $

; fl_reset. Bytes AF ED 39 F8 ED 39 F9 C3 00 00. Do not move.
fl_reset:
        xor a
        out0 (CBR), a
        out0 (BBR), a
        jp 0

; boot_main. Clock and MMU, then the header test.
; A valid image continues at 0x1000. An invalid image halts.
; This path does not receive a payload. Address 0x0003 does that.
; CBAR and CBR are set before SP. A call before that pushes into flash.
boot_main:
        di
        ld a, IO_BASE
        out0 (ICR_RESET), a
        ld a, DCNTL_SMOKE
        out0 (DCNTL), a
        ld a, CMR_X2
        out0 (CMR), a
        ld a, CCR_XTAL_X2
        out0 (CCR), a
        ld a, 0xF0
        out0 (CBAR), a
        ld a, 0xF0
        out0 (CBR), a
        xor a
        out0 (BBR), a
        ld sp, 0xFF00
        call check_flash
        jp nc, burn_fail
        jp 0x1000

; asci_init. ASCI0 at 115200 8N2. The caller has a stack in common RAM.
asci_init:
        ld a, CNTLA0_RE | CNTLA0_TE | CNTLA0_MODE_8N2
        out0 (CNTLA0), a
        ld a, CNTLB0_SS_DIV_2
        out0 (CNTLB0), a
        xor a
        out0 (STAT0), a
        ret

; burn_enter. Copy this sector to SRAM and receive a payload.
; CMR and CCR stay as the caller left them. CBAR is set before SP.
burn_enter:
        di
        ld a, 0xF0
        out0 (CBAR), a
        ld a, 0xF0
        out0 (CBR), a
        xor a
        out0 (BBR), a
        ld sp, 0xFF00
        call asci_init
        call copy_self
        ld a, 0x80
        out0 (BBR), a

ram_go:
        ld sp, STACK
        call stub_plant
        call check_id
        jr nc, id_fail
        call xm_recv
        jr nc, recv_fail
        call check_ram
        jr nc, ram_fail
        call program
        jr nc, prog_fail
        jp fl_reset

; id_fail. Wrong part. The chip was not erased. Cold-boot the intact image.
id_fail:
        ld hl, s_id
        call puts
        ld a, (id_m)
        call put_hex8
        ld a, (id_d)
        call put_hex8
        ld hl, s_id_exp
        call puts
        jp fl_reset

; recv_fail. No erase yet. Print the receive reason and cold-boot.
recv_fail:
        ld a, (xm_err)
        cp 2
        ld hl, s_cancel
        jr z, rf_print
        cp 3
        ld hl, s_crc
        jr z, rf_print
        cp 4
        ld hl, s_long
        jr z, rf_print
        ld hl, s_noimg
rf_print:
        call puts
        jp fl_reset

; ram_fail. Header, length, or CRC failed before any erase.
ram_fail:
        ld hl, s_imgbad
        call puts
        jp fl_reset

; prog_fail. The chip is partly erased. Name the failing address and
; re-enter the burner so the operator can resend. Never cold-boot it.
prog_fail:
        ld a, (fail_reason)
        cp 1
        ld hl, s_erase
        jr z, pf_print
        cp 2
        ld hl, s_prog
        jr z, pf_print
        ld hl, s_bounds
pf_print:
        call puts
        call put_fail
        ld hl, s_resend
        call puts
        jp 0x0003

; puts. Polled ASCI0 string at HL. Call. Burner. Return at NUL.
puts:
        ld a, (hl)
        or a
        ret z
        push hl
        call putc
        pop hl
        inc hl
        jr puts

put_hex8:
        push af
        rrca
        rrca
        rrca
        rrca
        call put_nib
        pop af
put_nib:
        and 0x0F
        add a, '0'
        cp '9'+1
        jp c, putc
        add a, 'A'-'0'-10
        jp putc

; put_fail. Five hex digits of the physical failure address.
put_fail:
        ld a, (fail_addr+2)
        and 0x0F
        call put_nib
        ld a, (fail_addr+1)
        call put_hex8
        ld a, (fail_addr)
        jp put_hex8

; burn_fail. Port 1 marks the stop for the host model. The halt is not fetched.
burn_fail:
        ld a, 0xE5
        out (1), a

burn_stop:
        halt

; copy_self. DMA the 4 KB sector to physical 0x80000.
copy_self:
        xor a
        ld (DMA_SRC), a
        ld (DMA_SRC+1), a
        ld (DMA_SRC+2), a
        ld (DMA_DST), a
        ld (DMA_DST+1), a
        ld a, 0x08
        ld (DMA_DST+2), a
        xor a
        ld (DMA_LEN), a
        ld a, 0x10
        ld (DMA_LEN+1), a
        jp dma_go

; stub_plant. Copy sst_op to logical 0xF000.
stub_plant:
        ld hl, sst_op
        ld de, 0xF000
        ld bc, sst_end - sst_op
        ldir
        ret

; check_id. Read the SST id at physical 0 and 1. C when 0xBFB7.
; Only the read-id command and 0xF0 are issued; no erase or program.
; The part is back in read mode on either return. Call after stub_plant.
check_id:
        call fl_slow
        ld a, 0x90
        call unlock
        ld b, 0
        ld hl, 0
        ld c, 0
        call 0xF000
        ld (id_m), a
        ld b, 0
        ld hl, 1
        ld c, 0
        call 0xF000
        ld (id_d), a
        ld a, 0xF0
        call cmd_5555
        call fl_fast
        ld a, (id_m)
        cp 0xBF
        jr nz, ci_no
        ld a, (id_d)
        cp 0xB7
        jr nz, ci_no
        scf
        ret

ci_no:
        or a
        ret

; check_flash. Header at physical 0x1000. BBR is 0.
check_flash:
        xor a
        ld (BASE), a
        ld a, 0x10
        ld (BASE+1), a
        xor a
        ld (BASE+2), a
        jp check_mapped

; check_ram. Header at physical 0x81000. BBR is 0x80.
check_ram:
        xor a
        ld (BASE), a
        ld a, 0x10
        ld (BASE+1), a
        ld a, 0x08
        ld (BASE+2), a
        jp check_mapped

; check_mapped. C3, SCB1, length, and CRC-16. Carry when all match.
; CRC-16/CCITT-FALSE, init 0xFFFF, poly 0x1021. The two CRC bytes are
; read as zero. The length starts at 0x1000 and ends at or before 0x7FFFF.
check_mapped:
        ld a, (0x1000)
        cp 0xC3
        jp nz, chk_no
        ld a, (0x1003)
        cp 'S'
        jp nz, chk_no
        ld a, (0x1004)
        cp 'C'
        jp nz, chk_no
        ld a, (0x1005)
        cp 'B'
        jp nz, chk_no
        ld a, (0x1006)
        cp '1'
        jp nz, chk_no
        ld a, (0x1009)
        cp 0x08
        jp nc, chk_no
        cp 0x07
        jr c, chk_min
        ld hl, (0x1007)
        ld de, 0xF000
        or a
        sbc hl, de
        jr z, chk_min
        jr c, chk_min
        jp chk_no

chk_min:
        ld a, (0x1009)
        or a
        jr nz, chk_go
        ld a, (0x1008)
        or a
        jr nz, chk_go
        ld a, (0x1007)
        cp 12
        jp c, chk_no

chk_go:
        ld hl, (0x100A)
        ld (CRC_EXP), hl
        ld hl, (BASE)
        ld (CUR), hl
        ld a, (BASE+2)
        ld (CUR+2), a
        ld hl, (0x1007)
        ld (LEFT), hl
        ld a, (0x1009)
        ld (LEFT+2), a
; F3. The image starts at physical 0x81000. The burner's CHUNK and
; scratch sit at 0xFFB00 and 0xFFC00, so a length at or above 0x7EB00
; would overwrite them. Refuse it before any erase.
        ld hl, (LEFT)
        ld de, 0xEB00
        or a
        sbc hl, de
        ld a, (LEFT+2)
        sbc a, 0x07
        jp nc, chk_no
        xor a
        ld (IDX), a
        ld (IDX+1), a
        ld (IDX+2), a
        ld hl, 0xFFFF
        ld (CRCW), hl

chk_more:
        ld a, (LEFT)
        ld hl, LEFT+1
        or (hl)
        inc hl
        or (hl)
        jr z, chk_cmp
        ld a, (LEFT+2)
        or a
        jr nz, chk_n128
        ld a, (LEFT+1)
        or a
        jr nz, chk_n128
        ld a, (LEFT)
        cp 128
        jr c, chk_nset

chk_n128:
        ld a, 128

chk_nset:
        ld (NBYTE), a
        ld hl, (CUR)
        ld (DMA_SRC), hl
        ld a, (CUR+2)
        ld (DMA_SRC+2), a
        xor a
        ld (DMA_DST), a
        ld a, 0xFB
        ld (DMA_DST+1), a
        ld a, 0x0F
        ld (DMA_DST+2), a
        ld a, (NBYTE)
        ld (DMA_LEN), a
        xor a
        ld (DMA_LEN+1), a
        call dma_go
        ld a, (NBYTE)
        ld b, a
        ld de, CHUNK

chk_b:
        push bc
        call take_byte
        call crc_mem
        call idx_inc
        pop bc
        inc de
        djnz chk_b
        ld a, (NBYTE)
        ld hl, CUR
        call add8_24
        ld a, (NBYTE)
        ld hl, LEFT
        call sub8_24
        jr chk_more

chk_cmp:
        ld hl, (CRCW)
        ld de, (CRC_EXP)
        or a
        sbc hl, de
        jp nz, chk_no
        scf
        ret

chk_no:
        or a
        ret

; take_byte. A is the span byte. Offsets 0x0A and 0x0B are zero.
take_byte:
        ld a, (IDX+2)
        or a
        jr nz, tb_mem
        ld a, (IDX+1)
        or a
        jr nz, tb_mem
        ld a, (IDX)
        cp 0x0A
        jr z, tb_z
        cp 0x0B
        jr z, tb_z

tb_mem:
        ld a, (de)
        ret

tb_z:
        xor a
        ret

; crc_mem. Fold A into the image CRC at CRCW.
crc_mem:
        push de
        ld hl, (CRCW)
        call crc_byte
        ld (CRCW), hl
        pop de
        ret

; crc_byte. HL is the CRC. A is the byte. Poly 0x1021.
crc_byte:
        xor h
        ld h, a
        push bc
        ld b, 8

crc_bit:
        add hl, hl
        jr nc, crc_nxt
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a

crc_nxt:
        djnz crc_bit
        pop bc
        ret

; crc_buf. XMODEM CRC. HL is the initial value. DE is the bytes. BC is
; the count. Return. HL is the CRC.
crc_buf:
        ld a, b
        or c
        ret z

crc_blp:
        push bc
        ld a, (de)
        call crc_byte
        pop bc
        inc de
        dec bc
        ld a, b
        or c
        jr nz, crc_blp
        ret

idx_inc:
        ld hl, IDX
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret

; add8_24. Add A to the 24-bit value at HL.
add8_24:
        add a, (hl)
        ld (hl), a
        ret nc
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret

; sub8_24. Subtract A from the 24-bit value at HL.
sub8_24:
        ld c, a
        ld a, (hl)
        sub c
        ld (hl), a
        inc hl
        ld a, (hl)
        sbc a, 0
        ld (hl), a
        inc hl
        ld a, (hl)
        sbc a, 0
        ld (hl), a
        ret

; dma_go. Copy DMA_LEN bytes from DMA_SRC to DMA_DST. Physical addresses.
dma_go:
        ld a, (DMA_SRC)
        out0 (SAR0L), a
        ld a, (DMA_SRC+1)
        out0 (SAR0H), a
        ld a, (DMA_SRC+2)
        out0 (SAR0B), a
        ld a, (DMA_DST)
        out0 (DAR0L), a
        ld a, (DMA_DST+1)
        out0 (DAR0H), a
        ld a, (DMA_DST+2)
        out0 (DAR0B), a
        ld a, (DMA_LEN)
        out0 (BCR0L), a
        ld a, (DMA_LEN+1)
        out0 (BCR0H), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a

dma_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_wait
        ret

; xm_recv. XMODEM-128 CRC into physical RAM at 0x81000. Carry on EOT.
xm_recv:
        xor a
        ld (xm_err), a
        ld a, 0x81
        ld (dst_pg), a
        xor a
        ld (dst_lo), a
        ld (dst_hi), a
        ld a, 1
        ld (expect), a
        ld a, 10
        ld (nak_left), a
        ld b, 8

xm_c:
        ld a, 'C'
        call putc
        call xm_getc
        jr nc, xm_ctmo
        cp 0x01
        jr z, xm_soh
        cp 0x04
        jr z, xm_eot
        cp 0x18
        jr z, xm_can
        jr xm_c

xm_ctmo:
        djnz xm_c
        ld a, 1
        ld (xm_err), a
        or a
        ret

xm_can:
        ld a, 2
        ld (xm_err), a
        or a
        ret

xm_eot:
        ld a, 0x06
        call putc
        scf
        ret

xm_soh:
        call xm_packet
        jr nc, xm_nak
        or a
        jr nz, xm_ack
        call xm_store
        jr nc, xm_long
        ld a, (expect)
        inc a
        ld (expect), a

xm_ack:
        ld a, 10
        ld (nak_left), a
        ld a, 0x06
        call putc
        jr xm_c

xm_nak:
        ld a, 0x15
        call putc
        ld hl, nak_left
        dec (hl)
        jr nz, xm_c
        ld a, 3
        ld (xm_err), a
        or a
        ret

xm_long:
        ld a, 4
        ld (xm_err), a
        or a
        ret

; xm_packet. Carry and A = 0 for a new block. A = 1 for a duplicate.
xm_packet:
        call xm_getc
        ret nc
        ld c, a
        call xm_getc
        ret nc
        xor c
        cp 0xFF
        jr nz, xp_bad
        ld hl, PKT
        ld b, 128

xp_d:
        call xm_getc
        jr nc, xp_bad
        ld (hl), a
        inc hl
        djnz xp_d
        push bc
        ld hl, 0
        ld de, PKT
        ld bc, 128
        call crc_buf
        ld (CRCW), hl
        call xm_getc
        jr nc, xp_pop
        ld hl, (CRCW)
        cp h
        jr nz, xp_pop
        call xm_getc
        jr nc, xp_pop
        ld hl, (CRCW)
        cp l
        jr nz, xp_pop
        pop bc
        ld a, (expect)
        cp c
        jr z, xp_new
        dec a
        cp c
        jr z, xp_dup

xp_bad:
        or a
        ret

xp_pop:
        pop bc
        or a
        ret

xp_new:
        xor a
        scf
        ret

xp_dup:
        ld a, 1
        scf
        ret

; xm_store. Copy the packet to the RAM image. No carry if it will not fit.
xm_store:
        ld hl, PKT
        ld b, 128

xs_b:
        ld a, (hl)
        inc hl
        push hl
        push bc
        call ram_store
        pop bc
        pop hl
        jr nc, xs_no
        djnz xs_b
        scf
        ret

xs_no:
        or a
        ret

; ram_store. Write A at the next image byte. Pages 0x81 through 0xFF.
ram_store:
        push af
        ld a, (dst_pg)
        or a
        jr z, rs_no
        cp 0xFF
        jr z, rs_com
        ld b, a
        ld hl, (dst_lo)
        pop af
        ld c, 1
        call 0xF000
        jr rs_adv

; Page 0xFF is already mapped at logical 0xF000. Do not call the stub.
rs_com:
        ld hl, (dst_lo)
        ld a, h
        or 0xF0
        ld h, a
        pop af
        ld (hl), a

rs_adv:
        ld hl, (dst_lo)
        inc hl
        ld a, h
        cp 0x10
        jr c, rs_keep
        ld hl, 0
        ld a, (dst_pg)
        inc a
        jr z, rs_last
        ld (dst_pg), a

rs_keep:
        ld (dst_lo), hl
        scf
        ret

rs_last:
        xor a
        ld (dst_pg), a
        ld (dst_lo), hl
        scf
        ret

rs_no:
        pop af
        or a
        ret

; xm_getc. One ASCI0 byte. Carry when a byte arrives.
xm_getc:
        push bc
        push de
        ld c, 2
        ld de, 0

xg_lp:
        in0 a, (STAT0)
        and STAT0_RDRF
        jr nz, xg_got
        dec de
        ld a, d
        or e
        jr nz, xg_lp
        dec c
        jr nz, xg_lp
        pop de
        pop bc
        or a
        ret

xg_got:
        in0 a, (RDR0)
        pop de
        pop bc
        scf
        ret

; putc. Polled ASCI0. A is the byte.
putc:
        push af

putc_w:
        in0 a, (STAT0)
        and STAT0_TDRE
        jr z, putc_w
        pop af
        out0 (TDR0), a
        ret

; program. Erase and program 4 KB sectors from chip 0x1000.
; Sector 0 and every address at or above 0x80000 are refused.
program:
        call tail_save
        call stub_plant
        call fl_slow
        xor a
        ld (prog_i), a
        ld (prog_i+1), a
        ld (prog_i+2), a

pr_sec:
        call idx_done
        jr c, pr_ok
        call page_off
        jr c, pr_sok
        ld a, 3
        ld (fail_reason), a
        jr pr_bad

pr_sok:
        ld (cur_page), a
        call erase_page
        jr c, pr_byte
        ld a, 1
        ld (fail_reason), a
        jr pr_bad

pr_byte:
        call idx_done
        jr c, pr_ok
        call page_off
        jr c, pr_bok
        ld a, 3
        ld (fail_reason), a
        jr pr_bad

pr_bok:
        ld hl, cur_page
        cp (hl)
        jr nz, pr_sec
        call src_byte
        call prog_byte
        jr c, pr_next
        ld a, 2
        ld (fail_reason), a
        jr pr_bad

pr_next:
        call idx_prog
        jr pr_byte

pr_ok:
        call fl_fast
        scf
        ret

; pr_bad. Read mode, then record the physical address of prog_i.
pr_bad:
        ld hl, (prog_i)
        ld de, 0x1000
        add hl, de
        ld (fail_addr), hl
        ld a, (prog_i+2)
        adc a, 0
        ld (fail_addr+2), a
        ld a, 0xF0
        call cmd_5555
        call fl_fast
        or a
        ret

; idx_done. Carry when prog_i has reached the image length.
idx_done:
        ld a, (0x1009)
        ld hl, prog_i+2
        cp (hl)
        jr c, id_yes
        jr nz, id_no
        ld hl, (prog_i)
        ld de, (0x1007)
        or a
        sbc hl, de
        jr c, id_no

id_yes:
        scf
        ret

id_no:
        or a
        ret

idx_prog:
        ld hl, prog_i
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret

; split_index. A is prog_i >> 12. HL is the low 12 bits.
split_index:
        ld hl, (prog_i)
        ld a, h
        and 0xF0
        rrca
        rrca
        rrca
        rrca
        ld c, a
        ld a, h
        and 0x0F
        ld h, a
        ld a, (prog_i+2)
        add a, a
        add a, a
        add a, a
        add a, a
        or c
        ret

; page_off. Flash page in A, offset in HL. No carry when the page is
; sector 0 or at or above physical 0x80000.
page_off:
        call split_index
        inc a
        jr z, pg_no
        cp 0x80
        jr nc, pg_no
        scf
        ret

pg_no:
        or a
        ret

; src_byte. Byte of the RAM image at prog_i.
; Page 0xFF is common RAM. The stub covers the first bytes after tail_save.
src_byte:
        call split_index
        cp 0x7E
        jr z, src_hi
        add a, 0x81
        ld b, a
        ld c, 0
        jp 0xF000

src_hi:
        ld a, h
        or a
        jr nz, src_mem
        ld a, l
        cp STUB_LEN
        jr nc, src_mem
        ld h, 0
        ld de, save_buf
        add hl, de
        ld a, (hl)
        ret

src_mem:
        ld a, h
        or 0xF0
        ld h, a
        ld a, (hl)
        ret

; prog_byte. Program A at the flash byte selected by prog_i.
prog_byte:
        ld (PROG_DAT), a
        cp 0xFF
        jr z, pb_rd
        ld a, 0xA0
        call unlock
        call split_index
        inc a
        ld b, a
        ld a, (PROG_DAT)
        ld c, 1
        call 0xF000
        call split_index
        inc a
        ld b, a
        call poll_at
        ret nc

pb_rd:
        call split_index
        inc a
        ld b, a
        ld c, 0
        call 0xF000
        ld hl, PROG_DAT
        cp (hl)
        jr nz, pb_no
        scf
        ret

pb_no:
        or a
        ret

; tail_save. The last image page shares common RAM with the SST stub.
; Keep the bytes the stub will cover when the image reaches that page.
tail_save:
        ld a, (0x1009)
        cp 7
        jr c, ts_no
        jr nz, ts_do
        ld hl, (0x1007)
        ld de, 0xE000
        or a
        sbc hl, de
        jr z, ts_no
        jr c, ts_no

ts_do:
        ld hl, 0xF000
        ld de, save_buf
        ld bc, STUB_LEN
        ldir

ts_no:
        ret

; erase_page. A is the flash page. AA 55 80, AA 55, then 30 at the sector.
erase_page:
        ld (PROG_PG), a
        ld a, 0x80
        call unlock
        ld a, 0xAA
        call cmd_5555
        call cmd_2aaa
        ld a, (PROG_PG)
        ld b, a
        ld hl, 0
        ld a, 0x30
        ld c, 1
        call 0xF000
        ld a, (PROG_PG)
        ld b, a
        ld hl, 0
        jp poll_at

; unlock. AA, 55, then A at 0x5555.
unlock:
        push af
        ld a, 0xAA
        call cmd_5555
        call cmd_2aaa
        pop af
        jp cmd_5555

cmd_5555:
        ld b, 0x05
        ld hl, 0x0555
        ld c, 1
        jp 0xF000

cmd_2aaa:
        ld a, 0x55
        ld b, 0x02
        ld hl, 0x0AAA
        ld c, 1
        jp 0xF000

; poll_at. B is the page. HL is the offset. Carry when two reads match.
poll_at:
        ld a, b
        ld (POLL_PG), a
        ld (POLL_OFF), hl
        call poll_rd
        ld d, a
        ld e, 0
        ld bc, 0

pa_lp:
        call poll_rd
        cp d
        ld d, a
        jr nz, pa_mis
        inc e
        ld a, e
        cp 2
        jr z, pa_ok
        jr pa_dec

pa_mis:
        ld e, 0

pa_dec:
        dec bc
        ld a, b
        or c
        jr nz, pa_lp
        ld a, 0xF0
        call cmd_5555
        or a
        ret

pa_ok:
        scf
        ret

poll_rd:
        push bc
        push de
        ld a, (POLL_PG)
        ld b, a
        ld hl, (POLL_OFF)
        ld c, 0
        call 0xF000
        pop de
        pop bc
        ret

fl_slow:
        in0 a, (DCNTL)
        ld (DCNTL_SAVE), a
        or 0xC0
        out0 (DCNTL), a
        ret

fl_fast:
        ld a, (DCNTL_SAVE)
        out0 (DCNTL), a
        ret

s_noimg:  defm "flash: no image", 13, 10, 0
s_cancel: defm "flash: transfer cancelled", 13, 10, 0
s_crc:    defm "flash: image crc", 13, 10, 0
s_long:   defm "flash: image length", 13, 10, 0
s_imgbad: defm "flash: image check failed", 13, 10, 0
s_id:     defm "flash: id ", 0
s_id_exp: defm ", expected BFB7", 13, 10, 0
s_erase:  defm "flash: erase at 0x", 0
s_prog:   defm "flash: program at 0x", 0
s_bounds: defm "flash: bounds at 0x", 0
s_resend: defm "resend or reset", 13, 10, 0

dst_pg:
        defb 0

dst_lo:
        defb 0

dst_hi:
        defb 0

expect:
        defb 0

nak_left:
        defb 0

prog_i:
        defb 0, 0, 0

cur_page:
        defb 0

id_m:
        defb 0

id_d:
        defb 0

xm_err:
        defb 0

fail_reason:
        defb 0

fail_addr:
        defb 0, 0, 0

save_buf:
        defs SAVE_MAX

boot_end:
