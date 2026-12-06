; src/monitor/bdosdisk.asm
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
; Disk BDOS for one CP/M bank. bd_gate calls bd_rom with BBR 0.
; An open is a write lock. Eight slots of 24 bytes.
; The FCB keeps the start cluster and the size, so a later read
; still works after the lock is released.
; A sequential read at end of file releases that lock.
; The same bank may open the name again. Another bank gets 0xFF.
; Search does not lock. Users 0 to 15 share the drive directory.
; A '?' drive means the current drive.
; Erase, make, write, and rename update the drive directory.
; Random read, random write, and file size use the same lock.

defc LCK_N = 8

; bd_rom. Disk functions. Call. bd_fn, bd_fcb, and the bank row set.
; Return. bd_ret holds A. bd_ret_h holds H for function 24.
; Clobber. AF, BC, DE, HL.
bd_rom:

        xor a
        ld (bd_dmacopy), a
        ld a, LED_SLOW
        call led_enter
        ld a, (bd_fn)
        cp 13
        jp z, bdr_reset
        cp 14
        jp z, bdr_select
        cp 15
        jp z, bdr_open
        cp 16
        jp z, bdr_close
        cp 17
        jp z, bdr_first
        cp 18
        jp z, bdr_next
        cp 19
        jp z, bdr_del
        cp 20
        jp z, bdr_read
        cp 21
        jp z, bdr_write
        cp 22
        jp z, bdr_make
        cp 23
        jp z, bdr_ren
        cp 24
        jp z, bdr_login
        cp 33
        jp z, bdr_rrd
        cp 34
        jp z, bdr_wran
        cp 27
        jp z, bdr_alv
        cp 31
        jp z, bdr_dpb
        cp 35
        jp z, bdr_size
        jp bdr_ff

; bdr_out. Store A and clear the high byte. Restores the bank lamp.
bdr_out:

        ld (bd_ret), a
        xor a
        ld (bd_ret_h), a
; bdr_led. Bank lamp. Depth 0 so the next shell prompt owns the lamp.
; led_leave is not used. A nested sector must not snap the lamp on.
bdr_led:

        xor a
        ld (led_depth), a
        ld a, LED_BANK
        ld (led_mode), a
        ld a, LED_BIT
        ld (led_image), a
        out (LED_PORT), a
        ret

; bdr_ff. Not found. A is 0xFF.
bdr_ff:

        ld a, 0xFF
        jr bdr_out

; bdr_e1. End of file. A is 1 so the CCP DEC A sees a clean end.
bdr_e1:

        ld a, 1
        jr bdr_out

; bdr_e2. Read error. A is 2. The CCP prints Bad load.
bdr_e2:

        ld a, 2
        jr bdr_out

; bdr_out_h. Function 24. H and L are the login mask. A returns L.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_out_h:

        ld a, h
        ld (bd_ret_h), a
        ld a, l
        ld (bd_ret), a
        jr bdr_led

; Drive from the FCB. Byte 0 means the current drive.
; C when the drive is 0-15. bd_res holds it.
bdr_drive:

        ld a, (bd_fcb)
        cp '?'
        jr z, bdd_cur
        or a
        jr z, bdd_cur
        dec a
        jr bdd_st
bdd_cur:

        ld a, (bd_drv_c)
bdd_st:

        cp 16
        ret nc
        ld (bd_res), a
        scf
        ret

; Directory for this FCB. Users 0 to 15. C when dir_clus is mounted.
bdr_dir:

        ld a, (bd_usr_c)
        cp 16
        ret nc
        call bdr_drive
        ret nc
        ld a, (bd_res)
        call dvp_slot
        call clus_ge2
        ret nc
        ex de, hl
        ld hl, dir_clus
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        scf
        ret

; bdr_reset. Function 13. Drops this bank's locks. Returns 0.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_reset:

        ld c, 0
brs_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, brs_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, brs_back
        dec hl
        ld (hl), 0
        jr brs_nx
brs_back:

        dec hl
brs_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, brs_lp
        xor a
        jp bdr_out

; bdr_select. Function 14. E is the drive. 0 when that letter is mounted.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_select:

        ld a, (bd_param)
        cp 16
        jp nc, bdr_ff
        call dvp_slot
        call clus_ge2
        jp nc, bdr_ff
        xor a
        jp bdr_out

; bdr_open. Function 15. Locks the name. Returns 0, or 0xFF when
; the name is missing or another bank holds the lock.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_open:

        call bdr_dir
        jp nc, bdr_ff
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call dir_find
        jp nc, bdr_ff
        ld a, (dirent+11)
        and 0x18
        jp nz, bdr_ff
        call lck_take
        jp nc, bdr_ff
        call lck_fill
        call fcb_arm
        ld a, (bd_res)
        inc a
        ld (bd_fcb), a
        xor a
        ld (bd_fcb+12), a
        ld (bd_fcb+13), a
        ld (bd_fcb+14), a
        ld (bd_fcb+32), a
        call bdr_rc
        xor a
        jp bdr_out

; RC from the directory size. A full extent is 128 records.
; A 128-byte file is RC 1. An empty file is RC 0.
bdr_rc:

        ld a, (dirent+30)
        or a
        jr nz, brc_full
        ld a, (dirent+31)
        or a
        jr nz, brc_full
        ld a, (dirent+29)
        cp 0x40
        jr nc, brc_full
        ld hl, (dirent+28)
        ld de, 127
        add hl, de
        ld b, 7
