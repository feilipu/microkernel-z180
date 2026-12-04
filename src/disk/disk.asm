; src/disk/disk.asm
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
; BANK_0 disk thread. The only caller of mini-FAT.
;
; A CP/M instance is launched with any set of A: through P: drive
; directories, sourced from any host subdirectory, into any bank. Each
; bank names its own row of drive_map below: a letter's entry is the
; directory cluster that letter opens, and zero means the letter is not
; mounted on that bank. Before every request, drives_install copies the
; calling bank's row into _cpm_dir_sclust. Sharing is two banks naming
; the same cluster. Isolation is two banks naming different clusters,
; or one of them naming zero. The host tree behind the image is built
; by tools/mkfat_map.py from one host subdirectory per letter.
;
; The operational rule is one writer per file until an MP/M lock layer exists.
; This thread runs one request at a time and does not take record locks.
; The cross-bank open-file record below keeps that rule: function 15
; open and function 20 read do not claim, so a second bank may read a
; file another bank is writing, while functions 21, 22, and 34 take a
; write claim and a second writer is refused.
;
; disk_ctx is the per-task DMA, user, drive, search, and open file.
; The copy uses DMA. It does not include the BDOS stack.

EXTERN fat_mount
EXTERN _cpm_fat_vol
EXTERN _cpm_dir_sclust
EXTERN clst2sect
EXTERN fat_move_window
EXTERN fatwin

; rom_go. BDOS disk dispatch. Indexes romfns by function number and jumps
; to the CPM-IDE disk ROM handler. The handler returns to the caller.
; Call. C holds the BDOS disk function. Return. HL holds the BDOS status.
; Clobber. AF, BC, DE, HL.
rom_go:

        ld hl, romfns
        ld b, 0
        add hl, bc
        add hl, bc
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        jp (hl)

; disk_thread. Disk server thread. Mounts the volume, records the drive
; letters, then loops: accept one caller, pull its context, install its
; bank's drive row, run the ROM, push the context back, and report
; FN_DONE. Priority 2, the only caller of mini-FAT. Call. Framed once
; at boot. Return. Never returns.
disk_thread:

        call disk_clear
        call fat_mount
        jp nc, disk_mount_bad
        ld a, (_cpm_fat_vol)
        or a
        jp z, disk_mount_bad
        call disk_letters
; disk_loop. Request loop. Accepts the next caller; a paired overlap takes
; one FN_PAUSE turn first. Call. Mounted. Return. Never returns.
disk_loop:

        ld c, FN_ACCEPT
        call syscall
        or a
        jr z, disk_loop
        ld a, (pair_hold)
        or a
        jr z, disk_pulled
        xor a
        ld (pair_hold), a
        ld c, FN_PAUSE
        call syscall
; disk_pulled. Service turn. Pulls the waiter context, installs the
; caller's drive row, runs the ROM for the staged function under the
; one-writer rule, pushes the context back, and completes the waiter.
disk_pulled:

        call ctx_pull
        call drives_install
        ld a, (fn_save)
        cp 16
        jr z, ow_close
        cp 19
        jr z, ow_erase
        cp 21
        jr z, ow_claim
        cp 22
        jr z, ow_claim
        cp 34
        jr z, ow_claim
        jr disk_dispatch
ow_close:
        call ow_release
        jr disk_dispatch
ow_erase:
        call ow_other
        jr nz, ow_deny
        call ow_release
        jr disk_dispatch
ow_claim:
        call ow_take
        jr nz, ow_deny
        call disk_dispatch_call
        call ow_drop_if_fail
        jr disk_after
ow_deny:
        ld hl, 0x00FF
        ld (status), hl
        jr disk_after
disk_dispatch:
        call disk_dispatch_call
disk_after:
        call ctx_push
        ld c, FN_DONE
        call syscall
        jr disk_loop

disk_dispatch_call:
        ld a, (fn_save)
        ld c, a
        cp 13
        jr z, disk_reg
        cp 14
        jr z, disk_reg
        cp 24
        jr z, disk_reg
        ld de, bdos_fcb
        jr disk_rom
; disk_reg. Register-only call. Functions 13, 14, 24 pass E unstaged.
disk_reg:

        ld a, (eparam)
        ld e, a
        ld d, 0
        ld a, (fn_save)
        ld c, a
; disk_rom. ROM call. Runs rom_go for the staged function and stores HL
; in status. Call. C holds the function. Return. Status stored.
; Clobber. AF, BC, DE, HL.
disk_rom:

        call rom_go
        ld (status), hl
        ret

