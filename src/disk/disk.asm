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
; The product shell submits file work to this thread.
; The write lock is one claim per file.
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
; The proof still lets function 15 open and function 20 read while another
; bank holds the write claim. The product refuses those two when another
; bank holds the name. Functions 21, 22, and 34 take a write claim and a
; second writer is refused. A read does not take a claim, so a write can
; still start during a read. Function 23 moves the claim from the old name
; to the new one. Function 30 mutates a directory entry, so it is refused
; while another bank holds the name.
;
; disk_ctx is the per-task DMA, user, drive, search, and open file.
; The copy uses DMA. It does not include the BDOS stack.

EXTERN fat_mount
EXTERN _cpm_fat_vol
EXTERN _cpm_dir_sclust
EXTERN clst2sect
EXTERN fat_move_window
EXTERN fatwin

; CPM-IDE disk ROM failure status, documented in
; docs/architecture/console-and-disks.md: A = 0xFF with H = 0, so the
; full status word is 0x00FF. Compare the word, not one byte.
defc ROM_STATUS_FAIL   = 0x00FF

; rom_go. BDOS disk dispatch. Indexes romfns by function number and jumps
; to the CPM-IDE disk ROM handler. The handler returns to the caller.
; Call. C holds the BDOS disk function. Return. HL holds the BDOS status.
; Clobber. AF, BC, DE, HL.
rom_go:
        ld hl, romfns
        ld b, 0
        add hl, bc
        add hl, bc
        ld a, (hl+)
        ld h, (hl)
        ld l, a
        jp (hl)

; disk_thread. Disk server thread. Mounts the volume, records the drive
; letters, then loops: accept one caller, pull its context, install its
; bank's drive row, run the ROM, push the context back, and report
; FN_DONE. Priority 2. The only caller of mini-FAT.
; A product shell file call is a job on this thread. Call. Framed once
; at boot. Return. Never returns.
disk_thread:
        call disk_clear
        IF PRODUCT
        jp disk_loop
        ENDIF
        call fat_mount
        jp nc, disk_mount_bad
        ld a, (_cpm_fat_vol)
        or a
        jp z, disk_mount_bad
        call disk_letters
; disk_loop. Request loop. Accepts the next caller; a paired overlap takes
; one FN_PAUSE turn first. Call. Mounted. Return. Never returns.
disk_loop:
        call disk_reap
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
        call disk_reap
        IF PRODUCT
        ld hl, (disk_waiter)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jp z, shell_turn
        call fn_peek
        jr nz, dp_full
        ld a, (disk_mounted)
        cp 1
        jr nz, dp_full
        call drives_install
        jr nz, dp_full
        call alv_rom
        call rec_ship_in
        call alv_stat
        ld c, FN_DONE
        call syscall
        jp disk_loop
dp_full:
        ENDIF
        call ctx_pull
        IF PRODUCT
        call disk_ensure
        jr z, disk_ready
        ld hl, ROM_STATUS_FAIL
        ld (status), hl
        jr disk_after
disk_ready:
        ENDIF
        call drives_install
        jr nz, disk_no_bank
        ld a, (fn_save)
        cp 16
        jr z, ow_close
        cp 19
        jr z, ow_erase
        cp 21
        jr z, ow_claim
        cp 22
        jr z, ow_claim
        cp 23
        jr z, ow_rename
        cp 28
        jr z, ow_attr
        cp 30
        jr z, ow_attr
        cp 34
        jr z, ow_claim
        cp 40
        jr z, ow_claim
        IF PRODUCT
        cp 15
        jr z, ow_read
        cp 20
        jr z, ow_read
        ENDIF
; Every other staged function here is read-only or register-only:
; 13, 14, 17, 18, 24, 27, 29, 33, 35, 36. The proof also falls through
; for 15 and 20. A new mutating function must join the guard list
; above, not fall through to disk_dispatch.
        jr disk_dispatch

        IF PRODUCT
ow_read:
        call ow_other
        jr nz, ow_deny
        jr disk_dispatch
        ENDIF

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

ow_rename:
        call ow_rename_go
        jr nz, ow_deny
        jr disk_after

ow_attr:
        call ow_other
        jr nz, ow_deny
        jr disk_dispatch

; disk_no_bank. drives_install refused a bank with no drive row. Deny
; instead of running the ROM under whatever row the previous caller
; left installed.
disk_no_bank:
        ld hl, ROM_STATUS_FAIL
        ld (status), hl
        jr disk_after