brc_sh:

        srl h
        rr l
        djnz brc_sh
        ld a, l
        ld (bd_fcb+15), a
        ret
brc_full:

        ld a, 128
        ld (bd_fcb+15), a
        ret

; bdr_close. Function 16. Drops a matching lock. Returns 0 anyway.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_close:

        call bdr_drive
        jr nc, bcl_ok
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call lck_free
bcl_ok:

        xor a
        jp bdr_out

; lck_free. Drop this bank's lock for name11. A missing lock returns.
lck_free:

        ld c, 0
lfr_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, lfr_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, lfr_nx
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, lfr_nx
        inc hl
        push bc
        ld de, name11
        ld b, 11
lfr_nm:

        ld a, (de)
        cp (hl)
        jr nz, lfr_no
        inc hl
        inc de
        djnz lfr_nm
        pop bc
        call lck_at
        ld (hl), 0
        ret
lfr_no:

        pop bc
lfr_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, lfr_lp
        ret

; bdr_first. Function 17. Search from the start of the drive.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_first:

        ld hl, 0
        ld (bd_di), hl
        ld (bd_xn), hl
; bdr_next. Function 18. The FCB stays from function 17.
; A '?' extent returns every extent. A number returns that extent.
; A is 0 and the 32-byte entry sits at the DMA start.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_next:

        call bdr_dir
        jp nc, bdr_ff
bn_lp:

        ld hl, (bd_di)
        ld a, h
        cp 16
        jp nc, bdr_ff
        ld a, (bd_xn+1)
        ld hl, bd_xn
        or (hl)
        jr z, bn_load
        ld hl, (bd_di)
        ld (dir_i), hl
        call dir_load
        jp nc, bn_skip
        jr bn_ent
bn_load:

        ld hl, (bd_di)
        ld (dir_i), hl
        call dir_load
        jp nc, bdr_ff
bn_ent:

        ld a, (dirent)
        or a
        jp z, bdr_ff
        cp 0xE5
        jp z, bn_skip
        cp '.'
        jp z, bn_skip
        ld a, (dirent+11)
        and 0x18
        jp nz, bn_skip
        call bdr_match
        jp nc, bn_skip
        ld a, (bd_fcb+12)
        cp '?'
        jr z, bn_wild
        call bdr_req
        call bdr_one
        jp nc, bn_skip
        jp bn_done
bn_wild:

        ld hl, (bd_xn)
        call bdr_one
        jp nc, bn_skip
        ld hl, (bd_bpc)
        inc hl
        push hl
        call bdr_fit
        pop hl
        jr nc, bn_done
        ld (bd_xn), hl
        jp bn_out
bn_done:

        ld hl, 0
        ld (bd_xn), hl
        ld hl, (bd_di)
        inc hl
        ld (bd_di), hl
bn_out:

        ld a, 1
        ld (bd_dmacopy), a
        xor a
        jp bdr_out
bn_skip:

        ld hl, 0
        ld (bd_xn), hl
        ld hl, (bd_di)
        inc hl
        ld (bd_di), hl
        jp bn_lp

; C when the 11-byte name matches. A question mark matches any byte.
bdr_match:

        ld hl, bd_fcb+1
        ld de, dirent
        ld b, 11
bm_lp:

        ld a, (hl)
        cp '?'
        jr z, bm_nx
        ld a, (de)
        cp (hl)
        jr z, bm_nx
        or a
        ret
bm_nx:

        inc hl
        inc de
        djnz bm_lp
        scf
        ret

; bdr_read. Function 20. The FCB or the lock supplies the chain.
; A is 0 with bd_dmacopy set, 1 at end of file, or 2 on a bad read.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_read:

        call bdr_hold
        jp nc, bdr_e2
        call rec_off
        call rec_have
        jr c, brd_body
        call lck_free
        jp bdr_e1
brd_body:

        call rec_load
        jp nc, bdr_e2
        ld a, 1
        ld (bd_dmacopy), a
        call rec_bump
        xor a
        jp bdr_out

; bdr_login. Function 24. HL is a bit per mounted drive. A returns L.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_login:

        ld hl, 0
        ld de, 1
        ld c, 0
bl_lp:

        push hl
        push de
        ld a, c
        call dvp_slot
        call clus_ge2
        pop de
        pop hl
        jr nc, bl_nx
        ld a, l
        or e
        ld l, a
        ld a, h
        or d
        ld h, a
bl_nx:

        ld a, e
        add a, a
        ld e, a
        ld a, d
        rla
        ld d, a
        inc c
        ld a, c
        cp 16
        jr c, bl_lp
        jp bdr_out_h

; HL = lock slot C. C is kept. A slot is 24 bytes.
lck_at:

        push bc
        ld h, c
        ld l, 24
        mlt hl
        ld de, lck_tab
        add hl, de
        pop bc
        ret

; C and C = slot when this bank may hold the name.
; Carry clear when another bank already holds it, or the table is full.
lck_take:

        ld c, 0
        ld b, 0xFF
ltk_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, ltk_free
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, ltk_other
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, ltk_next
        inc hl
        push bc
        ld de, name11
        ld b, 11
