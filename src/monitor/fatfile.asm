; src/monitor/fatfile.asm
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
; Root-directory files on the FAT32 volume just formatted.
; Names are 8.3. The chain walk stops after 65535 clusters.

; DE = token. C packs name11.
; name_pack. Pack a user name into 11 FAT bytes. Uppercases, pads with
; spaces, splits at the dot. Call. HL names the text. Return. 11 bytes
; staged, carry set on a legal name. Clobber. AF, BC, HL.
name_pack:

        ld hl, name11
        ld b, 11
        ld a, 0x20
; np_sp. Name space skip. Past blanks to the stem.
np_sp:

        ld (hl), a
        inc hl
        djnz np_sp
        ld hl, name11
        ld b, 0
; np_n. Stem copy. Uppercases to 8 bytes.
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
; np_dot. Dot split. Moves to the extension.
np_dot:

        inc de
        ld hl, name11+8
        ld b, 0
; np_e. Extension copy. Uppercases to 3 bytes.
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
; np_bad. Bad name. Illegal character; returns clear.
np_bad:

        or a
        ret
; np_end. Name done. Pads and returns set.
np_end:

        ld a, (name11)
        cp 0x20
        jr z, np_bad
        scf
        ret

; A in. C and A uppercased if it is a file-name character.
; name_char. One name byte. Uppercases a-z, passes the legal set.
; Call. A holds the byte. Return. A uppercased or carry clear.
name_char:

        cp 'a'
        jr c, nc_d
        cp 'z'+1
        jr nc, nc_d
        sub 0x20
; nc_d. Digit path. 0-9 pass through.
nc_d:

        cp 'A'
        jr c, nc_9
        cp 'Z'+1
        jr c, nc_ok
; nc_9. Alphanumeric tail. A-Z pass; lowercase was folded above.
nc_9:

        cp '0'
        ret c
        cp '9'+1
        ccf
        ret nc
; nc_ok. Legal byte. Returns it uppercased.
nc_ok:

        scf
        ret

; C if name11 is in the root. dir_i is the entry index.
; dir_find. Find a directory entry. Scans the root for the packed name.
; Call. Name packed. Return. Z with the entry staged on match; NZ when
; missing. Clobber. AF, BC, HL.
dir_find:

        ld hl, 0
        ld (dir_i), hl
; df_lp. Entry loop. One 32-byte entry per pass.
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
; df_c. Entry compare. Eleven bytes against the packed name.
df_c:

        ld a, (de)
        cp (hl)
        jr nz, df_next
        inc hl
        inc de
        djnz df_c
        scf
        ret
; df_next. Next cluster of the scan when the directory grows.
df_next:

        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, (vol_csize)
        ld e, a
        ld d, 0
        ; entries = csize * 16
        ld b, 4
; df_sh. Shift into place. Stages the found entry.
df_sh:

        sla e
        rl d
        djnz df_sh
        or a
        sbc hl, de
        jr c, df_lp
; df_no. Not found. Returns NZ.
df_no:

        or a
        ret

; Read the dir_i entry into dirent.
; dir_load. Load a directory sector into secbuf. Call. LBA staged.
; Return. Buffered. Clobber. AF, BC.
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

; dir_store. Store secbuf to a directory sector. Call. LBA staged.
; Return. Stored. Clobber. AF, BC.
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
; dir_lba. Directory LBA. Converts cluster + sector into the LBA.
; Call. Cluster staged. Return. LBA staged. Clobber. AF, DE, HL.
dir_lba:

        ld hl, (dir_i)
        ld a, (vol_csize)
        ld e, a
        ld d, 0
        ld b, 4
; dl_sh. LBA shift. Applies the cluster-to-sector math.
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
; clus_lba. Cluster to LBA. Data start plus cluster offset times csize.
; Call. Cluster staged. Return. LBA staged.
clus_lba:

        ld hl, work
        ld de, clus
        call u32_copy
        ld hl, work
        ld de, const2
        call u32_sub
        ret c
        ld a, (vol_csize)
