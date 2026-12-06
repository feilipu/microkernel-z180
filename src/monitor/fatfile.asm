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
; Files on the FAT32 volume. dir_clus 0 is the root cluster.
; A shell command sets dir_clus from the working directory first.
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
; nc_9. Digit path. 0-9 are legal. The old ccf inverted that test.
nc_9:

        cp '0'
        ret c
        cp '9'+1
        jr c, nc_ok
        or a
        ret
; nc_ok. Legal byte. Returns it uppercased.
nc_ok:

        scf
        ret

; C if name11 is in the directory. dir_i is the entry index.
; dir_find. Find a directory entry. Scans dir_clus for the packed name.
; Zero dir_clus selects the volume root. Call. Name packed.
; Return. Carry set with the entry staged. Carry clear when missing.
; Clobber. AF, BC, HL.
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
; df_next. Next entry. The chain walk in dir_lba stops the scan.
df_next:

        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, h
        cp 16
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
        ld h, a
        ld l, 32
        mlt hl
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
        ld h, a
        ld l, 32
        mlt hl
        ld de, secbuf
        add hl, de
        ex de, hl
        ld hl, dirent
        ld bc, 32
        ldir
        call sd_write
        ret

; lba of the sector holding dir_i. C on a legal index.
; dir_lba. Directory LBA. dir_clus 0 is the root cluster. The sector
; index is dir_i / 16. The old path added that index after u32_copy,
; which had already overwritten A, so every name hit sector 0.
; Call. dir_i and dir_clus set. Return. LBA staged, or carry clear.
; Clobber. AF, BC, DE, HL, and clus. clus is the walk and is not restored.
dir_lba:

        ld hl, (dir_i)
        ld a, h
        cp 16
        ret nc
        ld b, 4
; dla_sh. Sector index. Four shifts divide the entry by 16.
dla_sh:

        srl h
        rr l
        djnz dla_sh
        ld (dir_sec), hl
        ld a, 64
        ld (dir_hop), a
        ld hl, dir_clus
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, dla_root
        ld hl, clus
        ld de, dir_clus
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
        jr dla_step
; dla_root. Root cluster. A zero dir_clus means the volume root.
dla_root:

        ld hl, clus
        ld de, rootclus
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
; dla_step. One cluster. Follow the chain while the sector remains.
dla_step:

        ld a, (vol_csize)
        or a
        ret z
        ld a, (dir_hop)
        or a
        ret z
        dec a
        ld (dir_hop), a
        call clus_ge2m
        ret nc
        ld hl, (dir_sec)
        ld a, (vol_csize)
        ld e, a
        ld d, 0
        or a
        sbc hl, de
        jr c, dla_in
        ld (dir_sec), hl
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
        jr dla_step
; dla_in. Sector in this cluster. Add it to the cluster LBA.
dla_in:

        add hl, de
        ld a, l
        push af
        call clus_lba
        pop af
        ret nc
        ld hl, work
        ld (hl), a
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        ld hl, lba
        ld de, work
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
        scf
        ret

; clus to lba.
; clus_lba. Cluster to LBA. Data start plus cluster offset times csize.
; Call. Cluster staged. Return. LBA staged.
clus_lba:

        ld hl, work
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
        ld hl, work
        ld de, const2
        call u32_sub
        ret c
        ld a, (vol_csize)
; cl_sh. Cluster shift. Multiplies by the sectors-per-cluster.
; u32_shl1 loads A from the dword. The count stays in A.
cl_sh:

        srl a
        jr z, cl_add
        push af
        ld hl, work
        call u32_shl1
        pop af
        jr cl_sh
; cl_add. Add the data-region base to the cluster offset.
cl_add:

        ld hl, lba
        ld de, database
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
        ld hl, lba
        ld de, work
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
        ld a, (vol_nfats)
        cp 2
        ret c
        ld hl, lba
        ld de, fatsz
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
        jp sd_write

; lba and fat_off for clus.
; fat_point. Point at a FAT entry. Computes the sector and offset of one
; cluster number. Call. Cluster staged. Return. Sector staged.
fat_point:

        ld hl, work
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
        ld de, fatbase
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
        ld hl, lba
        ld de, work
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
        scf
        ret

; C and clus = a free cluster, marked EOC.
; alloc_clus. Allocate a cluster. Scans for a free entry from the hint.
; Call. Hint staged. Return. Carry set with the cluster, or clear when
; full. Clobber. AF, BC, HL.
alloc_clus:

        ld hl, clus
        ld de, clus_next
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
        call fsi_take
        ld hl, clus_next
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
        ld hl, clus_next
        call u32_inc
        scf
        ret