ltk_nm:

        ld a, (de)
        cp (hl)
        jr nz, ltk_nmno
        inc hl
        inc de
        djnz ltk_nm
        pop bc
        scf
        ret
ltk_nmno:

        pop bc
        jr ltk_next
ltk_other:

        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, ltk_next
        inc hl
        push bc
        ld de, name11
        ld b, 11
ltk_o:

        ld a, (de)
        cp (hl)
        jr nz, ltk_ono
        inc hl
        inc de
        djnz ltk_o
        pop bc
        or a
        ret
ltk_ono:

        pop bc
ltk_next:

        inc c
        ld a, c
        cp LCK_N
        jr c, ltk_lp
        ld a, b
        cp 0xFF
        jr z, ltk_none
        ld c, a
        scf
        ret
ltk_free:

        ld a, b
        cp 0xFF
        jr nz, ltk_next
        ld b, c
        jr ltk_next
ltk_none:

        or a
        ret

; Fill slot C from the open directory entry.
lck_fill:

        call lck_at
        ld (hl), 1
        inc hl
        ld a, (cpm_bank)
        ld (hl), a
        inc hl
        ld a, (bd_res)
        ld (hl), a
        inc hl
        ex de, hl
        ld hl, name11
        ld bc, 11
        ldir
        ex de, hl
        call ent_clus
        ld de, dirent+28
        ld b, 4
lcf_s:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz lcf_s
        ret

; C when a lock matches this bank, drive, and name.
; clus and file_size are copied from the slot.
lck_load:

        ld c, 0
ll_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, ll_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, ll_nx
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, ll_nx
        inc hl
        push bc
        ld de, name11
        ld b, 11
ll_nm:

        ld a, (de)
        cp (hl)
        jr nz, ll_no
        inc hl
        inc de
        djnz ll_nm
        pop bc
        ld de, clus
        ld b, 4
ll_c:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz ll_c
        ld de, file_size
        ld b, 4
ll_z:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz ll_z
        scf
        ret
ll_no:

        pop bc
ll_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, ll_lp
        or a
        ret

; bd_off = EX * 16384 + CR * 128.
rec_off:

        ld hl, bd_off
        call u32_zero
        ld a, (bd_fcb+32)
        ld h, a
        ld l, 128
        mlt hl
        ld (bd_off), hl
        ld a, (bd_fcb+12)
        ld h, a
        ld l, 64
        mlt hl
        ld a, (bd_off+1)
        add a, l
        ld (bd_off+1), a
        ld a, (bd_off+2)
        adc a, h
        ld (bd_off+2), a
        ld a, (bd_off+3)
        adc a, 0
        ld (bd_off+3), a
        ret

; C when bd_off is below file_size.
rec_have:

        ld hl, bd_off
        ld de, file_size
        jp u32_cmp

; Advance CR. At 128, CR returns to 0 and EX increments.
rec_bump:

        ld hl, bd_fcb+32
        inc (hl)
        ld a, (hl)
        cp 128
        ret c
        ld (hl), 0
        ld hl, bd_fcb+12
        inc (hl)
        ret

; Read one record at bd_off into bd_rec. Short tails stay 0x1A.
; C when the record is staged. Carry clear on a broken chain.
rec_load:

        ld a, (vol_csize)
        or a
        ret z
        ld hl, bd_tmp
        ld de, file_size
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_tmp
        ld de, bd_off
        call u32_sub
        ld a, (bd_tmp+1)
        or a
        jr nz, rl_128
        ld a, (bd_tmp+2)
        or a
        jr nz, rl_128
        ld a, (bd_tmp+3)
        or a
        jr nz, rl_128
        ld a, (bd_tmp)
        or a
        ret z
        cp 128
        jr c, rl_set
rl_128:

        ld a, 128
rl_set:

        ld (bd_left), a
        ld hl, bd_bpc4
        call u32_zero
        ld a, (vol_csize)
        ld h, a
        ld l, 0
        add hl, hl
        ld (bd_bpc), hl
        ld (bd_bpc4), hl
        ld hl, bd_skip
        ld de, bd_off
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, 255
        ld (bd_hop), a
rl_walk:

        ld a, (bd_hop)
        or a
        ret z
        dec a
        ld (bd_hop), a
        ld hl, bd_skip
        ld de, bd_bpc4
        call u32_cmp
        jr c, rl_here
        ld hl, bd_skip
        ld de, bd_bpc4
        call u32_sub
        call fat_get
        ret nc
        call fat_cont
        ret nc
        ld hl, clus
        ld de, fatent
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        jr rl_walk
rl_here:

        ld hl, bd_rec
        ld b, 128
        ld a, 0x1A
rl_pad:

        ld (hl), a
        inc hl
        djnz rl_pad
        ld hl, bd_rec
        ld (bd_dst), hl
        ld a, (bd_skip+1)
        srl a
        ld (bd_sector), a
        ld a, (bd_skip)
        ld (bd_boff), a
        ld a, (bd_skip+1)
        and 1
        ld (bd_boff+1), a
rl_sec:

        ld a, (bd_left)
        or a
        jp z, rl_yes
        ld a, (bd_sector)
        ld hl, vol_csize
        cp (hl)
        jr c, rl_rd
        call fat_get
        ret nc
        call fat_cont
        ret nc
        ld hl, clus
        ld de, fatent
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        xor a
        ld (bd_sector), a
        ld (bd_boff), a
        ld (bd_boff+1), a
