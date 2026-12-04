; Root-directory files on the FAT32 volume just formatted.
; Names are 8.3. The chain walk stops after 65535 clusters.

; DE = token. C packs name11.
name_pack:
        ld hl, name11
        ld b, 11
        ld a, 0x20
np_sp:
        ld (hl), a
        inc hl
        djnz np_sp
        ld hl, name11
        ld b, 0
np_n:
        ld a, (de)
        or a
        jr z, np_end
        cp ' '
        jr z, np_end
        cp '.'
        jr z, np_dot
        call name_char
        ret nc
        inc b
        ld (hl), a
        inc hl
        inc de
        ld a, b
        cp 9
        jr c, np_n
        or a
        ret
np_dot:
        inc de
        ld hl, name11+8
        ld b, 0
np_e:
        ld a, (de)
        or a
        jr z, np_end
        cp ' '
        jr z, np_end
        cp '.'
        jr z, np_bad
        call name_char
        ret nc
        inc b
        ld (hl), a
        inc hl
        inc de
        ld a, b
        cp 4
        jr c, np_e
np_bad:
        or a
        ret
np_end:
        ld a, (name11)
        cp 0x20
        jr z, np_bad
        scf
        ret

; A in. C and A uppercased if it is a file-name character.
name_char:
        cp 'a'
        jr c, nc_d
        cp 'z'+1
        jr nc, nc_d
        sub 0x20
nc_d:
        cp 'A'
        jr c, nc_9
        cp 'Z'+1
        jr c, nc_ok
nc_9:
        cp '0'
        ret c
        cp '9'+1
        ccf
        ret nc
nc_ok:
        scf
        ret

; C if name11 is in the root. dir_i is the entry index.
dir_find:
        ld hl, 0
        ld (dir_i), hl
df_lp:
        call dir_load
        ret nc
        ld a, (dirent)
        or a
        jr z, df_no
        cp 0xE5
        jr z, df_next
        ld hl, dirent
        ld de, name11
        ld b, 11
df_c:
        ld a, (de)
        cp (hl)
        jr nz, df_next
        inc hl
        inc de
        djnz df_c
        scf
        ret
df_next:
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, (vol_csize)
        ld e, a
        ld d, 0
        ; entries = csize * 16
        ld b, 4
df_sh:
        sla e
        rl d
        djnz df_sh
        or a
        sbc hl, de
        jr c, df_lp
df_no:
        or a
        ret

; Read the dir_i entry into dirent.
dir_load:
        call dir_lba
        ret nc
        call sd_read
        ret nc
        ld hl, (dir_i)
        ld a, l
        and 0x0F
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, secbuf
        add hl, de
        ld de, dirent
        ld bc, 32
        ldir
        scf
        ret

dir_store:
        call dir_lba
        ret nc
        call sd_read
        ret nc
        ld hl, (dir_i)
        ld a, l
        and 0x0F
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, secbuf
        add hl, de
        ex de, hl
        ld hl, dirent
        ld bc, 32
        ldir
        call sd_write
        ret

; lba of the sector holding dir_i. C on a legal index.
dir_lba:
        ld hl, (dir_i)
        ld a, (vol_csize)
        ld e, a
        ld d, 0
        ld b, 4
dl_sh:
        sla e
        rl d
        djnz dl_sh
        or a
        sbc hl, de
        ret nc
        add hl, de
        ld a, l
        srl h
        rr l
        srl h
        rr l
        srl h
        rr l
        srl h
        rr l
        ld a, l
        ld hl, lba
        ld de, database
        call u32_copy
        ld e, a
        ld d, 0
        ld hl, lba
        ld (work), de
        xor a
        ld (work+2), a
        ld (work+3), a
        ld de, work
        call u32_add
        scf
        ret

; clus to lba.
clus_lba:
        ld hl, work
        ld de, clus
        call u32_copy
        ld hl, work
        ld de, const2
        call u32_sub
        ret c
        ld a, (vol_csize)