; ac_no. None free. Returns clear.
ac_no:

        or a
        ret

; Free the chain at clus. Stop on a cluster below 2 or an end mark.
; free_chain. Free a cluster chain. Each link is read, then stored as zero.
; fat_put reuses work. The next link stays on the stack until that write returns.
; Call. clus holds the head. Return. Carry set when the chain is freed.
; Carry clear when the card read or write fails. Clobber. AF, DE, HL.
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
        ld hl, (fatent)
        push hl
        ld hl, (fatent+2)
        push hl
        ld hl, fatent
        call u32_zero
        call fat_put
        jr nc, fc_drop
        call fsi_give
        pop hl
        ld (work+2), hl
        pop hl
        ld (work), hl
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
        jp fc_lp
; fc_end. Chain done. Returns to the caller.
fc_end:

        scf
        ret
; fc_drop. Card write failed. Drops the saved link and returns clear.
fc_drop:

        pop hl
        pop hl
        or a
        ret

; Create or replace name11. C leaves file_putc ready.
; file_begin. Open or create a file. Finds the entry or allocates one and
; a first cluster. Call. Name packed. Return. Carry set with the entry
; staged. Clobber. AF, BC, DE, HL.
file_begin:

        ld a, (vol_ok)
        or a
        ret z
        call dir_use_cwd
; file_make. Create or replace name11 in dir_clus. The shell file_begin
; selects the working directory first. A CP/M drive leaves dir_clus set.
; Call. Name packed. Return. Carry set, size zero. Clobber. AF, BC, DE, HL.
file_make:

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
; dir_store leaves clus on the directory. The file cluster is file_clus.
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

; file_putc. Append one byte. Writes through the sector window, advancing
; the cluster on fill.
; Call. A holds the byte. Return. Carry set when stored. Carry clear
; when the card refuses.
; Clobber. AF, BC, DE, HL.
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

; file_advance. Write the full sector and step to the next one.
; A full cluster allocates and links the next cluster.
; Call. The sector window is full. Return. Carry set when the step
; is stored. Carry clear when the card refuses.
; Clobber. AF, BC, DE, HL.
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
; xm_pkt keeps the filled cluster. file_end frees the new cluster
; when the file ends on this boundary and no byte arrives.
fa_new:

        ld hl, xm_pkt
        ld de, file_clus
        call dw_copy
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
        ld hl, file_clus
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
        xor a
        ld (file_sec), a
        jp clus_lba

; file_end. Close the file. Flushes the window and writes the directory
; entry with the final size.
; Call. File open. Return. Carry set when the entry is stored.
; Carry clear when the card refuses.
; Clobber. AF, BC, DE, HL.
file_end:

        ld hl, (file_pos)
        ld a, h
        or l
        jr z, fe_empty
        call sd_write
        ret nc
        jr fe_dir
; fe_empty. No bytes in the window. A new cluster with a non-zero
; size has no data. Release that cluster. A zero size keeps its cluster.
fe_empty:

        ld a, (file_sec)
        or a
        jr nz, fe_dir
        ld hl, file_size
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, fe_dir
        call fe_trim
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

; fe_trim. Drop the empty cluster opened at the last cluster boundary.
; xm_pkt holds the filled cluster. file_clus holds the empty cluster.
; Call. Both staged. Return. Carry set when the empty cluster is free.
; Clobber. AF, BC, DE, HL.
fe_trim:

        ld hl, clus
        ld de, xm_pkt
        call dw_copy
        ld hl, fatent
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0x0F
        call fat_put
        ret nc
        ld hl, clus
        ld de, file_clus
        call dw_copy
        jp free_chain

; Read the open name into bank BBR C at HL, stopping at 0xF000.
; file_size ends as the count copied.
; file_load. Load a whole file. Reads the chain into the bank image.
; Call. Entry staged. Return. Loaded, size in the header. Clobber. AF, HL.
file_load:

        ld a, c
        ld (load_bbr), a
        ld (load_at), hl
        call dir_use_cwd
        call dir_find
        jr c, fl_hit
        ld a, 1
        ld (file_miss), a
        or a
        ret
fl_hit:

        xor a
        ld (file_miss), a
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
        jp z, fl_ok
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
        jp fl_sec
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

        call dir_use_root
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
        ld hl, dirent
        ld de, name11
        ld b, 11
        call mk_namecp
        ld hl, dirent
        call mk_setdir
        call dir_store
        jp nc, mk_refuse