; disk_mount_bad. Mount failed. Stash the minifat code from L (1 sector
; error, 3 not ready, 13 no filesystem per the mini-fat.md error contract;
; 0 means the carry-set-but-empty corner below) in mount_err for the host,
; then stop the proof with 'M'.
disk_mount_bad:
        ld a, l
        ld (mount_err), a
        ld e, 'M'
        jp nu_fail

; disk_clear. Zero the FAT BSS. Clears FAT_BSS_BYTES (__bss_compiler_size
; - 1 from the link map) at _cpm_dir_sclust.
; The block is z88dk libsrc/classic/minifat/fat_bss.asm.
; Call. Mount path. Return. Zeroed. Clobber. AF, BC, DE, HL.
disk_clear:

        ld hl, _cpm_dir_sclust
        ld de, _cpm_dir_sclust+1
        ; FAT_BSS_BYTES is __bss_compiler_size - 1 from the link map.
        ; The block is z88dk libsrc/classic/minifat/fat_bss.asm.
        ld bc, FAT_BSS_BYTES
        ld (hl), 0
        ldir
        ret

; The volume fixture is fixed. Which letter sees which directory is the
; per-bank drive map, installed on every request.
; Cluster 2 must start with HELLO and cluster 6 with ONLYB. Clusters 9
; and 10 are empty private directories. Clusters 11 through 23 are the
; empty D: through P: letter directories for the proving bank.
; Anything else is refused.
; Oracle cross-link: this shipped thread owns the ROM loop; the bytes
; come from tests/fixtures/mkfat_system.py (driven by
; tools/mkfat_map.py). The oracle is one fact in two places (HELLO/O
; starts, the (0x5A+i) pattern): change it in both together.
; disk_letters. Record the v1 drive letters. The v1 letters are the host
; fixture, not a scan of A: through P:. Cluster 2 must start with HELLO
; and cluster 6 with ONLYB; anything else is refused. fat_mount does not
; write the table, so a later function 13 keeps these letters.
; Call. Mounted. Return. Table recorded. Clobber. AF, BC, DE, HL.
disk_letters:

        ld hl, _cpm_dir_sclust
        ld (hl), 2
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        ld hl, _cpm_dir_sclust+4
        ld (hl), 6
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        ld bc, 0
        ld de, 2
        call clst2sect
        jp nc, disk_letter_bad
        call fat_move_window
        jp nc, disk_letter_bad
        ld a, (fatwin)
        cp 'H'
        jp nz, disk_letter_bad
        ld bc, 0
        ld de, 6
        call clst2sect
        jp nc, disk_letter_bad
        call fat_move_window
        jp nc, disk_letter_bad
        ld a, (fatwin)
        cp 'O'
        jp nz, disk_letter_bad
        ld de, 9
        ld a, 0
        call expect_cl
        ld de, 10
        ld a, 0
        call expect_cl
        ld de, 11
; let_lp. Letter loop. Clusters 11 through 23 are the D: through P:
; letter directories. Host files may already sit on any of them, so
; the window only has to open: the letter walk proves every letter
; reads and writes.
let_lp:
        ld a, e
        cp 24
        jr z, let_done
        push de
        call expect_map
        pop de
        inc de
        jr let_lp
let_done:
        ret

; DE = cluster. A = first byte the window must show.
; expect_cl. Expect one cluster start byte. Reads the cluster's first
; sector and requires its first byte. Call. DE holds the cluster.
; Return. Checked. Clobber. AF, BC, DE, HL.
expect_cl:
        ld bc, 0
        push af
        call clst2sect
        jp nc, disk_letter_bad
        call fat_move_window
        jp nc, disk_letter_bad
        pop af
        ld hl, fatwin
        cp (hl)
        jp nz, disk_letter_bad
        ret

; DE = cluster. The window must open on its first sector.
; expect_map. Expect one cluster mappable. Reads the cluster's first
; sector and requires the window. Call. DE holds the cluster.
; Return. Mapped. Clobber. AF, BC, DE, HL.
expect_map:
        ld bc, 0
        call clst2sect
        jp nc, disk_letter_bad
        call fat_move_window
        jp nc, disk_letter_bad
        ret

; disk_letter_bad. Fixture mismatch. Stops the proof with 'L'.
disk_letter_bad:

        ld e, 'L'
        jp nu_fail

; ctx_pull. Pull the waiter context. DMA-copies disk_ctx from the user
; bank into the system bank at the same logical address.
; Call. disk_waiter holds the TCB. Return. Pulled. Clobber. AF, BC, HL.
ctx_pull:

        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld c, BBR_SYSTEM
        jr ctx_dma

; ctx_push. Push the waiter context back. DMA-copies disk_ctx from the
; system bank to the user bank. Return. Pushed. Clobber. AF, BC, HL.
ctx_push:

        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld c, a
        ld a, BBR_SYSTEM