; cl_sh. Cluster shift. Multiplies by the sectors-per-cluster.
cl_sh:

        srl a
        jr z, cl_add
        ld hl, work
        call u32_shl1
        jr cl_sh
; cl_add. Add the data-region base to the cluster offset.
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
; fat_get. Read a FAT link. Follows one cluster of the chain.
; Call. Cluster staged. Return. HL holds the next link. Clobber. AF, HL.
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
; fg_c. Link fetch. Reads the FAT sector for the link.
fg_c:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz fg_c
        scf
        ret

; FAT[clus] <- fatent, both copies.
; fat_put. Write a FAT link. Stores one link of the chain and mirrors it
; to the second FAT. Call. Cluster and link staged. Return. Stored.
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
; fp_c. Link store. Writes the link into the FAT sector.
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
; fat_point. Point at a FAT entry. Computes the sector and offset of one
; cluster number. Call. Cluster staged. Return. Sector staged.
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
; fp_sh. FAT offset shift. Entry offset inside the sector.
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
; alloc_clus. Allocate a cluster. Scans for a free entry from the hint.
; Call. Hint staged. Return. Carry set with the cluster, or clear when
; full. Clobber. AF, BC, HL.
alloc_clus:

        ld hl, clus
        ld de, clus_next
        call u32_copy
        ld hl, 0
        ld (step_n), hl
; ac_lp. Free scan. One entry per pass.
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
; ac_take. Take the entry. Marks it end-of-chain and stores the hint.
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
; ac_no. None free. Returns clear.
ac_no:

        or a
        ret

; Free the chain at clus. Stop on a cluster below 2 or an end mark.
; free_chain. Free a cluster chain. Walks the links zeroing each.
; Call. Head staged. Return. Freed. Clobber. AF, HL.
free_chain:

        ld hl, 0
        ld (step_n), hl
; fc_lp. Chain step. Follows one link.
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
; fc_go. Link zero. Clears the current entry and advances.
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
; fc_low. Low word. Handles the 16-bit half of the link.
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
; fc_more. More links. Continues until end-of-chain.
fc_more:

        ld hl, clus
        ld de, work
        call u32_copy
        jr fc_lp
; fc_end. Chain done. Returns to the caller.
fc_end:

        scf
        ret

; Create or replace name11. C leaves file_putc ready.
; file_begin. Open or create a file. Finds the entry or allocates one and
; a first cluster. Call. Name packed. Return. Carry set with the entry
; staged. Clobber. AF, BC, DE, HL.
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
; fb_new. New file path. Allocates the entry and cluster.
fb_new:

        ld hl, 0
        ld (dir_i), hl
; fb_scan. Entry scan. Looks for the name first.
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
; fb_slot. Free slot. Remembers the first empty entry.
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
; fb_al. Allocate the entry. Writes a fresh directory slot.
fb_al:

        call alloc_clus
        jp nc, fb_x
        ld hl, dirent
        ld de, name11
        ld b, 11
; fb_nm. Name store. Writes the 11 packed bytes.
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
; fb_z. Zero the entry tail. Clears size and cluster.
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
; fb_x. Create done. Returns the staged entry.
fb_x:

        or a
        ret

; A = next file byte. NC if the card refuses.
; file_putc. Append one byte. Writes through the sector window, advancing
; the cluster on fill. Call. A holds the byte. Return. Stored.
file_putc:

        push af
        ld hl, (file_pos)
        ld a, h
        cp 2
        jr c, fp_fit
        pop af
        or a
        ret
