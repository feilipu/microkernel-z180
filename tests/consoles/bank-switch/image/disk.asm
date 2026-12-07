; tests/consoles/bank-switch/image/disk.asm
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
;
; Frozen proof fixture for consoles-bank-switch.
; Forward disk server under proof: drive_map and the one-writer table.
; Byte-frozen: entry points are documented, nothing renames or moves.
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
        jp nc, disk_mount_bad
        ld a, (_cpm_fat_vol)
        or a
        jp z, disk_mount_bad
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

disk_reg:
        ld a, (eparam)
        ld e, a
        ld d, 0
        ld a, (fn_save)
        ld c, a
disk_rom:
        call rom_go
        ld (status), hl
        ret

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

; The volume fixture is fixed. Which letter sees which directory is
; the per-bank drive map, installed on every request.
; Cluster 2 must start with HELLO and cluster 6 with ONLYB.
; Clusters 9 and 10 are empty private directories.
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
        ret

; DE = cluster. A = first byte the window must show.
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

; Copy this caller's 16 letter-clusters into the ROM's one table.
; A zero cluster is an unmounted letter. Sharing is two banks naming
; the same cluster. Isolation is two banks naming different ones.
; The operational rule is one writer per file until an MP/M lock layer exists.
drives_install:
        ld hl, (disk_waiter)
        inc hl
        inc hl
        ld a, (hl)
        call bank_index
        ret nc
        ld hl, drive_map
        add a, a
        add a, a
        add a, a
        add a, a
        ld e, a
        ld d, 0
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

; Bank 1 and bank 2 share A: (cluster 2). Each has a private C:.
; Bank 3 keeps A: so a relog can read the fixture. Letters past C
; stay unmounted. Banks 4-7 have no row in use.
drive_map:
        defb 2, 0, 10, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        defb 2, 0, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        defb 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        defs 16 * 4, 0

; Four write claims. flag, owner BBR, directory cluster, 11-byte name.
defc OW_N              = 4
defc OW_SZ             = 14

ow_tab:         defs OW_N * OW_SZ, 0
ow_cl:          defb 0
ow_bbr:         defb 0
ow_nm:          defs 11, 0
ow_fresh:       defw 0

; Carry set when the staged FCB names a mounted letter.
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