rl_rd:

        call clus_ge2m
        ret nc
        call clus_lba
        ret nc
        ld a, (bd_sector)
        or a
        jr z, rl_got
        ld b, a
rl_inc:

        ld hl, lba
        call u32_inc
        djnz rl_inc
rl_got:

        call sd_read
        ret nc
        ld hl, 512
        ld de, (bd_boff)
        or a
        sbc hl, de
        ld a, h
        or a
        jr nz, rl_all
        ld a, (bd_left)
        cp l
        jr c, rl_cnt
        ld a, l
        jr rl_cnt
rl_all:

        ld a, (bd_left)
rl_cnt:

        or a
        ret z
        ld (bd_n), a
        ld b, a
        ld hl, secbuf
        ld de, (bd_boff)
        add hl, de
        ld de, (bd_dst)
rl_cp:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz rl_cp
        ld (bd_dst), de
        ld a, (bd_left)
        ld hl, bd_n
        sub (hl)
        ld (bd_left), a
        xor a
        ld (bd_boff), a
        ld (bd_boff+1), a
        ld hl, bd_sector
        inc (hl)
        jp rl_sec
rl_yes:

        scf
        ret

; bdr_hold. Chain for read or write. The lock wins when this bank
; still holds the name. Otherwise the sealed FCB supplies the chain,
; and a free slot is taken again. A foreign lock returns carry clear.
; Call. FCB staged. Return. Carry set. clus and file_size loaded.
; Clobber. AF, BC, DE, HL.
bdr_hold:

        call bdr_dir
        ret nc
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call lck_load
        jr nc, bh_fcb
        call fcb_store
        scf
        ret
bh_fcb:

        call fcb_ok
        ret nc
        call dir_find
        jr nc, bh_gone
        call lck_other
        ret nc
        call lck_take
        jr nc, bh_full
        call lck_fill
bh_full:

        call fcb_take
        ret nc
        call lck_size
        scf
        ret
bh_gone:

        jp fcb_take

; bd_off = random record * 128. The record is FCB bytes 33 to 35.
; bdr_roff. Random offset. Call. FCB staged. Return. bd_off set.
; Clobber. AF, BC, HL.
bdr_roff:

        ld hl, bd_off
        call u32_zero
        ld a, (bd_fcb+33)
        ld (bd_off), a
        ld a, (bd_fcb+34)
        ld (bd_off+1), a
        ld a, (bd_fcb+35)
        ld (bd_off+2), a
        ld b, 7
brf_sh:

        ld hl, bd_off
        call u32_shl1
        djnz brf_sh
        ret

; bdr_rrd. Function 33. Reads the random record into the DMA buffer.
; A is 0, 1 past the end, or 2 when the chain is broken.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_rrd:

        call bdr_hold
        jp nc, bdr_e2
        call bdr_roff
        call rec_have
        jp nc, bdr_e1
        call rec_load
        jp nc, bdr_e2
        ld a, 1
        ld (bd_dmacopy), a
        xor a
        jp bdr_out

; bdr_write. Function 21. Writes the next sequential record.
; A is 0, or 1 when the card refuses.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_write:

        call bdr_hold
        jp nc, bdr_e2
        call rec_off
        jr bdr_wrec

; bdr_wran. Function 34. Writes the random record.
; A is 0, or 1 when the card refuses.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_wran:

        call bdr_hold
        jp nc, bdr_e2
        call bdr_roff
; bdr_wrec. Record write. Stores bd_rec and commits the size.
bdr_wrec:

        call rec_store
        jp nc, bdr_e1
        ld a, (bd_fn)
        cp 21
        jr nz, bwr_com
        call rec_bump
bwr_com:

        call bdr_commit
        jp nc, bdr_e2
        xor a
        jp bdr_out

; bdr_size. Function 35. Stores the record count in the random field.
; A is 0, or 0xFF when the name is missing.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_size:

        call bdr_dir
        jp nc, bdr_ff
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call dir_find
        jp nc, bdr_ff
        ld hl, bd_tmp
        ld de, dirent+28
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_tmp
        ld de, const127
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld b, 7
bsz_sh:

        ld hl, bd_tmp
        call u32_shr1
        djnz bsz_sh
        ld a, (bd_tmp)
        ld (bd_fcb+33), a
        ld a, (bd_tmp+1)
        ld (bd_fcb+34), a
        ld a, (bd_tmp+2)
        ld (bd_fcb+35), a
        xor a
        jp bdr_out

; bdr_make. Function 22. Creates or replaces the name and locks it.
; A is 0, or 0xFF when the drive, the name, or the card refuses.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_make:

        call bdr_dir
        jp nc, bdr_ff
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call bdr_qmark
        jp c, bdr_ff
        call lck_take
        jp nc, bdr_ff
        call file_make
        jp nc, bdr_ff
        call lck_fill
        call fcb_arm
        ld a, (bd_res)
        inc a
        ld (bd_fcb), a
        xor a
        ld (bd_fcb+12), a
        ld (bd_fcb+13), a
        ld (bd_fcb+14), a
        ld (bd_fcb+15), a
        ld (bd_fcb+32), a
        jp bdr_out