; fp_fit. Window fit. The byte lands in the current sector.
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
; file_advance. Advance to the next cluster. Allocates on fill, updates
; size and the hint. Call. End of cluster. Return. Advanced.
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
; fa_new. New cluster path. Allocates and links one.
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
; file_end. Close the file. Flushes the window and writes the directory
; entry with the final size. Call. File open. Return. Closed.
file_end:

        ld hl, (file_pos)
        ld a, h
        or l
        jr z, fe_dir
        call sd_write
        ret nc
; fe_dir. Entry writeback. Stores the final entry.
fe_dir:

        call dir_load
        ret nc
        ld hl, file_size
        ld de, dirent+28
        ld b, 4
; fe_s. Size writeback. Stores the final byte count.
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
; file_load. Load a whole file. Reads the chain into the bank image.
; Call. Entry staged. Return. Loaded, size in the header. Clobber. AF, HL.
file_load:

        ld a, c
        ld (load_bbr), a
        ld (load_at), hl
        call dir_find
        ret nc
        ld hl, dirent+28
        ld de, file_size
        ld b, 4
; fl_sz. Size check. Fits the file in the bank window.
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
; fl_sec. Sector loop. One sector per pass.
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
; fl_one. One sector in. Reads it to the image.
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
; fl_next. Next cluster. Follows the chain.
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

; Make the name11 drive tree. Creates the named directory in the root
; and A through P subdirectories inside it, one cluster each with dot
; entries. A rerun with the same name is refused. Call. Name packed,
; volume mounted. Return. Carry set with the tree made. Clobber. AF,
; BC, DE, HL.
mk_cpm_tree:

        call dir_find
        jp c, mk_refuse
        ld hl, 0
        ld (dir_i), hl
; mk_pscan. Parent slot scan. First empty root slot wins.
mk_pscan:

        call dir_load
        jp nc, mk_refuse
        ld a, (dirent)
        or a
        jr z, mk_pslot
        cp 0xE5
        jr z, mk_pslot
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        jr mk_pscan
; mk_pslot. Parent slot. Allocates the parent cluster. The allocator
; scans from the clus_next hint, so no hint is staged here.
mk_pslot:

        call alloc_clus
        jp nc, mk_refuse
        ld hl, mk_save
        ld de, clus
        call u32_copy
        ld hl, dirent
        ld de, name11
        ld b, 11
        call mk_namecp
        ld hl, dirent
        call mk_setdir
        call dir_store
        jp nc, mk_refuse
        ld hl, mk_parent
        ld de, clus
        call u32_copy
        ld hl, mk_dotpar
        ld de, const0
        call u32_copy
        call mk_initdir
        jp nc, mk_refuse
        ld hl, mk_clu
        ld de, mk_parent
        call u32_copy
        xor a
        ld (mk_sec), a
        ld a, 2
        ld (mk_slot), a
        ld a, 'A'
        ld (mk_letter), a
; mk_llp. Letter loop. One subdirectory per drive letter.
mk_llp:

        call mk_letter_sub
        jp nc, mk_refuse
        ld a, (mk_letter)
        inc a
        ld (mk_letter), a
        cp 'P'+1
        jp c, mk_llp
        scf
        ret
; mk_refuse. Refused. Returns clear.
mk_refuse:

        or a
        ret

; Make one letter subdirectory inside the parent. Call. mk_letter holds
; the drive letter. Return. Carry set with the letter made.
; Clobber. AF, BC, DE, HL.
mk_letter_sub:

        push hl
        push de
        push bc
        ld hl, mk_name
        ld b, 11
        ld a, 0x20
; mk_nsp. Name space fill. Pads the 11 bytes.
mk_nsp:

        ld (hl), a
        inc hl
        djnz mk_nsp
        ld a, (mk_letter)
        ld (mk_name), a
        call alloc_clus
        jp nc, mk_ls_x
        ld hl, mk_save
        ld de, clus
        call u32_copy
        ld hl, dirent
        ld de, mk_name
        ld b, 11
        call mk_namecp
        ld hl, dirent
        call mk_setdir
        call mk_append
        jp nc, mk_ls_x
        ld hl, mk_dotpar
        ld de, mk_parent
        call u32_copy
        call mk_initdir
        jp nc, mk_ls_x
