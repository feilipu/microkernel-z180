; src/monitor/flash.asm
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
; SST39SF040 program path. Original sequence from the SST command set.
; Included from SECTION code_common. A fetch in the bank window aborts a
; command, so every routine here returns to read mode before ret. Do not
; call code_boot between the first 0xAA and the end of the poll. No 0x10
; chip erase. No DMA. Unlock addresses are absolute 0x5555 and 0x2AAA.

; A = BBR, HL = logical address for fl_addr. Clobber. AF, C, HL.
fl_bbr:
        ld hl, (fl_addr)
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
        ld a, (fl_addr+2)
        and 0x0F
        rlca
        rlca
        rlca
        rlca
        or c
        ret

; Map fl_addr. Caller is already DI. Return. HL logical, BBR set.
fl_map:
        call fl_bbr
        out0 (BBR), a
        ret

; Home bank. The shell home is 0. The kernel home is the monitor bank.
; A zero home stays one byte, so the shell common tail does not move.
fl_unmap:
        IF FL_HOME_BBR
        ld a, FL_HOME_BBR
        ELSE
        xor a
        ENDIF
        out0 (BBR), a
        ret

; Three memory waits. I/O waits stay as they were.
fl_slow:
        in0 a, (DCNTL)
        ld (fl_dcntl), a
        or 0xC0
        out0 (DCNTL), a
        ret

fl_fast:
        ld a, (fl_dcntl)
        out0 (DCNTL), a
        ret

; Write A at absolute HL. High bytes of the address are 0.
; Clobbers fl_addr and fl_data. Unmaps before return.
fl_cmd:
        ld (fl_data), a
        ld (fl_addr), hl
        ld hl, 0
        ld (fl_addr+2), hl
        call fl_map
        ld a, (fl_data)
        ld (hl), a
        jr fl_unmap

; AA, 55, then A as the action at 0x5555. Clobbers fl_addr.
fl_unlock:
        push af
        ld hl, 0x5555
        ld a, 0xAA
        call fl_cmd
        ld hl, 0x2AAA
        ld a, 0x55
        call fl_cmd
        pop af
        ld hl, 0x5555
        jr fl_cmd

fl_hold:
        ld hl, fl_addr
        ld de, fl_keep
        ld bc, 4
        ldir
        ret

fl_back:
        ld hl, fl_keep
        ld de, fl_addr
        ld bc, 4
        ldir
        ret

; C when fl_addr is a chip sector at or above 0x1000.
; NC refuses sector 0 and every address at or above 0x80000.
fl_safe:
        ld a, (fl_addr+3)
        or a
        jr nz, fsa_no
        ld a, (fl_addr+2)
        cp 0x08
        jr nc, fsa_no
        or a
        jr nz, fsa_yes
        ld a, (fl_addr+1)
        and 0xF0
        jr z, fsa_no

fsa_yes:
        scf
        ret

fsa_no:
        xor a
        ld (fl_match), a
        ret

; Poll the mapped address in HL. C when two equal pairs match.
; Timeout writes 0xF0, sets fl_match to 0xFF, and returns NC.
fl_poll:
        ld (fl_log), hl
        xor a
        ld (fl_match), a
        ld h, a
        ld l, a
        ld (fl_timo), hl
        ld a, 0x04
        ld (fl_timo+2), a
        ld hl, (fl_log)
        ld c, (hl)
fpl_lp:
        ld hl, (fl_log)
        ld a, (hl)
        cp c
        ld c, a
        jr nz, fpl_mis
        ld hl, fl_match
        inc (hl)
        ld a, (hl)
        cp 2
        jr z, fpl_ok
        jr fpl_dec

fpl_mis:
        xor a
        ld (fl_match), a
fpl_dec:
        ld hl, fl_timo
        ld a, (hl)
        sub 1
        ld (hl+), a
        ld a, (hl)
        sbc a, 0
        ld (hl+), a
        ld a, (hl)
        sbc a, 0
        ld (hl), a
        jr nc, fpl_lp
        ld a, 0xFF
        ld (fl_match), a
        ld hl, 0x5555
        ld a, 0xF0
        call fl_cmd
        or a
        ret