ow_deny:
        ld hl, ROM_STATUS_FAIL
        ld (status), hl
        jr disk_after

disk_dispatch:
        call disk_dispatch_call
disk_after:
        IF PRODUCT
        call alv_bump_fn
        ; Read-class calls leave the record in the shell bdos_rec. A
        ; hit moves it to the caller's DMA address before the context
        ; is pushed. A miss leaves that buffer alone. Function 27
        ; always lands in the caller's bdos_rec: that word is the
        ; returned pointer, not a success flag.
        ld a, (fn_save)
        cp 17
        jr z, da_hit
        cp 18
        jr z, da_hit
        cp 20
        jr z, da_read
        cp 33
        jr z, da_read
        cp 27
        jr z, da_ship
        cp 31
        jr z, da_dpb
        jr da_go
da_hit:
        ld a, (status)
        inc a
        jr z, da_go
        jr da_ship
da_read:
        ld a, (status)
        or a
        jr nz, da_go
da_ship:
        call rec_ship_in
        jr da_go
da_dpb:
        call dpb_ship_in
da_go:
        ENDIF
        call ctx_push
        ld c, FN_DONE
        call syscall
        jp disk_loop

disk_dispatch_call:
        IF PRODUCT
        ; Write-class calls carry the caller's record in bdos_rec. The
        ; context copy no longer includes it; move it once, before the ROM.
        ld a, (fn_save)
        cp 21
        jr z, ddc_out
        cp 34
        jr z, ddc_out
        cp 40
        jr z, ddc_out
        jr ddc_go
ddc_out:
        call rec_ship_out
ddc_go:
        ENDIF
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
; Function 14 selects a letter, so check the installed row here: the
; one-writer claim does not cover select.
disk_reg:
        ld a, (fn_save)
        cp 14
        jr nz, disk_reg_go
        ld a, (eparam)
        cp 16
        jr nc, disk_reg_bad
        add a, a
        add a, a
        ld e, a
        ld d, 0
        ld hl, _cpm_dir_sclust
        add hl, de
        ld a, (hl)
        or a
        jr z, disk_reg_bad

disk_reg_go:
        ld a, (eparam)
        ld e, a
        ld d, 0
        ld a, (fn_save)
        ld c, a
        jr disk_rom

disk_reg_bad:
        ld hl, ROM_STATUS_FAIL
        ld (status), hl
        ret

; disk_rom. ROM call. Runs the staged function, or builds the fixed
; 8 MB allocation data for product functions 27 and 31.
; Function 27 fills bdos_rec with the 128-byte vector.
; Function 31 fills the first 15 bytes of bdos_rec with the fixed DPB.
; disk_after ships bdos_rec to the caller. Call. C holds the function.
; Return. Status stored. Clobber. AF, BC, DE, HL.
disk_rom:
        IF PRODUCT
        ld a, (fn_save)
        cp 27
        jr z, alv_rom
        cp 31
        jp z, dpb_rom
        ENDIF
        call rom_go

disk_rom_store:
        ld (status), hl
        ret

        IF PRODUCT
; alv_rom. Function 27. Build the fixed 8 MB drive's allocation vector
; in the 128-byte shell record. All 1024 bits start free (clear); only
; the 8 KB blocks that alv_used_8k counts are set used. DSM is 1023 for
; every letter, so the vector is always 128 bytes and fits bdos_rec.
; Call. Disk thread, current drive installed. Return. status = bdos_rec.
; Clobber. AF, BC, DE, HL.
alv_rom:
        call alv_used_8k        ; DE = 8 KB blocks used, 0..1024
        ex de, hl
        push hl
        ld hl, bdos_rec
        ld b, 128
        xor a
alv_zero:
        ld (hl), a
        inc hl
        djnz alv_zero
        pop hl                  ; HL = used 8 KB blocks
        ld de, bdos_rec
        ld b, 0x80              ; block 0 is bit 7 of byte 0
alv_set:
        ld a, h
        or l
        jr z, alv_done
        ld a, (de)
        or b
        ld (de), a
        srl b
        jr nz, alv_next
        ld b, 0x80
        inc de
alv_next:
        dec hl
        jr alv_set
alv_done:
        ld hl, bdos_rec
        ld (status), hl
        ret