cl_sh:
        srl a
        jr z, cl_add
        ld hl, work
        call u32_shl1
        jr cl_sh
cl_add:
        ld hl, lba
        ld de, database
        call u32_copy
        ld hl, lba
        ld de, work
        call u32_add
        scf
        ret

; fatent <- FAT[clus]. C on a read.
fat_get:
        call fat_point
        ret nc
        call sd_read
        ret nc
        ld hl, (fat_off)
        ld de, secbuf
        add hl, de
        ld de, fatent
        ld b, 4
fg_c:
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz fg_c
        scf
        ret

; FAT[clus] <- fatent, both copies.
fat_put:
        call fat_point
        ret nc
        call sd_read
        ret nc
        ld hl, (fat_off)
        ld de, secbuf
        add hl, de
        ld de, fatent
        ld b, 4
fp_c:
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz fp_c
        call sd_write
        ret nc
        ld hl, lba
        ld de, fatsz
        call u32_add
        jp sd_write

; lba and fat_off for clus.
fat_point:
        ld hl, work
        ld de, clus
        call u32_copy
        ld hl, work
        call u32_shl1
        ld hl, work
        call u32_shl1
        ld a, (work)
        ld (fat_off), a
        ld a, (work+1)
        and 0x01
        ld (fat_off+1), a
        ld b, 9
fp_sh:
        ld hl, work
        call u32_shr1
        djnz fp_sh
        ld hl, lba
        ld de, const32
        call u32_copy
        ld hl, lba
        ld de, work
        call u32_add
        scf
        ret

; C and clus = a free cluster, marked EOC.
alloc_clus:
        ld hl, clus
        ld de, clus_next
        call u32_copy
        ld hl, 0
        ld (step_n), hl
ac_lp:
        ld hl, (step_n)
        inc hl
        ld (step_n), hl
        ld a, h
        or l
        jr z, ac_no
        call fat_get
        jr nc, ac_no
        ld hl, fatent
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, ac_take
        ld hl, clus
        call u32_inc
        jr ac_lp
ac_take:
        ld hl, fatent
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0x0F
        call fat_put
        jr nc, ac_no
        ld hl, clus_next
        ld de, clus
        call u32_copy
        ld hl, clus_next
        call u32_inc
        scf
        ret
ac_no:
        or a
        ret

; Free the chain at clus. Stop on a cluster below 2 or an end mark.
free_chain:
        ld hl, 0
        ld (step_n), hl
fc_lp:
        ld hl, (step_n)
        inc hl
        ld (step_n), hl
        ld a, h
        or l
        ret z
        ld a, (clus+3)
        or a
        jr nz, fc_go
        ld a, (clus+2)
        or a
        jr nz, fc_go
        ld a, (clus+1)
        or a
        jr nz, fc_go
        ld a, (clus)
        cp 2
        ret c
fc_go:
        call fat_get
        ret nc
        ld hl, fatent
        ld de, work
        call u32_copy
        ld hl, fatent
        call u32_zero
        call fat_put
        ret nc
        ld a, (work+3)
        and 0xF0
        jr nz, fc_end
        ld a, (work+3)
        cp 0x0F
        jr nz, fc_low
        ld a, (work+2)
        cp 0xFF
        jr nz, fc_low
        ld a, (work+1)
        cp 0xFF
        jr nz, fc_low
        ld a, (work)
        cp 0xF8
        jr nc, fc_end
fc_low:
        ld a, (work+3)
        or a
        jr nz, fc_more
        ld a, (work+2)
        or a
        jr nz, fc_more
        ld a, (work+1)
        or a
        jr nz, fc_more
        ld a, (work)
        cp 2
        jr c, fc_end
fc_more:
        ld hl, clus
        ld de, work
        call u32_copy
        jr fc_lp
fc_end:
        scf
        ret

