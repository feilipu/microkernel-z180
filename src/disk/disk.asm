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

; C is the function. The handler returns to the caller of rom_go.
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

disk_thread:
        call disk_clear
        call fat_mount
        jr nc, disk_mount_bad
        ld a, (_cpm_fat_vol)
        or a
        jr z, disk_mount_bad
        call disk_letters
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
disk_reg:
        ld a, (eparam)
        ld e, a
        ld d, 0
        ld a, (fn_save)
        ld c, a
disk_rom:
        call rom_go
        ld (status), hl
        call ctx_push
        ld c, FN_DONE
        call syscall
        jr disk_loop

disk_mount_bad:
        ld e, 'M'
        jp nu_fail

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

disk_letter_bad:
        ld e, 'L'
        jp nu_fail

ctx_pull:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld c, BBR_SYSTEM
        jr ctx_dma

ctx_push:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        ld c, a
        ld a, BBR_SYSTEM

; A = source BBR, C = destination BBR. Same logical address both ways.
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