; C when name11 contains a question mark.
; bdr_qmark. Wildcard test. Call. Name packed. Return. Carry set if wild.
; Clobber. AF, BC, HL.
bdr_qmark:

        ld hl, name11
        ld b, 11
bq_lp:

        ld a, (hl)
        cp '?'
        jr z, bq_yes
        inc hl
        djnz bq_lp
        or a
        ret
bq_yes:

        scf
        ret

; bdr_del. Function 19. Erases one name, or every wildcard match.
; A is 0 when a file was erased, or 0xFF when none was.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_del:

        call bdr_dir
        jp nc, bdr_ff
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call bdr_qmark
        jp c, bdr_wild
        call dir_find
        jp nc, bdr_ff
        call bdr_kill
        jp nc, bdr_ff
        xor a
        jp bdr_out

; bdr_wild. Wildcard erase. Counts erased files in bd_hop.
bdr_wild:

        ld hl, 0
        ld (bd_di), hl
        xor a
        ld (bd_hop), a
bw_lp:

        ld hl, (bd_di)
        ld a, h
        cp 16
        jr nc, bw_end
        ld (dir_i), hl
        call dir_load
        jr nc, bw_end
        ld a, (dirent)
        or a
        jr z, bw_end
        cp 0xE5
        jr z, bw_nx
        cp '.'
        jr z, bw_nx
        call bdr_match
        jr nc, bw_nx
        call bdr_kill
        jr nc, bw_nx
        ld hl, bd_hop
        inc (hl)
bw_nx:

        ld hl, (bd_di)
        inc hl
        ld (bd_di), hl
        jr bw_lp
bw_end:

        ld a, (bd_hop)
        or a
        jp z, bdr_ff
        xor a
        jp bdr_out

; Erase the staged entry. NC for a directory or another bank's lock.
; bdr_kill. Erase one entry. Call. dirent staged. Return. Carry set.
; Clobber. AF, BC, DE, HL.
bdr_kill:

        ld a, (dirent+11)
        and 0x18
        ret nz
        call lck_other
        ret nc
        call lck_drop
        ld hl, clus
        call ent_clus
        call free_chain
        ret nc
        ld a, 0xE5
        ld (dirent), a
        jp dir_store

; bdr_ren. Function 23. The new name starts at FCB+16.
; A is 0, or 0xFF when either name is refused.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_ren:

        call bdr_dir
        jp nc, bdr_ff
        ld hl, bd_fcb+1
        ld de, name11
        ld bc, 11
        ldir
        call bdr_qmark
        jp c, bdr_ff
        call dir_find
        jp nc, bdr_ff
        ld a, (dirent+11)
        and 0x18
        jp nz, bdr_ff
        ld hl, (dir_i)
        ld (bd_di), hl
        ld hl, bd_fcb+17
        ld de, name11
        ld bc, 11
        ldir
        call bdr_qmark
        jp c, bdr_ff
        call dir_find
        jp c, bdr_ff
        ld hl, (bd_di)
        ld (dir_i), hl
        call dir_load
        jp nc, bdr_ff
        call lck_ren
        ld hl, dirent
        ld de, name11
        ld bc, 11
        ldir
        call dir_store
        jp nc, bdr_ff
        xor a
        jp bdr_out

; Write file_size into the directory entry, the lock, and the FCB.
; The FCB keeps the start cluster from open. Call. name11 and
; file_size set. Return. Carry set when the directory entry is stored.
bdr_commit:

        call lck_size
        call fcb_grow
        call dir_find
        ret nc
        ld hl, dirent+28
        ld de, file_size
        ld b, 4
bcm_cp:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz bcm_cp
        jp dir_store

; Write 128 bytes from bd_rec at bd_off. Extends the chain on a gap.
; rec_store. Store one record. Call. clus is the file start. Return.
; Carry set and file_size at least bd_off+128. Clobber. AF, BC, DE, HL.
rec_store:

        ld a, (vol_csize)
        or a
        ret z
        ld hl, bd_tmp
        ld de, bd_off
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld b, 9
rs_sec:

        ld hl, bd_tmp
        call u32_shr1
        djnz rs_sec
        ld a, (vol_csize)
        ld b, 0
rs_log:

        srl a
        jr z, rs_logd
        inc b
        jr rs_log
rs_logd:

        ld a, b
        or a
        jr z, rs_rem0
        ld a, 1
        ld c, b
rs_one:

        add a, a
        dec c
        jr nz, rs_one
        dec a
        ld c, a
        ld a, (bd_tmp)
        and c
        ld (bd_sector), a
        ld c, b
rs_div:

        ld hl, bd_tmp
        call u32_shr1
        dec c
        jr nz, rs_div
        jr rs_cnt
rs_rem0:

        xor a
        ld (bd_sector), a
rs_cnt:

        ld a, (bd_tmp+2)
        or a
        ret nz
        ld a, (bd_tmp+3)
        or a
        ret nz
rs_walk:

        ld hl, (bd_tmp)
        ld a, h
        or l
        jr z, rs_here
        dec hl
        ld (bd_tmp), hl
        call fat_get
        ret nc
        call fat_cont
        jr nc, rs_grow
        ld hl, clus
        ld de, fatent
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        jr rs_walk
rs_grow:

        call rs_ext
        ret nc
        jr rs_walk