; dir_store leaves clus on the directory walked. The new cluster is mk_save.
        ld hl, mk_parent
        ld de, mk_save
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
        ld hl, mk_dotpar
        ld de, const0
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
        call mk_initdir
        jp nc, mk_refuse
        ld hl, mk_clu
        ld de, mk_parent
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
        ld h, a
        ld l, 32
        mlt hl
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
        call fat_get
        jp nc, mk_ap_x
; End of chain is the standard 0x0FFFFFF8-0x0FFFFFFF range, the same
; test free_chain uses. alloc_clus emits 0x0FFFFFFF; a card formatted
; elsewhere may end at 0x0FFFFFF8.
        ld a, (fatent+3)
        and 0xF0
        jp nz, mk_aphave
        ld a, (fatent+3)
        cp 0x0F
        jp nz, mk_aphave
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
        ld de, mk_clu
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
        jp nc, mk_ap_x
        ld hl, mk_clu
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
        jp mk_apzero
; mk_aphave. Chain continues. Advances into it.
mk_aphave:

        ld hl, mk_clu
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
        ld hl, secbuf
        ld a, '.'
        call mk_dot
        ld hl, mk_dc
        ld de, mk_dotpar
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

; C if the clus variable is at least 2. Call. clus staged.
; Return. Carry set when the cluster can be addressed.
; Clobber. AF.
clus_ge2m:

        ld a, (clus+3)
        or a
        jr nz, cge_y2
        ld a, (clus+2)
        or a
        jr nz, cge_y2
        ld a, (clus+1)
        or a
        jr nz, cge_y2
        ld a, (clus)
        cp 2
        ccf
        ret
cge_y2:

        scf
        ret

; C if the four bytes at HL are at least 2. HL stays put.
; Call. HL names the cluster. Return. Carry set when it is real.
; Clobber. AF.
clus_ge2:

        push hl
        inc hl
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr nz, cg2_hi
        pop hl
        push hl
        ld a, (hl)
        cp 2
        ccf
        pop hl
        ret
cg2_hi:

        pop hl
        scf
        ret

; C when fatent is a next cluster. End marks and values below 2
; return carry clear. The end range is 0x0FFFFFF8-0x0FFFFFFF.
; Call. fatent staged. Return. Carry set to follow the link.
; Clobber. AF.
fat_cont:

        ld a, (fatent+3)
        and 0xF0
        jr nz, fco_no
        ld a, (fatent+3)
        cp 0x0F
        jr nz, fco_low
        ld a, (fatent+2)
        cp 0xFF
        jr nz, fco_low
        ld a, (fatent+1)
        cp 0xFF
        jr nz, fco_low
        ld a, (fatent)
        cp 0xF8
        jr nc, fco_no
fco_low:

        ld a, (fatent+3)
        or a
        jr nz, fco_yes
        ld a, (fatent+2)
        or a
        jr nz, fco_yes
        ld a, (fatent+1)
        or a
        jr nz, fco_yes
        ld a, (fatent)
        cp 2
        ccf
        ret
fco_yes:

        scf
        ret
fco_no:

        or a
        ret

; Copy the directory entry cluster to HL. Order is the clus variable.
; Call. dirent staged, HL names four bytes. Return. HL past them.
; Clobber. AF, HL.
ent_clus:

        ld a, (dirent+26)
        ld (hl), a
        inc hl
        ld a, (dirent+27)
        ld (hl), a
        inc hl
        ld a, (dirent+20)
        ld (hl), a
        inc hl
        ld a, (dirent+21)
        ld (hl), a
        inc hl
        ret

; dir_clus <- cwd_clus. Call. Shell. Return. Staged. Clobber. AF, DE, HL.
dir_use_cwd:

        ld hl, dir_clus
        ld de, cwd_clus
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
        ret

; dir_clus <- 0, which dir_lba reads as the volume root.
; Call. Shell. Return. Cleared. Clobber. AF, HL.
dir_use_root:

        ld hl, dir_clus
        jp u32_zero

; HL = drv_tab row for cpm_bank. One row is 64 bytes, 16 drives.
; dvp_alt returns xm_pkt, so a mount can fill a spare row.
; Call. cpm_bank set. Return. HL at the row. Clobber. AF, DE, HL.
dvp_row:

        ld a, (dvp_alt)
        or a
        jr z, dvr_live
        ld hl, xm_pkt
        ret
dvr_live:

        ld a, (cpm_bank)
        ld h, a
        ld l, 64
        mlt hl
        ld de, drv_tab
        add hl, de
        ret