; Create or replace name11. C leaves file_putc ready.
file_begin:
        ld a, (vol_ok)
        or a
        ret z
        call dir_find
        jr nc, fb_new
        ld hl, dirent+26
        ld a, (hl)
        ld (clus), a
        inc hl
        ld a, (hl)
        ld (clus+1), a
        ld a, (dirent+20)
        ld (clus+2), a
        ld a, (dirent+21)
        ld (clus+3), a
        ld a, (clus)
        cp 2
        jr c, fb_slot
        call free_chain
        jp nc, fb_x
        jr fb_slot
fb_new:
        ld hl, 0
        ld (dir_i), hl
fb_scan:
        call dir_load
        jp nc, fb_x
        ld a, (dirent)
        or a
        jr z, fb_slot
        cp 0xE5
        jr z, fb_slot
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        jr fb_scan
fb_slot:
        ld hl, clus_next
        ld a, (hl)
        or a
        jr nz, fb_al
        inc hl
        or (hl)
        jr nz, fb_al
        ld (hl), 0
        dec hl
        ld (hl), 3
fb_al:
        call alloc_clus
        jp nc, fb_x
        ld hl, dirent
        ld de, name11
        ld b, 11
fb_nm:
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz fb_nm
        ld (hl), 0x20
        inc hl
        xor a
        ld b, 8
fb_z:
        ld (hl), a
        inc hl
        djnz fb_z
        ld a, (clus+2)
        ld (dirent+20), a
        ld a, (clus+3)
        ld (dirent+21), a
        ld a, (clus)
        ld (dirent+26), a
        ld a, (clus+1)
        ld (dirent+27), a
        xor a
        ld (dirent+28), a
        ld (dirent+29), a
        ld (dirent+30), a
        ld (dirent+31), a
        call dir_store
        jp nc, fb_x
        ld hl, file_clus
        ld de, clus
        call u32_copy
        call clus_lba
        jp nc, fb_x
        xor a
        ld (file_sec), a
        ld hl, 0
        ld (file_pos), hl
        ld hl, file_size
        call u32_zero
        call sec_zero
        scf
        ret
fb_x:
        or a
        ret

; A = next file byte. NC if the card refuses.
file_putc:
        push af
        ld hl, (file_pos)
        ld a, h
        cp 2
        jr c, fp_fit
        pop af
        or a
        ret
fp_fit:
        ld de, secbuf
        add hl, de
        pop af
        ld (hl), a
        ld hl, (file_pos)
        inc hl
        ld (file_pos), hl
        ld hl, file_size
        call u32_inc
        ld hl, (file_pos)
        ld a, h
        cp 2
        ret c
        ld a, l
        or a
        ret nz
        call file_advance
        ret

; Write the full sector and step to the next one.
file_advance:
        call sd_write
        ret nc
        ld hl, 0
        ld (file_pos), hl
        call sec_zero
        ld a, (file_sec)
        inc a
        ld (file_sec), a
        ld hl, vol_csize
        cp (hl)
        jr z, fa_new
        ld hl, lba
        call u32_inc
        scf
        ret
fa_new:
        ld hl, clus
        ld de, file_clus
        call u32_copy
        call alloc_clus
        ret nc
        ld hl, fatent
        ld de, clus
        call u32_copy
        ld hl, clus
        ld de, file_clus
        call u32_copy
        call fat_put
        ret nc
        ld hl, file_clus
        ld de, fatent
        call u32_copy
        ld hl, fatent
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0x0F
        ld hl, clus
        ld de, file_clus
        call u32_copy
        call fat_put
        ret nc
        xor a
        ld (file_sec), a
        jp clus_lba

; Flush a short sector and write the size back.
file_end:
        ld hl, (file_pos)
        ld a, h
        or l
        jr z, fe_dir
        call sd_write
        ret nc
fe_dir:
        call dir_load
        ret nc
        ld hl, file_size
        ld de, dirent+28
        ld b, 4