rs_here:

        call clus_ge2m
        ret nc
        call clus_lba
        ret nc
        ld a, (bd_sector)
        or a
        jr z, rs_got
        ld b, a
rs_add:

        ld hl, lba
        call u32_inc
        djnz rs_add
rs_got:

        call sd_read
        ret nc
        ld a, (bd_off)
        ld l, a
        ld a, (bd_off+1)
        and 1
        ld h, a
        ld de, secbuf
        add hl, de
        ex de, hl
        ld hl, bd_rec
        ld bc, 128
        call dma_bytes
        call sd_write
        ret nc
        ld hl, bd_tmp
        ld de, bd_off
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_tmp
        ld de, const127
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, bd_tmp
        call u32_inc
        ld hl, file_size
        ld de, bd_tmp
        call u32_cmp
        jr nc, rs_ok
        ld hl, file_size
        ld de, bd_tmp
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
rs_ok:

        scf
        ret

; Link a new cluster onto clus. clus returns as that new cluster.
; rs_ext. Extend the chain. Call. clus is the last cluster. Return.
; Carry set with clus on the new cluster.
rs_ext:

        ld hl, file_clus
        ld de, clus
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        call alloc_clus
        ret nc
        ld hl, fatent
        ld de, clus
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, clus
        ld de, file_clus
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        call fat_put
        ret nc
        ld hl, clus
        ld de, fatent
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        scf
        ret

; C when no other bank holds the dirent name on this drive.
; lck_other. Foreign lock. Call. dirent staged. Return. Carry clear
; when another bank holds the name.
lck_other:

        ld c, 0
lo_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, lo_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr z, lo_nx
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, lo_nx
        inc hl
        push bc
        ld de, dirent
        ld b, 11
lo_nm:

        ld a, (de)
        cp (hl)
        jr nz, lo_no
        inc hl
        inc de
        djnz lo_nm
        pop bc
        or a
        ret
lo_no:

        pop bc
lo_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, lo_lp
        scf
        ret

; Drop this bank's lock on the dirent name.
; lck_drop. Drop own lock. Call. dirent staged. Return. Lock clear.
lck_drop:

        ld c, 0
ldp_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, ldp_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, ldp_nx
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, ldp_nx
        inc hl
        push bc
        push hl
        ld de, dirent
        ld b, 11
ldp_nm:

        ld a, (de)
        cp (hl)
        jr nz, ldp_no
        inc hl
        inc de
        djnz ldp_nm
        pop hl
        pop bc
        call lck_at
        ld (hl), 0
        ret
ldp_no:

        pop hl
        pop bc
ldp_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, ldp_lp
        ret

; Store file_size into this bank's lock for name11.
; lck_size. Lock size. Call. name11 and file_size set. Return. Stored.
lck_size:

        ld c, 0
lsz_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, lsz_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, lsz_nx
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, lsz_nx
        inc hl
        push bc
        ld de, name11
        ld b, 11
lsz_nm:

        ld a, (de)
        cp (hl)
        jr nz, lsz_no
        inc hl
        inc de
        djnz lsz_nm
        pop bc
        ld de, 4
        add hl, de
        ld de, file_size
        ld b, 4
lsz_wr:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz lsz_wr
        scf
        ret
lsz_no:

        pop bc
lsz_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, lsz_lp
        or a
        ret

; Rename this bank's lock from the dirent name to name11.
; lck_ren. Lock rename. Call. dirent is the old name. Return. Renamed.
lck_ren:

        ld c, 0
lrn_lp:

        call lck_at
        ld a, (hl)
        or a
        jr z, lrn_nx
        inc hl
        ld a, (cpm_bank)
        cp (hl)
        jr nz, lrn_nx
        inc hl
        ld a, (bd_res)
        cp (hl)
        jr nz, lrn_nx
        inc hl
        push bc
        push hl
        ld de, dirent
        ld b, 11
lrn_nm:

        ld a, (de)
        cp (hl)
        jr nz, lrn_no
        inc hl
        inc de
        djnz lrn_nm
        pop hl
        ld de, name11
        ld b, 11
lrn_wr:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz lrn_wr
        pop bc
        ret
lrn_no:

        pop hl
        pop bc
lrn_nx:

        inc c
        ld a, c
        cp LCK_N
        jr c, lrn_lp
        ret

; Requested extent. (S2 & 0x3F) * 32 + (EX & 0x1F).
; Call. FCB staged. Return. HL is the index.
bdr_req:

        ld a, (bd_fcb+14)
        and 0x3F
        ld h, a
        ld l, 32
        mlt hl
        ld a, (bd_fcb+12)
        and 0x1F
        ld e, a
        ld d, 0
        add hl, de
        ret

; Records in bd_tmp. ceil(size/128), and at most 65536.
; Call. dirent staged. Return. bd_tmp set. Clobber. AF, BC, DE, HL.
bdr_recs:

        ld hl, bd_tmp
        ld de, dirent+28
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_tmp
        ld de, const127
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld b, 7
brc_r:

        ld hl, bd_tmp
        call u32_shr1
        djnz brc_r
        ld a, (bd_tmp+3)
        or a
        jr nz, brc_cap
        ld a, (bd_tmp+2)
        cp 1
        jr c, brc_ok
        jr nz, brc_cap
        ld a, (bd_tmp)
        or a
        jr nz, brc_cap
        ld a, (bd_tmp+1)
        or a
        jr z, brc_ok