fpl_ok:
        scf
        ret

; DI, hold the address, slow the waits, unlock with the command in A.
fc_arm:
        di
        push af
        call fl_hold
        call fl_slow
        pop af
        jp fl_unlock

; Erase the 4096-byte sector at fl_addr. C on completion.
fl_erase:
        call fl_safe
        ret nc
        ld a, 0x80
        call fc_arm
        ld hl, 0x5555
        ld a, 0xAA
        call fl_cmd
        ld hl, 0x2AAA
        ld a, 0x55
        call fl_cmd
        call fl_back
        call fl_map
        ld a, 0x30
        ld (hl), a
        call fl_poll
        jr fl_done

; Program fl_data at fl_addr. C when the byte reads back.
fl_prog:
        call fl_safe
        ret nc
        ld a, (fl_data)
        ld (fl_byte), a
        ld a, 0xA0
        call fc_arm
        ld a, (fl_byte)
        ld (fl_data), a
        call fl_back
        call fl_map
        ld a, (fl_data)
        ld (hl), a
        call fl_poll
        jr nc, fl_done
        ld hl, (fl_log)
        ld a, (hl)
        ld hl, fl_data
        cp (hl)
        jr nz, fpr_bad
        scf
        jr fl_done

fpr_bad:
        xor a
        ld (fl_match), a
; fl_done. Unmap, restore waits, keep the carry. Interrupts stay off.
fl_done:
        push af
        call fl_unmap
        call fl_fast
        pop af
        ret

; C when the id is 0xBFB7. Always returns the part to read mode.
fl_id:
        di
        call fl_slow
        ld a, 0x90
        call fl_unlock
        ld hl, 0
        ld (fl_addr), hl
        ld (fl_addr+2), hl
        call fl_map
        ld a, (hl)
        ld (fl_idm), a
        inc hl
        ld a, (hl)
        ld (fl_idd), a
        call fl_unmap
        ld hl, 0x5555
        ld a, 0xF0
        call fl_cmd
        call fl_fast
        ei
        ld a, (fl_idm)
        cp 0xBF
        jr nz, fi_no
        ld a, (fl_idd)
        cp 0xB7
        jr nz, fi_no
        scf
        ret

fi_no:
        or a
        ret

; Read one array byte at fl_addr into A and fl_data.
fl_read:
        di
        call fl_map
        ld a, (hl)
        ld (fl_data), a
        call fl_unmap
        ei
        ret

; Program the staged image. This code is common RAM, the SRAM copy.
; A fetch from the flash bank aborts an SST write. The first erase
; blanks the shell, so this routine must not call the shell.
; Call. CBR is 0xF0. The image is at physical 0x80000. fl_mleft is
; the length. fl_addr is the first program byte. Return. Never.
; fl_reset copies common from flash and starts the shell.
; This label is in SECTION code_common. The map address must be at or
; above 0xF000. z88dk $ is the section offset, so do not test $ here.
fl_commit:
        di
        in0 a, (CBR)
        cp 0xF0
        jp nz, fc_noram
        ld hl, 0
        ld (fl_i), hl
fc_sec:
        call fc_zml
        jp z, fc_ok
        call fl_hold
        ld hl, (fl_i)
        ld (fl_ptr), hl
        ld hl, fl_mleft
        ld de, work
        ld bc, 4
        ldir
        xor a
        ld (fl_diff), a
        ld h, a
        ld l, a
        ld (fl_span), hl
; Two staged bytes share one SRAM map and one flash map. An odd
; index, a last byte, or a 4K edge stays one byte: an even address
; plus one never leaves its 4K page, and each sector starts aligned.
; B is the number of bytes to step. A mismatch stores 1, not the byte.
fc_cmp:
        ld a, (fl_span+1)
        cp 0x10
        jr nc, fc_got
        call fc_zml
        jr z, fc_got
        call fc_page
        ld a, (bc)
        ld e, a
        ld a, c
        rrca
        jr c, fc_one
        ld a, (fl_mleft)
        dec a
        jr z, fc_one
        inc bc
        ld a, (bc)
        ld d, a
        ld b, 2
        jr fc_map