; alv_used_8k. Sum ceil(size / 8192) over the current drive's files.
; Each file is rounded on its own, so a file's last 8 KB block is not
; shared with the next file. That is the CP/M block accounting: 87
; blocks on the SC131 A: drive, not the 65 that four 2 KB units per
; block would give. The total is capped at 1024 blocks.
; Call. Disk thread, current drive installed.
; Return. DE = 8 KB blocks used. Clobber. AF, BC, HL.
alv_used_8k:
        ld hl, 0
        push hl
        ld a, (bdos_drive)
        call drv_mounted
        jr nc, au_done
        ld hl, 0
        call dir_sdi
        jr nc, au_done
au_ent:
        ld hl, (dir_ptr)
        ld a, (hl)
        or a
        jr z, au_done
        cp 0xE5
        jr z, au_next
        call attr_skip
        jr c, au_next
        call au_one
        pop hl
        add hl, de
        ld a, h
        cp 4                    ; 1024 is 0x0400
        jr c, au_push
        ld hl, 1024
        push hl
        jr au_done
au_push:
        push hl
au_next:
        call dir_next
        jr c, au_ent
au_done:
        pop de
        ret

; au_one. DE = ceil(size / 8192) for the entry at dir_ptr. The FAT
; size is four bytes at offset 28. Remainder is byte 0 plus the low
; five bits of byte 1; the block count is size >> 13 with round up.
; Call. dir_ptr set. Return. DE holds the blocks. Clobber. AF, BC, DE, HL.
au_one:
        ld hl, (dir_ptr)
        ld de, 28
        add hl, de
        ld a, (hl)              ; size byte 0
        ld c, a
        inc hl
        ld a, (hl)              ; size byte 1
        and 0x1F                ; low 13 bits of the size
        or c
        ld c, a                 ; nonzero: round up
        ld a, (hl)              ; size byte 1
        rrca
        rrca
        rrca
        rrca
        rrca                    ; byte 1 >> 5
        and 0x07
        ld e, a
        inc hl
        ld a, (hl)              ; size byte 2
        ld d, a
        and 0x07
        rlca
        rlca
        rlca                    ; (byte 2 & 7) << 3
        or e
        ld e, a
        ld a, d
        rrca
        rrca
        rrca
        rrca
        rrca                    ; byte 2 >> 5
        and 0x07
        ld d, a
        inc hl
        ld a, (hl)              ; size byte 3
        and 0x1F
        rlca
        rlca
        rlca                    ; byte 3 << 3
        or d
        ld d, a
        ld a, c
        or a
        jr z, au_round
        inc de
au_round:
        ld a, d
        cp 4
        ret c
        ld de, 1024
        ret

; dpb_rom. Function 31. Build the fixed 8 MB DPB in the 128-byte shell
; record, then ship it into the caller's bdos_dpb. Every letter gets
; the same block, so STAT, SD, and SURVEY read the same capacity that
; function 27 fills. SPT 128, BSH 6 (8 KB blocks), BLM 63, EXM 0,
; DSM 1023, DRM 512, AL0/AL1/CKS/OFF zero.
; Call. Disk thread, current drive installed.
; Return. status = bdos_dpb. Clobber. AF, BC, DE, HL.
dpb_rom:
        ld hl, bdos_rec
        ld (hl), 128            ; SPT low
        inc hl
        ld (hl), 0              ; SPT high
        inc hl
        ld (hl), 6              ; BSH 6: 128 * (BLM+1) = 8 KB blocks
        inc hl
        ld (hl), 63             ; BLM 63
        inc hl
        ld (hl), 0              ; EXM 0: 128 records per extent
        inc hl
        ld (hl), 0xFF           ; DSM 1023 low
        inc hl
        ld (hl), 0x03           ; DSM high
        inc hl
        ld (hl), 0xFF           ; DRM 511 low
        inc hl
        ld (hl), 0x01           ; DRM high
        inc hl
        ld (hl), 0              ; AL0
        inc hl
        ld (hl), 0              ; AL1
        inc hl
        ld (hl), 0              ; CKS low
        inc hl
        ld (hl), 0              ; CKS high
        inc hl
        ld (hl), 0              ; OFF low
        inc hl
        ld (hl), 0              ; OFF high
        ld hl, bdos_dpb         ; the caller's stable copy
        ld (status), hl
        ret
        ENDIF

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
        ld (hl+), a
        ld (hl+), a
        ld (hl), a
        ld hl, _cpm_dir_sclust+4
        ld (hl), 6
        inc hl
        xor a
        ld (hl+), a
        ld (hl+), a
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
; bank into the shell bank at the same logical address.
; Call. disk_waiter holds the TCB. Return. Pulled. Clobber. AF, BC, HL.
ctx_pull:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        IF PRODUCT
        ld c, BBR_SHELL
        ELSE
        ld c, BBR_SYSTEM
        ENDIF
        jr ctx_dma