brc_cap:

        xor a
        ld (bd_tmp), a
        ld (bd_tmp+1), a
        ld (bd_tmp+3), a
        ld a, 1
        ld (bd_tmp+2), a
brc_ok:

        ret

; C when extent HL exists. Index 0 always exists.
; bd_skip becomes the byte threshold, index * 128.
; Call. bd_tmp holds the record count. Return. Carry set to emit.
bdr_fit:

        ld a, h
        or l
        jr z, bft_0
        push hl
        ld hl, bd_skip
        call u32_zero
        pop hl
        ld (bd_skip), hl
        ld b, 7
bft_sh:

        ld hl, bd_skip
        call u32_shl1
        djnz bft_sh
        ld hl, bd_skip
        ld de, bd_tmp
        jp u32_cmp
bft_0:

        ld hl, bd_skip
        call u32_zero
        scf
        ret

; One directory extent in bd_rec. HL is the extent index.
; Call. dirent staged. Return. Carry set when the extent exists.
; bd_bpc keeps the index. Clobber. AF, BC, DE, HL.
bdr_one:

        ld (bd_bpc), hl
        call bdr_recs
        ld hl, (bd_bpc)
        call bdr_fit
        ret nc
        ld hl, bd_rec
        ld b, 128
        xor a
bo_z:

        ld (hl), a
        inc hl
        djnz bo_z
        ld a, (bd_usr_c)
        ld (bd_rec), a
        ld hl, dirent
        ld de, bd_rec+1
        ld bc, 11
        ldir
        ld hl, bd_rec+1
        ld b, 11
bo_nm:

        ld a, (hl)
        and 0x7F
        ld (hl), a
        inc hl
        djnz bo_nm
        ld hl, bd_off
        ld de, bd_tmp
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_off
        ld de, bd_skip
        call u32_sub
        ld a, (bd_off+1)
        or a
        jr nz, bo_128
        ld a, (bd_off+2)
        or a
        jr nz, bo_128
        ld a, (bd_off+3)
        or a
        jr nz, bo_128
        ld a, (bd_off)
        cp 128
        jr c, bo_rc
bo_128:

        ld a, 128
bo_rc:

        ld (bd_rec+15), a
        ld hl, (bd_bpc)
        ld a, l
        and 0x1F
        ld (bd_rec+12), a
        ld b, 5
bo_s2:

        srl h
        rr l
        djnz bo_s2
        ld a, l
        ld (bd_rec+14), a
        ld a, (bd_rec+15)
        or a
        jr z, bo_yes
        add a, 15
        srl a
        srl a
        srl a
        srl a
        ld b, a
        ld hl, (bd_bpc)
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, bd_rec+16
bo_al:

        ld a, l
        ld (de), a
        inc de
        ld a, h
        ld (de), a
        inc de
        inc hl
        djnz bo_al
bo_yes:

        scf
        ret

; Seal bytes 16 to 23. Byte 30 is 0xC5. Byte 31 is their XOR.
fcb_seal:

        ld hl, bd_fcb+16
        xor a
        ld b, 8
fsl_x:

        xor (hl)
        inc hl
        djnz fsl_x
        ld (bd_fcb+31), a
        ld a, 0xC5
        ld (bd_fcb+30), a
        ret

; Store the directory cluster and size, then seal the FCB.
; Call. dirent staged. Return. Sealed. Clobber. AF, BC, DE, HL.
fcb_arm:

        ld hl, bd_fcb+16
        call ent_clus
        ld de, dirent+28
        ld b, 4
fa_s:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz fa_s
        jr fcb_seal

; Refresh the FCB from clus and file_size.
; Call. Both set. Return. Sealed. Clobber. AF, BC, DE, HL.
fcb_store:

        ld hl, bd_fcb+16
        ld de, clus
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_fcb+20
        ld de, file_size
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        jr fcb_seal

; Keep the start cluster. Store file_size and seal again.
; Call. file_size set. Return. Sealed. Clobber. AF, BC, DE, HL.
fcb_grow:

        ld hl, bd_fcb+20
        ld de, file_size
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        jr fcb_seal

; C when byte 30 is 0xC5 and byte 31 matches the XOR.
; Call. FCB staged. Return. Carry set when the chain is valid.
fcb_ok:

        ld a, (bd_fcb+30)
        cp 0xC5
        jr nz, fo_no
        ld hl, bd_fcb+16
        xor a
        ld b, 8
fo_x:

        xor (hl)
        inc hl
        djnz fo_x
        ld hl, bd_fcb+31
        cp (hl)
        jr nz, fo_no
        scf
        ret
fo_no:

        or a
        ret

; Load clus and file_size from a sealed FCB.
; Call. FCB staged. Return. Carry set when the seal matches.
fcb_take:

        call fcb_ok
        ret nc
        ld hl, clus
        ld de, bd_fcb+16
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, file_size
        ld de, bd_fcb+20
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        scf
        ret

