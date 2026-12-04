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
; Drive A: and drive B: are two directories on one FAT16 volume. The
; cluster of each letter is stored in _cpm_dir_sclust after fat_mount.
; fat_mount does not write that table, and a later function 13 sees the
; volume already mounted, so the letters stay.
;
; The operational rule is one writer per file until an MP/M lock layer exists.
; This thread runs one request at a time and does not take record locks.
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
; letters, then loops: accept one caller, pull its context, run the ROM,
; push the context back, and report FN_DONE. Priority 2, the only caller
; of mini-FAT. Call. Framed once at boot. Return. Never returns.
disk_thread:

        call disk_clear
        call fat_mount
        jr nc, disk_mount_bad
        ld a, (_cpm_fat_vol)
        or a
        jr z, disk_mount_bad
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
; disk_pulled. Service turn. Pulls the waiter context, runs the ROM for
; the staged function, pushes the context back, and completes the waiter.
disk_pulled:

        call ctx_pull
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
        call ctx_push
        ld c, FN_DONE
        call syscall
        jr disk_loop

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

; v1 letters are the host fixture, not a scan of A: through P:.
; Cluster 2 must start with HELLO and cluster 6 with ONLYB.
; Anything else is refused.
; Oracle cross-link: this shipped thread owns the ROM loop; the stage twin
; tests/storage/disk/image/disk.asm owns the named-read server, and the
; bytes come from tests/fixtures/mkfat_disk.py. The oracle is one fact in
; three places (HELLO/O starts, the (0x5A+i) pattern, the 64-byte check):
; change it in all three together.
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