fc_one:
        ld b, 1
fc_map:
        call fl_map
        ld a, (hl)
        cp e
        jr nz, fc_set
        ld a, b
        dec a
        jr z, fc_ud
        inc hl
        ld a, (hl)
        cp d
        jr z, fc_ud
fc_set:
        ld a, 1
        ld (fl_diff), a
fc_ud:
        call fl_unmap
fc_st:
        call fc_step
        djnz fc_st
        jr fc_cmp

fc_got:
        ld a, (fl_diff)
        or a
        jp z, fc_sec
        call fl_back
        ld hl, (fl_ptr)
        ld (fl_i), hl
        ld hl, work
        ld de, fl_mleft
        ld bc, 4
        ldir
        call fl_erase
        jr nc, fc_bad
        ld hl, (fl_span)
        ld (fl_todo), hl
fc_pr:
        ld hl, (fl_todo)
        ld a, h
        or l
        jr z, fc_sum
        dec hl
        ld (fl_todo), hl
        call fc_sram
        cp 0xFF
        jr z, fc_ff
        ld (fl_data), a
        call fl_prog
        jr nc, fc_bad
        jr fc_adv

fc_ff:
        call fc_flash
        ld a, (fl_data)
        cp 0xFF
        jr nz, fc_vf

fc_adv:
        ld hl, fl_addr
        call fc_inc4
        ld hl, (fl_i)
        inc hl
        ld (fl_i), hl
        call fc_decml
        jr fc_pr

fc_sum:
        ld hl, (fl_wrote)
        ld de, (fl_span)
        add hl, de
        ld (fl_wrote), hl
        jp nc, fc_sec
        ld hl, fl_wrote+2
        inc (hl)
        jp fc_sec

fc_ok:
        ld hl, s_fcpr
        call fc_str
        call fc_dec
        ld hl, s_fcby
        call fc_str
        ld a, 10
        call fc_putc
        jp fl_reset

fc_bad:
        ld a, (fl_match)
        cp 0xFF
        jr z, fc_to

fc_vf:
        ld hl, s_fcvf
        jr fc_msg

fc_to:
        ld hl, s_fcto
fc_msg:
        call fc_str
        ld a, (fl_keep+2)
        call fc_hex8
        ld a, (fl_keep+1)
        call fc_hex8
        ld a, (fl_keep)
        call fc_hex8
        ld a, 10
        call fc_putc
fc_halt:
        di
        halt

fc_noram:
        ld hl, s_fcram
        call fc_str
        IF FL_HOME_BBR
        ld a, FL_HOME_BBR
        ELSE
        xor a
        ENDIF
        out0 (BBR), a
        ei
        jp mon_prompt

; Z when no staged bytes remain.
fc_zml:
        ld hl, fl_mleft
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        ret

; One staged byte. Falls through into fc_decml.
fc_step:
        ld hl, fl_addr
        call fc_inc4
        ld hl, (fl_i)
        inc hl
        ld (fl_i), hl
        ld hl, (fl_span)
        inc hl
        ld (fl_span), hl
fc_decml:
        push bc
        ld hl, fl_mleft
        ld a, (hl)
        sub 1
        ld (hl), a
        ld b, 3
fc_d4:
        inc hl
        ld a, (hl)
        sbc a, 0
        ld (hl), a
        djnz fc_d4
        pop bc
        ret

fc_inc4:
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret

; A is the SRAM byte at fl_i. BBR is the home bank on return. Caller is DI.
fc_sram:
        call fc_page
        ld a, (bc)
        push af
        IF FL_HOME_BBR
        ld a, FL_HOME_BBR
        ELSE
        xor a
        ENDIF
        out0 (BBR), a
        pop af
        ret