; mk_ls_x. Letter done. Returns the init result.
mk_ls_x:

        pop bc
        pop de
        pop hl
        ret

; Append one directory entry to the parent chain at the cursor.
; Grows the chain with a fresh zeroed cluster when the cursor runs past
; the end. Call. dirent staged, cursor initialised. Return. Carry set
; with the entry written and the cursor past it. Clobber. AF, BC, DE, HL.
mk_append:

; mk_apld. Sector load. Loads the cursor sector.
mk_apld:

        call mk_secload
        jp nc, mk_ap_x
; mk_apsl. Slot loop. First empty slot at or past the cursor wins.
mk_apsl:

        ld hl, mk_slot
        ld a, (hl)
        cp 16
        jp nc, mk_apfull
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, secbuf
        add hl, de
        ld a, (hl)
        or a
        jr z, mk_aphit
        cp 0xE5
        jr z, mk_aphit
        ld hl, mk_slot
        inc (hl)
        jr mk_apsl
; mk_aphit. Slot hit. Patches the entry and advances the cursor.
mk_aphit:

        ex de, hl
        ld hl, dirent
        ld bc, 32
        ldir
        call sd_write
        jp nc, mk_ap_x
        ld hl, mk_slot
        inc (hl)
        scf
; mk_ap_x. Append done. Returns the write.
mk_ap_x:

        ret
; mk_apfull. Sector full. Steps to the next sector or cluster.
mk_apfull:

        xor a
        ld (mk_slot), a
        ld a, (mk_sec)
        inc a
        ld (mk_sec), a
        ld hl, vol_csize
        cp (hl)
        jp c, mk_apld
        xor a
        ld (mk_sec), a
        call mk_apnext
        jp nc, mk_ap_x
        jp mk_apld
; mk_apnext. Next cluster. Follows the chain, growing it with a fresh
; zeroed cluster on end-of-chain. Call. Cursor at end. Return. Carry
; set with mk_clu advanced. Clobber. AF, BC, DE, HL.
mk_apnext:

        ld hl, clus
        ld de, mk_clu
        call u32_copy
        call fat_get
        jp nc, mk_ap_x
; End of chain is the standard 0x0FFFFFF8-0x0FFFFFFF range, the same
; test free_chain uses. alloc_clus emits 0x0FFFFFFF; a card formatted
; elsewhere may end at 0x0FFFFFF8.
        ld a, (fatent+3)
        and 0xF0
        jr nz, mk_aphave
        ld a, (fatent+3)
        cp 0x0F
        jr nz, mk_aphave
        ld a, (fatent+2)
        cp 0xFF
        jr nz, mk_aphave
        ld a, (fatent+1)
        cp 0xFF
        jr nz, mk_aphave
        ld a, (fatent)
        cp 0xF8
        jr c, mk_aphave
        call alloc_clus
        jp nc, mk_ap_x
        ld hl, fatent
        ld de, clus
        call u32_copy
        ld hl, clus
        ld de, mk_clu
        call u32_copy
        call fat_put
        jp nc, mk_ap_x
        ld hl, mk_clu
        ld de, fatent
        call u32_copy
        ld hl, clus
        ld de, fatent
        call u32_copy
        jp mk_apzero
; mk_aphave. Chain continues. Advances into it.
mk_aphave:

        ld hl, mk_clu
        ld de, fatent
        call u32_copy
        jp mk_apld
; mk_apzero. Zero the new cluster, then take it.
mk_apzero:

        call clus_lba
        jp nc, mk_ap_x
        ld a, (vol_csize)
        ld b, a
; mk_apzlp. Zero loop. One zeroed sector per pass.
mk_apzlp:

        push bc
        call sec_zero
        call sd_write
        pop bc
        ret nc
        ld hl, lba
        call u32_inc
        djnz mk_apzlp
        scf
        ret