; bdr_alv. Function 27. Allocation vector of the current drive.
; A clear bit is a free 2 KB block. At most 4096 blocks.
; Used bits start at block 0. An absent drive is fully used.
; The vector is copied into the guest image.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_alv:

        ld a, (bd_drv_c)
        cp 16
        jp nc, ba_none
        call dvp_slot
        call clus_ge2
        jp nc, ba_none
        ex de, hl
        ld hl, dir_clus
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        call fat_free
        ld a, (ls_fok)
        or a
        jp z, ba_none
        ld a, (vol_csize)
        or a
        jp z, ba_none
        ld hl, bd_tmp
        ld de, ls_free
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (vol_csize)
        ld b, a
ba_shl:

        srl b
        jr z, ba_div
        ld a, (bd_tmp+3)
        and 0x80
        jr nz, ba_cap
        ld hl, bd_tmp
        call u32_shl1
        jr ba_shl
ba_div:

        ld hl, bd_tmp
        call u32_shr1
        ld hl, bd_tmp
        call u32_shr1
        ld a, (bd_tmp+3)
        or a
        jr nz, ba_cap
        ld a, (bd_tmp+2)
        or a
        jr nz, ba_cap
        ld a, (bd_tmp+1)
        cp 0x11
        jr nc, ba_cap
        cp 0x10
        jr c, ba_walk
        ld a, (bd_tmp)
        or a
        jr z, ba_walk
ba_cap:

        ld hl, 0x1000
        ld (bd_tmp), hl
        xor a
        ld (bd_tmp+2), a
        ld (bd_tmp+3), a
ba_walk:

        ld hl, bd_skip
        call u32_zero
        ld hl, 0
        ld (dir_i), hl
ba_lp:

        call dir_load
        jp nc, ba_mix
        ld a, (dirent)
        or a
        jp z, ba_mix
        cp 0xE5
        jp z, ba_nx
        cp '.'
        jp z, ba_nx
        ld a, (dirent+11)
        and 0x18
        jp nz, ba_nx
        ld hl, bd_off
        ld de, dirent+28
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, bd_off
        ld de, const2047
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        jr c, ba_full
        ld b, 11
ba_sz:

        ld hl, bd_off
        call u32_shr1
        djnz ba_sz
        ld hl, bd_skip
        ld de, bd_off
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        jr c, ba_full
        ld a, (bd_skip+3)
        or a
        jr nz, ba_full
        ld a, (bd_skip+2)
        or a
        jr nz, ba_full
        ld a, (bd_skip+1)
        cp 0x11
        jr nc, ba_full
        cp 0x10
        jr c, ba_nx
        ld a, (bd_skip)
        or a
        jr nz, ba_full
ba_nx:

        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        jp ba_lp
ba_full:

        ld hl, 0x1000
        ld (bd_skip), hl
        xor a
        ld (bd_skip+2), a
        ld (bd_skip+3), a
ba_mix:

        ld a, (bd_skip+3)
        or a
        jr nz, ba_none
        ld a, (bd_skip+2)
        or a
        jr nz, ba_none
        ld a, (bd_skip+1)
        cp 0x10
        jr nc, ba_none
        ld hl, 0x1000
        ld de, (bd_skip)
        or a
        sbc hl, de
        ld a, (bd_tmp+2)
        or a
        jr nz, ba_bits
        ld a, (bd_tmp+3)
        or a
        jr nz, ba_bits
        ld de, (bd_tmp)
        push hl
        or a
        sbc hl, de
        pop hl
        jr c, ba_bits
        ld hl, de
        jr ba_bits
ba_none:

        ld hl, 0
ba_bits:

        push hl
        ld hl, secbuf
        ld de, secbuf+1
        ld bc, 511
        ld (hl), 0
        ldir
        pop hl
        ld a, h
        cp 0x10
        jp nc, ba_copy
        ld a, h
        or l
        jr nz, ba_some
        ld hl, secbuf
        ld de, secbuf+1
        ld bc, 511
        ld (hl), 0xFF
        ldir
        jp ba_copy
ba_some:

        ld de, hl
        ld hl, 0x1000
        or a
        sbc hl, de
        ld bc, hl
        ld a, c
        and 7
        ld e, a
        srl b
        rr c
        srl b
        rr c
        srl b
        rr c
        ld hl, secbuf
        ld a, b
        or c
        jr z, ba_rem
        ld a, 0xFF
ba_ff:

        ld (hl), a
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, ba_ff
ba_rem:

        ld a, e
        or a
        jr z, ba_copy
        ld b, a
        xor a
ba_rb:

        scf
        rra
        djnz ba_rb
        ld (hl), a
ba_copy:

        ld hl, 512
        ld (copy_n), hl
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld hl, bios_alv
        ld de, secbuf
        ld a, (cpm_bbr)
        or a
        jr nz, ba_bbr
        ld a, 0x80
ba_bbr:

        ld c, a
        call copy_to_bank
        ld hl, bios_alv
        jp bdr_ptr

; bdr_dpb. Function 31. One disk parameter block for every letter.
; Call. bd_fn and the staged arguments are set.
; Clobber. AF, BC, DE, HL.
bdr_dpb:

        ld hl, bios_dpb
; bdr_ptr. Pointer result. H and L both return. A returns L.
bdr_ptr:

        ld a, h
        ld (bd_ret_h), a
        ld a, l
        ld (bd_ret), a
        jp bdr_led

const2047:     defb 0xFF, 7, 0, 0