fe_s:
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz fe_s
        call dir_store
        ret

; Read the open name into bank BBR C at HL, stopping at 0xF000.
; file_size ends as the count copied.
file_load:
        ld a, c
        ld (load_bbr), a
        ld (load_at), hl
        call dir_find
        ret nc
        ld hl, dirent+28
        ld de, file_size
        ld b, 4
fl_sz:
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz fl_sz
        ld a, (dirent+26)
        ld (clus), a
        ld a, (dirent+27)
        ld (clus+1), a
        ld a, (dirent+20)
        ld (clus+2), a
        ld a, (dirent+21)
        ld (clus+3), a
        ld hl, 0
        ld (copied), hl
        ld hl, (copied+0)
fl_sec:
        ld hl, file_size
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, fl_ok
        call clus_lba
        ret nc
        ld a, (vol_csize)
        ld (sec_left), a
fl_one:
        call sd_read
        ret nc
        call load_slice
        ret nc
        ld hl, file_size
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, fl_ok
        ld hl, load_at
        ld a, (hl)
        inc hl
        and 0xF0
        cp 0xF0
        jr z, fl_ok
        ld a, (sec_left)
        dec a
        ld (sec_left), a
        jr z, fl_next
        ld hl, lba
        call u32_inc
        jr fl_one
fl_next:
        call fat_get
        ret nc
        ld a, (fatent+3)
        and 0xF0
        jr nz, fl_ok
        ld a, (fatent+3)
        cp 0x0F
        jr nz, fl_use
        ld a, (fatent+2)
        cp 0xFF
        jr nz, fl_use
        ld a, (fatent+1)
        cp 0xFF
        jr nz, fl_use
        ld a, (fatent)
        cp 0xF8
        jr nc, fl_ok
fl_use:
        ld a, (fatent)
        cp 2
        jr c, fl_ok
        ld hl, clus
        ld de, fatent
        call u32_copy
        jr fl_sec
fl_ok:
        ld hl, (copied)
        ld (file_size), hl
        xor a
        ld (file_size+2), a
        ld (file_size+3), a
        scf
        ret

; Copy min(remaining, 512, room) from secbuf to the bank.
load_slice:
        ld hl, file_size
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jp z, ls_none
        ld hl, (load_at)
        ld a, h
        cp 0xF0
        jp nc, ls_none
        ld de, 0xF000
        or a
        sbc hl, de
        ; room is -HL if load_at < F000. Recompute.
        ld hl, (load_at)
        ld de, 0xF000
        ex de, hl
        or a
        sbc hl, de
        ld (room), hl
        ld hl, (file_size)
        ld a, (file_size+2)
        ld c, a
        ld a, (file_size+3)
        or c
        jr nz, ls_cap
        ld de, (room)
        or a
        sbc hl, de
        jr c, ls_use_sz
        ld hl, (room)
        jr ls_cap2
ls_use_sz:
        ld hl, (file_size)
ls_cap2:
        ld de, 512
        or a
        sbc hl, de
        jr c, ls_n
        ld hl, 512
        jr ls_go
ls_n:
        add hl, de
ls_go:
        ld a, h
        or l
        jp z, ls_none
        ld (copy_n), hl
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        push hl
        ld hl, (load_at)
        ld de, secbuf
        ld a, (load_bbr)
        ld c, a
        call copy_to_bank
        pop bc
        ld hl, (load_at)
        add hl, bc
        ld (load_at), hl
        ld hl, (copied)
        add hl, bc
        ld (copied), hl
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld hl, file_size
        ld de, copy_n
        call u32_sub
        scf
        ret
ls_cap:
        ld hl, 512
        ld de, (room)
        or a
        sbc hl, de
        jr c, ls_capr
        ld hl, (room)
        jr ls_go
ls_capr:
        ld hl, 512
        jr ls_go
ls_none:
        scf
        ret