; Load the cursor sector. Call. mk_clu and mk_sec staged. Return.
; secbuf holds the sector. Clobber. AF, BC, DE, HL.
mk_secload:

        ld hl, clus
        ld de, mk_clu
        call u32_copy
        call clus_lba
        ret nc
        ld a, (mk_sec)
        or a
        jr z, mk_sl_rd
        ld b, a
        ld hl, lba
; mk_sl_adv. Sector advance. Steps to the cursor sector.
mk_sl_adv:

        call u32_inc
        djnz mk_sl_adv
; mk_sl_rd. Sector read. Reads the cursor sector.
mk_sl_rd:

        call sd_read
        ret

; Initialise the saved letter cluster: zero its sectors, then write
; the dot entries with the mk_dotpar parent. Call. mk_save holds the
; new cluster. Return. Initialised. Clobber. AF, BC, DE, HL.
mk_initdir:

        ld hl, clus
        ld de, mk_save
        call u32_copy
        call clus_lba
        ret nc
        ld a, (vol_csize)
        ld b, a
; mk_zlp. Sector zero loop. One zeroed sector per pass.
mk_zlp:

        push bc
        call sec_zero
        call sd_write
        pop bc
        ret nc
        ld hl, lba
        call u32_inc
        djnz mk_zlp
        call clus_lba
        ret nc
        call sd_read
        ret nc
        ld hl, mk_dc
        ld de, clus
        call u32_copy
        ld hl, secbuf
        ld a, '.'
        call mk_dot
        ld hl, mk_dc
        ld de, mk_dotpar
        call u32_copy
        ld hl, secbuf+32
        ld a, '.'
        call mk_dot
        ld hl, secbuf+33
        ld a, '.'
        ld (hl), a
        call sd_write
        ret

; Write one dot entry at HL with the mk_dc cluster. Name, attribute,
; and both cluster words are stored; the caller patches the second dot
; for dotdot. Call. HL holds the entry, A holds '.'. Return. Written.
; Clobber. AF, BC, DE, HL.
mk_dot:

        ld (hl), a
        inc hl
        ld b, 10
        ld a, 0x20
; mk_dsp. Dot space fill. Pads the name.
mk_dsp:

        ld (hl), a
        inc hl
        djnz mk_dsp
        ld (hl), 0x10
        inc hl
        xor a
        ld b, 8
; mk_dz. Dot middle fill. Clears bytes 12 through 19.
mk_dz:

        ld (hl), a
        inc hl
        djnz mk_dz
        ld a, (mk_dc+2)
        ld (hl), a
        inc hl
        ld a, (mk_dc+3)
        ld (hl), a
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld a, (mk_dc)
        ld (hl), a
        inc hl
        ld a, (mk_dc+1)
        ld (hl), a
        ret

; Copy 11 name bytes. Call. HL holds dirent, DE the name.
; Return. Copied. Clobber. AF, BC, DE, HL.
mk_namecp:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz mk_namecp
        ret

; Finish a subdirectory entry at HL: attribute directory, both cluster
; words from clus, size zero. The name is already staged. Call. HL holds
; the entry start. Return. Finished. Clobber. AF, DE, HL.
mk_setdir:

        push hl
        ld de, 11
        add hl, de
        ld (hl), 0x10
        inc hl
        xor a
        ld b, 14
; mk_szl. Entry zero fill. Clears bytes 12 through 25.
mk_szl:

        ld (hl), a
        inc hl
        djnz mk_szl
        ld a, (clus)
        ld (hl), a
        inc hl
        ld a, (clus+1)
        ld (hl), a
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        pop hl
        ld de, 20
        add hl, de
        ld a, (clus+2)
        ld (hl), a
        inc hl
        ld a, (clus+3)
        ld (hl), a
        ret