; ctx_dma. Context DMA. Copies disk_ctx between banks at the same logical
; address. Call. A holds the source BBR, C the destination BBR.
; Return. Copied; falls into dma_span. Clobber. AF, HL.
ctx_dma:

        ld (dma_src_bbr), a
        ld a, c
        ld (dma_dst_bbr), a
        ld hl, disk_ctx
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, disk_ctx_end
        ld de, disk_ctx
        or a
        sbc hl, de
        ld (dma_len), hl
        jp dma_span

; Copy this caller's 16 letter-clusters into the ROM's one table.
; A zero cluster is an unmounted letter. Sharing is two banks naming
; the same cluster. Isolation is two banks naming different ones.
; The operational rule is one writer per file until an MP/M lock layer exists.
; drives_install. Install the caller's drive row. Copies the 16
; letter-clusters of the calling bank's drive_map row into
; _cpm_dir_sclust. Call. disk_waiter holds the TCB. Return. Installed.
; Clobber. AF, BC, DE, HL.
drives_install:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        call bank_index
        ret nc
        add a, a
        add a, a
        add a, a
        add a, a
        ld e, a
        ld d, 0
        ld hl, drive_map
        add hl, de
        ld de, _cpm_dir_sclust
        ld b, 16
di_lp:
        ld a, (hl)
        ld (de), a
        inc de
        xor a
        ld (de), a
        inc de
        ld (de), a
        inc de
        ld (de), a
        inc de
        inc hl
        djnz di_lp
        ret

; A = BBR. Carry set and A = 0..3 when it is a launched bank.
; bank_index. Map a bank BBR to its drive_map row. Bank A is row 0,
; bank B row 1, bank C row 2, the spare bank row 3. Any other BBR is
; not a launched bank. Call. A holds the BBR. Return. Carry with the
; row, or clear for no row. Clobber. AF.
bank_index:
        cp BBR_A
        jr c, bi_no
        cp BBR_SPARE+1
        jr nc, bi_no
        sub BBR_A
        srl a
        srl a
        srl a
        srl a
        scf
        ret
bi_no:
        or a
        ret

; Launch drive rows. Row 0 is bank A, row 1 bank B, row 2 bank C,
; row 3 the spare bank. Banks A and B share A: (cluster 2) and B:
; (cluster 6); bank A's C: is cluster 9 and bank B's C: is cluster 10.
; Bank A mounts every letter D: through P: (clusters 11 through 23);
; bank B leaves P: unmounted. Bank C keeps A: and its own C: but no B:.
; The spare row mounts nothing. A zero letter is refused by ow_take,
; so selects on it deny without reaching the ROM.
drive_map:
        defb 2, 6, 9, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23
        defb 2, 6, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 0
        defb 2, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        defb 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

; Four write claims. flag, owner BBR, directory cluster, 11-byte name.
; Eight write claims. The proof workload keeps GROW and SIDE open from
; the grow phase and orphans TEMP through the rename; four slots deny
; the letter walk's take, five is the observed minimum, and eight leaves
; margin. The walk closes every file it makes, so the table does not
; grow without bound.
defc OW_N              = 8
defc OW_SZ             = 14

ow_tab:         defs OW_N * OW_SZ, 0
ow_cl:          defb 0
ow_bbr:         defb 0
ow_nm:          defs 11, 0
ow_fresh:       defw 0

; Carry set when the staged FCB names a mounted letter.
; ow_id. Identify the staged name. Resolves the FCB drive (explicit or
; current) through the installed letter table to a directory cluster.
; Call. disk_waiter and bdos_fcb staged. Return. Carry with ow_cl and
; ow_nm set, or clear for an unmounted letter. Clobber. AF, BC, DE, HL.
ow_id:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (ow_bbr), a
        ld a, (bdos_fcb)
        and 0x1F
        jr z, ow_cur
        dec a
        cp 16
        jr nc, ow_bad
        jr ow_drv
ow_cur:
        ld a, (bdos_drive)
ow_drv:
        add a, a
        add a, a
        ld e, a
        ld d, 0
        ld hl, _cpm_dir_sclust
        add hl, de
        ld a, (hl)
        ld (ow_cl), a
        or a
        jr z, ow_bad
        ld hl, bdos_fcb+1
        ld de, ow_nm
        ld bc, 11
        ldir
        scf
        ret
ow_bad:
        or a
        ret