; HL = four-byte cluster for drive A in the current bank row.
; Call. A holds the drive 0-15. Return. HL at the slot.
; Clobber. AF, DE, HL.
dvp_slot:

        push af
        call dvp_row
        pop af
        add a, a
        add a, a
        ld e, a
        ld d, 0
        add hl, de
        ret

; Fill a spare row from the directory in dir_clus.
; A letter directory A-P stores its cluster. Other names are skipped.
; The live drv_tab row stays until cpm_commit. dvp_alt is clear on return.
; Call. dir_clus staged, cpm_bank set. Return. Carry set when A: is
; a real cluster. Clobber. AF, BC, DE, HL.
cpm_mount:

        ld a, 1
        ld (dvp_alt), a
        call dvp_row
        ld de, hl
        inc de
        ld bc, 63
        ld (hl), 0
        ldir
        ld hl, 0
        ld (dir_i), hl
cmm_lp:

        call dir_load
        jr nc, cmm_done
        ld a, (dirent)
        or a
        jr z, cmm_done
        cp 0xE5
        jr z, cmm_nx
        ld a, (dirent+11)
        and 0x10
        jr z, cmm_nx
        ld a, (dirent)
        cp 'A'
        jr c, cmm_nx
        cp 'Q'
        jr nc, cmm_nx
        ld hl, dirent+1
        ld b, 10
cmm_sp:

        ld a, (hl)
        cp 0x20
        jr nz, cmm_nx
        inc hl
        djnz cmm_sp
        ld a, (dirent)
        sub 'A'
        call dvp_slot
        call ent_clus
cmm_nx:

        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, h
        cp 16
        jr c, cmm_lp
cmm_done:

        xor a
        call dvp_slot
        call clus_ge2
        push af
        xor a
        ld (dvp_alt), a
        pop af
        ret

; Open name11 from the working directory. Read only.
; C with fl_left, clus, file_sec 0, and fl_step 0.
; NC when the volume, the name, or the attribute refuses.
file_open:

        ld a, (vol_ok)
        or a
        ret z
        call dir_use_cwd
        call dir_find
        ret nc
        ld a, (dirent+11)
        and 0x18
        jr nz, fol_no
        ld hl, dirent+28
        ld de, fl_left
        ld b, 4
fol_sz:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz fol_sz
        ld a, (dirent+26)
        ld (clus), a
        ld a, (dirent+27)
        ld (clus+1), a
        ld a, (dirent+20)
        ld (clus+2), a
        ld a, (dirent+21)
        ld (clus+3), a
        xor a
        ld (file_sec), a
        ld (fl_step), a
        scf
        ret
fol_no:

        or a
        ret

; Pull the next 512 bytes, or the short tail, into secbuf.
; fat_get runs before the read because it uses secbuf.
; C with fl_n set. NC at EOF or when the card refuses.
file_pull:

        ld hl, fl_left
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr nz, pul_go
        or a
        ret
pul_go:

        ld a, (fl_step)
        or a
        jr z, pul_lba
        xor a
        ld (fl_step), a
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
pul_lba:

        call clus_ge2m
        ret nc
        call clus_lba
        ret nc
        ld a, (file_sec)
        or a
        jr z, pul_pick
        ld b, a
pul_add:

        ld hl, lba
        call u32_inc
        djnz pul_add
pul_pick:

        ld a, (fl_left+3)
        or a
        jr nz, pul_full
        ld a, (fl_left+2)
        or a
        jr nz, pul_full
        ld a, (fl_left+1)
        cp 2
        jr nc, pul_full
        ld hl, (fl_left)
        ld (fl_n), hl
        jr pul_rd
pul_full:

        ld hl, 512
        ld (fl_n), hl
pul_rd:

        call sd_read
        ret nc
        ld a, (fl_n+1)
        cp 2
        jr z, pul_sub
        xor a
        ld (fl_left), a
        ld (fl_left+1), a
        ld (fl_left+2), a
        ld (fl_left+3), a
        jr pul_step
pul_sub:

        ld a, (fl_left+1)
        sub 2
        ld (fl_left+1), a
        ld a, (fl_left+2)
        sbc a, 0
        ld (fl_left+2), a
        ld a, (fl_left+3)
        sbc a, 0
        ld (fl_left+3), a
pul_step:

        ld hl, vol_csize
        ld a, (file_sec)
        inc a
        ld (file_sec), a
        cp (hl)
        jr nz, pul_ok
        xor a
        ld (file_sec), a
        inc a
        ld (fl_step), a
pul_ok:

        scf
        ret