; ctx_push. Push the waiter context back. DMA-copies disk_ctx from the
; shell bank to the user bank. Return. Pushed. Clobber. AF, BC, HL.
ctx_push:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld c, (hl)
        IF PRODUCT
        ld a, BBR_SHELL
        ELSE
        ld a, BBR_SYSTEM
        ENDIF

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
        IF PRODUCT
        jp dma_span_burst
        ELSE
        jp dma_span
        ENDIF

        IF PRODUCT
; rec_ship_out. DMA the caller's 128-byte record into the shell bdos_rec
; before a write-class ROM call. The record is not part of the context,
; so this is the one crossing of the bank boundary.
; Call. disk_waiter holds the TCB. Return. Copied. Clobber. AF, BC, HL.
rec_ship_out:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (dma_src_bbr), a
        ld a, BBR_SHELL
        ld (dma_dst_bbr), a
        ld hl, (bdos_dma)
        ld (dma_src), hl
        ld hl, bdos_rec
        ld (dma_dst), hl
        ld hl, 128
        ld (dma_len), hl
        jp dma_span_burst

; rec_ship_in. One DMA from the shell record to the caller. Functions
; 17, 18, 20, and 33 land at the caller's bdos_dma. disk_after calls
; this only after a hit, so a miss leaves the caller buffer alone.
; Function 27 lands at the caller's bdos_rec: that address is the
; returned pointer. Call. disk_waiter holds the TCB. fn_save is set.
; Return. Copied. Clobber. AF, BC, HL.
rec_ship_in:
        ld a, (fn_save)
        cp 27
        jr z, rec_ship_same
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (dma_dst_bbr), a
        ld a, BBR_SHELL
        ld (dma_src_bbr), a
        ld hl, bdos_rec
        ld (dma_src), hl
        ld hl, (bdos_dma)
        ld (dma_dst), hl
        ld hl, 128
        ld (dma_len), hl
        jp dma_span_burst

rec_ship_same:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (dma_dst_bbr), a
        ld a, BBR_SHELL
        ld (dma_src_bbr), a
        ld hl, bdos_rec
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, 128
        ld (dma_len), hl
        jp dma_span_burst

; dpb_ship_in. DMA the 15-byte DPB from the shell bdos_rec into the
; caller's bdos_dpb. The DPB is stable there across a later function 27,
; which uses bdos_rec.
; Call. disk_waiter holds the TCB. Return. Copied. Clobber. AF, HL.
dpb_ship_in:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (dma_dst_bbr), a
        ld a, BBR_SHELL
        ld (dma_src_bbr), a
        ld hl, bdos_rec
        ld (dma_src), hl
        ld hl, bdos_dpb
        ld (dma_dst), hl
        ld hl, 15
        ld (dma_len), hl
        jp dma_span_burst
        ENDIF

; Copy this caller's 16 letter-clusters into the ROM's one table.
; A zero cluster is an unmounted letter. Sharing is two banks naming
; the same cluster. Isolation is two banks naming different ones.
; The operational rule is one writer per file until an MP/M lock layer exists.
; drives_install. Install the caller's drive row.
; The product copies that client's 16 clusters. An all-zero row is
; copied and the call returns Z: every letter is unmounted. The shell
; bank is not a client, and that call returns NZ.
; The proof widens the 8-bit drive_map row. A BBR that is not a
; launched bank returns NZ, so it cannot inherit another row.
; Call. disk_waiter holds the TCB. Return. Z installed, NZ no row.
; Clobber. AF, BC, DE, HL.
drives_install:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        IF PRODUCT
        call bank_client
        jr nc, di_no_row
        ld c, a
        ld a, b
        ld hl, drv_seen_bbr
        cp (hl)
        jr nz, di_load
        ld a, (drv_epoch)
        ld hl, drv_seen_ep
        cp (hl)
        jr nz, di_load
        xor a
        ret