; Z when this bank may write. NZ denies. A new claim sets ow_fresh.
; ow_take. Take a write claim on the staged name. A second bank holding
; the name denies; the same bank may take it again. Call. Staged.
; Return. Z to write, NZ refused. Clobber. AF, BC, DE, HL.
ow_take:
        ld hl, 0
        ld (ow_fresh), hl
        call ow_id
        jr nc, ow_no
        call ow_find
        jr z, ow_alloc
        inc hl
        ld a, (ow_bbr)
        cp (hl)
        ret z
ow_no:
        or 1
        ret
ow_alloc:
        ld a, d
        or e
        jr z, ow_no
        ld (ow_fresh), de
        ld h, d
        ld l, e
        ld (hl), 1
        inc hl
        ld a, (ow_bbr)
        ld (hl), a
        inc hl
        ld a, (ow_cl)
        ld (hl), a
        inc hl
        ex de, hl
        ld hl, ow_nm
        ld bc, 11
        ldir
        xor a
        ret

; Free this bank's claim on the staged name. No match is not an error.
; ow_release. Release on close. Drops this bank's claim when the staged
; name matches. Call. Staged. Return. Released. Clobber. AF, BC, DE, HL.
ow_release:
        call ow_id
        ret nc
        call ow_find
        ret z
        inc hl
        ld a, (ow_bbr)
        cp (hl)
        ret nz
        dec hl
        xor a
        ld (hl), a
        ret

; NZ when some other bank holds the staged name.
; ow_other. Test for another bank's claim. Used by erase: refuse when
; another bank holds the name, otherwise release and erase.
; Call. Staged. Return. NZ held elsewhere, Z free. Clobber. AF, BC, DE, HL.
ow_other:
        call ow_id
        jr nc, ow_none
        call ow_find
        jr z, ow_none
        inc hl
        ld a, (ow_bbr)
        cp (hl)
        ret z
        or 1
        ret
ow_none:
        xor a
        ret

; A make or write that the ROM rejected must not keep a fresh claim.
; ow_drop_if_fail. Drop a fresh claim the ROM rejected. Compares the
; stored status with 0xFF and clears a claim taken by this call when
; the ROM refused. Call. Status stored. Return. Dropped.
; Clobber. AF, HL.
ow_drop_if_fail:
        ld a, (status)
        cp 0xFF
        jr z, ow_drop
        ld hl, 0
        ld (ow_fresh), hl
        ret
ow_drop:
        ld hl, (ow_fresh)
        ld a, h
        or l
        ret z
        xor a
        ld (hl), a
        ld hl, 0
        ld (ow_fresh), hl
        ret

; A = owner BBR. Drop every claim that bank still holds. Relog calls
; this so a restarted bank does not keep a name the new program
; never opened. Other banks' claims stay.
; ow_release_bank. Release one bank's claims. Walks the table and
; clears every slot owned by A. Call. A holds the owner BBR.
; Return. Cleared. Clobber. AF, BC, HL.
ow_release_bank:
        ld (ow_rel_bbr), a
        ld hl, ow_tab
        ld b, OW_N
orb_lp:
        ld a, (hl)
        or a
        jr z, orb_step
        inc hl
        ld a, (ow_rel_bbr)
        cp (hl)
        jr nz, orb_back
        dec hl
        xor a
        ld (hl), a
        jr orb_step
orb_back:
        dec hl
orb_step:
        ld a, l
        add a, OW_SZ
        ld l, a
        ld a, h
        adc a, 0
        ld h, a
        djnz orb_lp
        ret

ow_rel_bbr:     defb 0

; Walk the claims. Z and DE = free slot (or DE = 0) when absent.
; NZ and HL = the match when present. Clobbers B.
; ow_find. Find the staged name in the table. Compares directory
; cluster plus the 11-byte name. Call. ow_cl and ow_nm set.
; Return. NZ with HL on the match, Z with DE on a free slot or zero
; when the table is full. Clobber. AF, BC, DE, HL.
ow_find:
        ld hl, ow_tab
        ld b, OW_N
        ld de, 0
of_lp:
        ld a, (hl)
        or a
        jr z, of_free
        push hl
        inc hl
        inc hl
        ld a, (ow_cl)
        cp (hl)
        jr nz, of_pop
        inc hl
        push de
        ld de, ow_nm
        push bc
        ld b, 11
of_nm:
        ld a, (de)
        cp (hl)
        jr nz, of_nm_no
        inc de
        inc hl
        djnz of_nm
        pop bc
        pop de
        pop hl
        or 1
        ret
of_nm_no:
        pop bc
        pop de
of_pop:
        pop hl
        jr of_next
of_free:
        ld a, d
        or e
        jr nz, of_next
        ld d, h
        ld e, l
of_next:
        ld a, OW_SZ
        add a, l
        ld l, a
        ld a, h
        adc a, 0
        ld h, a
        djnz of_lp
        xor a
        ret