; Map fl_i. BC is the logical address. HL is the index.
; BBR stays on that SRAM page. The caller restores the home bank.
; STAGE_BBR is 0x80 in the shell. The kernel nucleus owns 0x80.
fc_page:
        ld hl, (fl_i)
        ld a, h
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        add a, STAGE_BBR
        out0 (BBR), a
        ld a, h
        and 0x0F
        ld b, a
        ld c, l
        ret

; Store A at fl_i and advance. BBR is the home bank on return, so the
; next fetch comes from the caller. Call before any erase.
fc_store:
        ld (fl_byte), a
        ld a, i
        di
        push af
        call fc_page
        ld a, (fl_byte)
        ld (bc), a
        inc hl
        ld (fl_i), hl
        IF FL_HOME_BBR
        ld a, FL_HOME_BBR
        ELSE
        xor a
        ENDIF
        out0 (BBR), a
        pop af
        jp po, fcs_off
        ei
fcs_off:
        ret

; Read fl_addr into fl_data. Leaves the home bank and interrupts off.
fc_flash:
        call fl_map
        ld a, (hl)
        ld (fl_data), a
        jp fl_unmap

fc_str:
        ld a, (hl)
        or a
        ret z
        push hl
        call fc_putc
        pop hl
        inc hl
        jr fc_str

fc_putc:
        push af
        push bc
        ld bc, PUT_SPIN
fcp_w:
        in0 a, (STAT0)
        and STAT0_TDRE
        jr nz, fcp_tx
        dec bc
        ld a, b
        or c
        jr nz, fcp_w
        jr fcp_w1

fcp_tx:
        pop bc
        pop af
        push af
        push bc
        out0 (TDR0), a
fcp_w1:
        ld bc, PUT_SPIN
fcp_w1l:
        in0 a, (STAT1)
        and STAT0_TDRE
        jr nz, fcp_tx1
        dec bc
        ld a, b
        or c
        jr nz, fcp_w1l
        pop bc
        pop af
        ret

fcp_tx1:
        pop bc
        pop af
        out0 (TDR1), a
        ret

fc_hex8:
        push af
        rrca
        rrca
        rrca
        rrca
        call fc_nib
        pop af
fc_nib:
        and 0x0F
        add a, '0'
        cp '9'+1
        jr c, fc_putc
        add a, 'A'-'0'-10
        jr fc_putc

fc_dec:
        ld a, (fl_wrote+2)
        or a
        jr z, fc_d16
        ld hl, s_fc64
        jr fc_str

fc_d16:
        ld hl, (fl_wrote)
        xor a
        ld (fl_match), a
        ld bc, 10000
        call fc_dig
        ld bc, 1000
        call fc_dig
        ld bc, 100
        call fc_dig
        ld bc, 10
        call fc_dig
        ld a, l
        add a, '0'
        jr fc_putc

fc_dig:
        ld a, '0'-1
fc_dl:
        inc a
        or a
        sbc hl, bc
        jr nc, fc_dl
        add hl, bc
        push hl
        cp '0'
        jr nz, fc_do
        ld a, (fl_match)
        or a
        jr z, fc_ds
        ld a, '0'
fc_do:
        ld (fl_match), a
        call fc_putc
fc_ds:
        pop hl
        ret

s_fcpr: defm "Programmed ", 0
s_fcby: defm " bytes", 0
s_fc64: defm "65536", 0
s_fcto: defm "flash: timeout ", 0
s_fcvf: defm "flash: verify ", 0
s_fcram: defm "flash not in ram", 10, 0

fl_addr:        defs 4
fl_keep:        defs 4
fl_base:        defs 4
fl_left:        defs 4
fl_mleft:       defs 4
fl_mark:        defs 4
fl_wrote:       defs 4
fl_n:           defw 0
fl_span:        defw 0
fl_i:           defw 0
fl_ptr:         defw 0
fl_todo:        defw 0
fl_log:         defw 0
fl_timo:        defs 3
fl_data:        defb 0
fl_byte:        defb 0
fl_idm:         defb 0
fl_idd:         defb 0
fl_dcntl:       defb 0
fl_match:       defb 0
fl_msec:        defb 0
fl_mstep:       defb 0
fl_step:        defb 0
fl_diff:        defb 0