di_load:
        ld a, b
        ld (drv_seen_bbr), a
        ld a, (drv_epoch)
        ld (drv_seen_ep), a
        ld a, c
        inc a
        ld h, a
        ld l, 64
        mlt hl
        ld de, drv_tab
        add hl, de
        ld de, _cpm_dir_sclust
        ld bc, 64
        ldir
        xor a
        ret
        ELSE
        call bank_index
        jr nc, di_no_row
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
        ld (de+), a
        xor a
        ld (de+), a
        ld (de+), a
        ld (de+), a
        inc hl
        djnz di_lp
        xor a
        ret
        ENDIF

di_no_row:
        or 1
        ret

        IF PRODUCT
; drv_epoch. Bumped when the shell commits a drive row. drives_install
; skips the 64-byte copy when this byte and the waiter BBR still match
; the last install. The byte wraps after 256 commits. A wrap stores
; 0xFF in drv_seen_bbr, so the next install copies the row.
drv_epoch:      defb 0
drv_seen_bbr:   defb 0xFF
drv_seen_ep:    defb 0xFF

; xfer_waiter. Copy BC bytes at HL from the waiter bank into the
; shell bank at the same logical address. The CPU bank stays the
; shell: a BBR write here would fetch the next instruction from the
; client image. DMA0 carries the bank nibbles. Call. disk_waiter set.
; Return. Copied. Clobber. AF, BC, HL. DE kept.
xfer_waiter:
        push hl
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (dma_src_bbr), a
        pop hl
        ld a, BBR_SHELL
        ld (dma_dst_bbr), a
        jr xfer_span

; xfer_to_waiter. Copy BC bytes at HL from the shell bank into the
; waiter bank at the same logical address. The slim function 27
; publishes status and the allocation cache this way. The other
; direction would copy the caller's zeroed status over the result.
; Call. disk_waiter set. Return. Copied. Clobber. AF, BC, HL. DE kept.
xfer_to_waiter:
        push hl
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld (dma_dst_bbr), a
        pop hl
        ld a, BBR_SHELL
        ld (dma_src_bbr), a
xfer_span:
        ld (dma_src), hl
        ld (dma_dst), hl
        ld (dma_len), bc
        jp dma_span_burst

; fn_peek. Read the waiter's function and drive with no context DMA.
; Two one-byte DMAs land on the shell copies of those bytes. The
; client bank is not mapped. Call. disk_waiter set. Return. Z when
; the function is 27. Shell fn_save and bdos_drive hold the peeked
; bytes. Clobber. AF, BC, DE, HL.
fn_peek:
        ld hl, fn_save
        ld bc, 1
        call xfer_waiter
        ld hl, bdos_drive
        ld bc, 1
        call xfer_waiter
        ld a, (fn_save)
        cp 27
        ret

; alv_stat. Publish bdos_rec as the waiter's status word and fill the
; client allocation cache. The slim path never returns through
; alv_note, so this store is what lets the next function 27 hit.
; The bytes are staged in the shell stub, then DMA copies them into
; the waiter bank. The CPU bank stays the shell. A carry on the
; generation address skips the cache and still writes the status.
; Call. disk_waiter set. Shell bdos_drive holds the peeked drive.
; Return. Stored. Clobber. AF, BC, DE, HL.
alv_stat:
        ld a, (bdos_drive)
        ld e, a
        and 0x0F
        ld hl, alv_gen
        add a, l
        jr c, as_stat
        ld l, a
        ld a, (hl)
        ld d, a
        ld hl, bdos_rec
        ld (status), hl
        ld hl, status
        ld bc, 2
        call xfer_to_waiter
        ld a, e
        ld (alv_cache_drv), a
        ld a, d
        ld (alv_cache_gen), a
        ld hl, alv_cache_drv
        ld bc, 2
        jp xfer_to_waiter
as_stat:
        ld hl, bdos_rec
        ld (status), hl
        ld hl, status
        ld bc, 2
        jp xfer_to_waiter

; alv_bump_fn. Invalidate every drive's allocation cache after a
; mutating BDOS function. Function 13 stays out: it changes login,
; not the block map. A miss is safe. A hit after a real write is not.
alv_bump_fn:
        ld a, (fn_save)
        cp 16
        jr z, alv_touch
        cp 19
        jr z, alv_touch
        cp 21
        jr z, alv_touch
        cp 22
        jr z, alv_touch
        cp 23
        jr z, alv_touch
        cp 30
        jr z, alv_touch
        cp 34
        jr z, alv_touch
        cp 40
        ret nz
; alv_touch. Bump every drive generation. The byte wraps after 256
; bumps and then matches a cache that still holds 0. A wrap stores
; 0xFF in the shell alv_cache_drv and in every client copy. alv_try
; reads the client byte, misses, and the next function 27 walks.
; The bank-byte writes stay inside dma_span_burst.
alv_touch:
        ld hl, alv_gen
        ld b, 16
        ld c, 0
alv_inc:
        inc (hl)
        jr nz, alv_step
        ld c, 0xFF
alv_step:
        inc hl
        djnz alv_inc
        inc c
        ret nz
        ld a, 0xFF
        ld (alv_cache_drv), a
        ld hl, alv_cache_drv
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, 1
        ld (dma_len), hl
        ld a, BBR_SHELL
        ld (dma_src_bbr), a
        ld a, BBR_CL0
        ld b, CLIENT_N
alv_bank:
        ld (dma_dst_bbr), a
        push af
        push bc
        call dma_span_burst
        pop bc
        pop af
        add a, 0x10
        djnz alv_bank
        ret

; bank_client. Client index. BBR_CL0 is 0. The shell bank is refused.
; Call. A holds the BBR. Return. Carry and A = 0..6, or carry clear.
; Clobber. AF, BC.
bank_client:
        ld b, a
        and 0x0F
        jr nz, bk_no
        ld a, b
        sub BBR_CL0
        jr c, bk_no
        srl a
        srl a
        srl a
        srl a
        cp CLIENT_N
        jr nc, bk_no
        scf
        ret

bk_no:
        or a
        ret
        ENDIF

; A = BBR. Carry set and A = 0..3 when it is a launched bank.
; bank_index. Map a bank BBR to its drive_map row. Bank A is row 0,
; bank B row 1, bank C row 2, the spare bank row 3. Only the exact
; BBRs map: 0x91-0x9F, 0xA1-0xAF, and so on are not launched. Call.
; A holds the BBR. Return. Carry with the row, or clear for no row.
; Clobber. AF, B.
bank_index:
        ld b, a
        and 0x0F
        jr nz, bi_no
        ld a, b
        sub BBR_A
        jr c, bi_no
        srl a
        srl a
        srl a
        srl a
        cp 4
        jr nc, bi_no
        scf
        ret

bi_no:
        or a
        ret

        IF PRODUCT
; disk_ensure. Mount on the first request. The card is started here.
; A CPU reset leaves it out of SPI mode, and a sector read then fails
; closed. A missing card returns NZ and the next request tries again.
; An unknown free count is counted into the volume record. That count
; is not written to the card. Letter clusters come from the shell
; drive row. Call. Disk thread. Return. Z mounted, NZ failed.
; Clobber. AF, BC, DE, HL.
disk_ensure:
        ld a, (disk_mounted)
        cp 1
        ret z
        call sd_init
        jr nc, de_bad
        call fat_mount
        jr nc, de_bad
        ld a, (_cpm_fat_vol)
        or a
        jr z, de_bad
        ld hl, _cpm_fat_vol+28
        call _fat_getfree
        ld a, 1
        ld (disk_mounted), a
        xor a
        ret
de_bad:
        xor a
        ld (disk_mounted), a
        or 1
        ret

; drive_publish. Retired. cpm_commit stores the drv_tab row.
; drives_install copies that row. Packing drive_map over it would
; replace the card clusters for banks 1 through 4.
; Call. Unused. Return. Immediate. Clobber. None.
drive_publish:
        ret

disk_mounted:   defb 0
        ENDIF

; Launch drive rows. Row 0 is bank A, row 1 bank B, row 2 bank C,
; row 3 the spare bank. Banks A and B share A: (cluster 2) and B:
; (cluster 6); bank A's C: is cluster 9 and bank B's C: is cluster 10.
; Bank A mounts every letter D: through P: (clusters 11 through 23);
; bank B leaves P: unmounted. Bank C keeps A: and its own C: but no B:.
; The spare row mounts nothing. A zero letter denies every guarded
; function through ow_id, and the select path checks the installed row
; in disk_dispatch_call, so neither reaches the ROM.
drive_map:
        defb 2, 6, 9, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23
        defb 2, 6, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 0
        defb 2, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        defb 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

; Eight write claims. flag, owner BBR, four-byte directory cluster, 11-byte name.
; The proof workload keeps GROW and SIDE open from the grow phase; four
; slots deny the letter walk's take, five is the observed minimum, and
; eight leaves margin. Rename moves a claim instead of orphaning it, and
; FN_KILL reaps a dead bank's claims. The walk closes every file it
; makes, so the table does not grow without bound.
defc OW_N              = 8
defc OW_SZ             = 17

ow_tab:         defs OW_N * OW_SZ, 0
ow_cl:          defs 4, 0
ow_bbr:         defb 0
ow_nm:          defs 11, 0
ow_fresh:       defw 0
ow_old_held:    defb 0

; Carry set when the staged FCB names a mounted letter.
; ow_id. Identify the staged name. Resolves the FCB drive (explicit or
; current) through the installed letter table to a directory cluster.
; A zero drive byte is the current drive. That letter is written back
; into the FCB so a later close names the same directory.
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
        ld a, (bdos_fcb)
        and 0xE0
        ld c, a
        ld a, (bdos_drive)
        inc a
        and 0x1F
        or c
        ld (bdos_fcb), a
        ld a, (bdos_drive)
ow_drv:
        add a, a
        add a, a
        ld e, a
        ld d, 0
        ld hl, _cpm_dir_sclust
        add hl, de
        ld de, ow_cl
        ld bc, 4
        ldir
        ld hl, ow_cl
        ld b, 4
ow_any:
        ld a, (hl)
        or a
        jr nz, ow_name
        inc hl
        djnz ow_any
        jr ow_bad
ow_name:
        ld hl, bdos_fcb+1
        ld de, ow_nm
        ld bc, 11
        ldir
        scf
        ret

ow_bad:
        or a
        ret

; Carry set with ow_cl and ow_nm on a staged rename destination.
; ow_id_new. Identify the destination of a rename. CP/M 23 keeps the
; source drive and takes the new name from FCB+17. Call. Staged.
; Return. Carry set, or clear for an unmounted source letter.
; Clobber. AF, BC, DE, HL.
ow_id_new:
        call ow_id
        ret nc
        ld hl, bdos_fcb+17
        ld de, ow_nm
        ld bc, 11
        ldir
        scf
        ret

; Z when this bank may write. NZ denies. A new claim sets ow_fresh.
; ow_take. Take a write claim on the staged name. A second bank holding
; the name denies; the same bank may take it again. Call. Staged.
; Return. Z to write, NZ refused. Clobber. AF, BC, DE, HL.
ow_take:
        call ow_id
        jr nc, ow_no
; ow_take_key. Take a claim already staged in ow_cl, ow_nm, and ow_bbr.
; The shell uses this. ow_id is not called. Return. Z held, NZ refused.
ow_take_key:
        ld hl, 0
        ld (ow_fresh), hl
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
        ld hl, de
        ld (hl), 1
        inc hl
        ld a, (ow_bbr)
        ld (hl+), a
        ex de, hl
        ld hl, ow_cl
        ld bc, 4
        ldir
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
ow_release_key:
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
; ow_other_key. NZ when ow_bbr does not hold the staged name.
; Z when the slot is free or this bank holds it. ow_id is not called.
ow_other_key:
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

; Z when the rename ran, NZ when another bank holds either name.
; ow_rename_go. Guard BDOS 23. The old name must be free or held by
; this bank; the destination must be free or held by this bank. Run
; the ROM, then move this bank's claim from the old name to the new
; one. A refused rename leaves the old claim where it was, because the
; file still has the old name. Call. Staged FCB. Return. Z done with
; status stored, NZ deny. Clobber. AF, BC, DE, HL.
ow_rename_go:
        xor a
        ld (ow_old_held), a
        call ow_id
        jp nc, ow_no
        call ow_find
        jr z, ow_ren_dst
        inc hl
        ld a, (ow_bbr)
        cp (hl)
        jp nz, ow_no
        ld a, 1
        ld (ow_old_held), a
ow_ren_dst:
        call ow_id_new
        jp nc, ow_no
        call ow_find
        jr z, ow_ren_call
        inc hl
        ld a, (ow_bbr)
        cp (hl)
        jp nz, ow_no

ow_ren_call:
        call disk_dispatch_call
        ld hl, ROM_STATUS_FAIL
        ld de, (status)
        or a
        sbc hl, de
        ret z
        ld a, (ow_old_held)
        or a
        ret z
        call ow_release
        call ow_id_new
        ret nc
        call ow_find
        jr z, ow_ren_take
        xor a
        ret

; The held source claim was released above. That free slot is the
; one this take stores. The table cannot be full on this path.
ow_ren_take:
        ld a, d
        or e
        jp z, ow_no
        ld hl, de
        ld (hl), 1
        inc hl
        ld a, (ow_bbr)
        ld (hl+), a
        ex de, hl
        ld hl, ow_cl
        ld bc, 4
        ldir
        ld hl, ow_nm
        ld bc, 11
        ldir
        xor a
        ret

; A make or write that the ROM rejected must not keep a fresh claim.
; ow_drop_if_fail. Drop a fresh claim the ROM rejected. Compares the
; full status word with the named ROM failure, ROM_STATUS_FAIL, and
; clears a claim taken by this call when the ROM refused. Call. Status
; stored. Return. Dropped. Clobber. AF, DE, HL.
ow_drop_if_fail:
        ld hl, (status)
        ld de, ROM_STATUS_FAIL
        or a
        sbc hl, de
        jr nz, ow_drop_ok
        ld hl, (ow_fresh)
        ld a, h
        or l
        ret z
        xor a
        ld (hl), a
        ld hl, 0
        ld (ow_fresh), hl
        ret

ow_drop_ok:
        ld hl, 0
        ld (ow_fresh), hl
        ret

; A = owner BBR. Drop every claim that bank still holds. disk_reap
; calls this for a bank the kernel killed, so a dead task does not
; keep a name the next program never opened. Other banks' claims stay.
; ow_release_bank. Release one bank's claims. Walks the table and
; clears every slot owned by A. Call. A holds the owner BBR. Disk
; thread only. Return. Cleared. Clobber. AF, BC, HL.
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

; reap_tab. One slot per killable bank: the seven client banks plus
; the shell bank that the shell, the disk thread, and idle share.
; The kernel records a killed task's BBR here; disk_reap releases that
; bank's claims before the next request, so ow_tab keeps a single
; writer, the disk thread.
defc REAP_N            = CLIENT_N + 1
reap_tab:       defs REAP_N, 0

; A = BBR of a killed bank. reap_add records it for disk_reap.
; Called from sys_kill with interrupts off. Return. Recorded, or a
; duplicate ignored. A full table does not overwrite an occupied slot.
; Clobber. AF, B, E, HL.
reap_add:
        ld e, a
        ld hl, reap_tab
        ld b, REAP_N
ra_lp:
        ld a, (hl)
        or a
        jr z, ra_store
        cp e
        ret z
        inc hl
        djnz ra_lp
        ret

ra_store:
        ld a, e
        ld (hl), a
        ret

; reap_forget. A bank is being re-created. Drop a stale kill record for
; it so disk_reap cannot release the new client's claims under the old
; entry. Call. A holds the BBR. Interrupts off. Return. That entry is
; clear, or no entry matched. DE and BC are kept. Clobber. AF, HL.
reap_forget:
        push de
        push bc
        ld e, a
        ld hl, reap_tab
        ld b, REAP_N
rf_lp:
        ld a, (hl)
        cp e
        jr nz, rf_next
        ld (hl), 0
        jr rf_done
rf_next:
        inc hl
        djnz rf_lp
rf_done:
        pop bc
        pop de
        ret

; Release claims owned by banks the kernel killed. Runs at the top of
; the loop and again at disk_pulled, before ctx_pull. A wake from
; FN_ACCEPT resumes after the accept, so the second call covers the
; request that arrived while this thread was blocked. The read-and-clear
; of each slot is atomic against reap_add. Call. Disk thread. Return.
; Reaped.
; Clobber. AF, BC, DE, HL.
disk_reap:
        ld hl, reap_tab
        ld b, REAP_N
dr_lp:
        di
        ld a, (hl)
        ld (hl), 0
        ei
        or a
        jr z, dr_next
        push hl
        push bc
        call ow_release_bank
        pop bc
        pop hl
dr_next:
        inc hl
        djnz dr_lp
        ret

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
        push de
        ld de, ow_cl
        push bc
        ld b, 4
of_cl:
        ld a, (de)
        cp (hl)
        jr nz, of_nm_no
        inc de
        inc hl
        djnz of_cl
        ld de, ow_nm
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
        ld de, hl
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

        IF PRODUCT
        INCLUDE "shelljob.asm"
        ENDIF
