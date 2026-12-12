; src/disk/shelljob.asm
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
; Product shell file work. One filesystem: this code runs on the disk
; thread and calls the linked mini-FAT. The shell and the disk thread
; share the shell bank, so a job reads dir_clus, name11, dirent, clus,
; lba, and fatent in place. ctx_pull is not used. The per-file write
; lock is ow_take_key. The shell owner is BBR_SHELL.
;
; A shell command submits one op with sh_submit and blocks in FN_DISK.
; The disk thread runs the op and completes with FN_DONE. sh_stat 0 is
; carry set on the return to the shell.

EXTERN dir_sdi
EXTERN dir_next
EXTERN dir_ptr
EXTERN get_fat
EXTERN put_fat
EXTERN create_chain
EXTERN remove_chain
EXTERN fat_sync_window
EXTERN fat_wflag

defc OP_READ            = 1
defc OP_WRITE           = 2
defc OP_INIT            = 3
defc OP_MOUNT           = 4
defc OP_FIND            = 5
defc OP_LOAD            = 6
defc OP_STORE           = 7
defc OP_GET             = 8
defc OP_PUT             = 9
defc OP_ALLOC           = 10
defc OP_FREE            = 11
defc OP_LBA             = 12
defc OP_TAKE            = 13
defc OP_DROPALL         = 14
defc OP_FORMAT          = 15
defc OP_CAP             = 16

; shell_turn. One shell job. disk_waiter is the shell. Call. Disk thread.
; Return. Never. Completes the shell and returns to disk_loop.
shell_turn:
        ld a, (sh_op)
        cp OP_READ
        jp z, st_read
        cp OP_WRITE
        jp z, st_write
        cp OP_INIT
        jp z, st_init
        cp OP_MOUNT
        jp z, st_mount
        cp OP_FIND
        jp z, st_find
        cp OP_LOAD
        jp z, st_load
        cp OP_STORE
        jp z, st_store
        cp OP_GET
        jp z, st_get
        cp OP_PUT
        jp z, st_put
        cp OP_ALLOC
        jp z, st_alloc
        cp OP_FREE
        jp z, st_free
        cp OP_LBA
        jp z, st_lba
        cp OP_TAKE
        jp z, st_take
        cp OP_DROPALL
        jp z, st_drop
        cp OP_FORMAT
        jp z, st_fmt
        cp OP_CAP
        jp z, st_cap
        jp st_bad

; st_done. Wake the shell. sh_stat is already stored. Call. Disk thread.
; Return. Never.
st_done:
        ld a, (sh_op)
        cp OP_WRITE
        jr z, st_bump
        cp OP_MOUNT
        jr z, st_bump
        cp OP_STORE
        jr z, st_bump
        cp OP_PUT
        jr z, st_bump
        cp OP_ALLOC
        jr z, st_bump
        cp OP_FREE
        jr z, st_bump
        cp OP_FORMAT
        jr nz, st_fin
st_bump:
        call alv_touch
st_fin:
        ld c, FN_DONE
        call syscall
        jp disk_loop

; st_flag. Store carry as sh_stat and wake the shell. Carry is success,
; so sh_stat 0 means the job worked. Call. Disk thread, after a body
; that returns carry. Return. Never.
st_flag:
        ld a, 1
        jr nc, st_putst
        xor a
st_putst:
        ld (sh_stat), a
        jr st_done

; st_ok. Wake the shell with sh_stat 0. Call. Disk thread.
; Return. Never.
st_ok:
        xor a
        jr st_putst

; st_bad. Wake the shell with sh_stat 1. Call. Disk thread.
; Return. Never.
st_bad:
        ld a, 1
        jr st_putst

; st_read. Read lba into secbuf. Call. Disk thread. lba set.
; Return. Never.
st_read:
        call sd_read
        jp st_flag

; st_write. Write secbuf to lba. Call. Disk thread. lba and secbuf set.
; Return. Never.
st_write:
        call sd_write
        jp st_flag

; st_init. Start the card. Call. Disk thread. Return. Never.
st_init:
        call sd_init
        jp st_flag

; st_cap. Read the card size into totsec. Call. Disk thread.
; Return. Never.
st_cap:
        call sd_capacity
        jp st_flag

; st_mount. Mount the volume once. A failed mount stays failed until
; st_fmt clears disk_mounted. Call. Disk thread. Return. Never.
st_mount:
        call disk_ensure
        jp nz, st_bad
        jp st_ok

; st_fmt. Format the card and clear the sticky mount. Call. Disk thread.
; Return. Never.
st_fmt:
        xor a
        ld (disk_mounted), a
        call format_go
        jp st_flag

; st_get. Read the FAT link of clus into fatent. Call. Disk thread.
; Return. Never.
st_get:
        ld hl, clus
        call ld4_bcde
        call get_fat
        jp nc, st_bad
        ld hl, fatent
        call st4_bcde
        jp st_ok

; st_put. Write fatent as the link of clus and sync the window.
; Call. Disk thread. Return. Never.
st_put:
        ld hl, clus
        call ld4_bcde
        ld hl, fatent
        call put_fat
        jp nc, st_bad
        call fat_sync_window
        jp st_flag

; st_alloc. Allocate one cluster. clus and clus_next receive the
; chain. Call. Disk thread. Return. Never.
st_alloc:
        ld bc, 0
        ld de, 0
        call create_chain
        jp nc, st_bad
        ld hl, clus
        call st4_bcde
        ld hl, clus_next
        call st4_bcde
        call fat_sync_window
        jp st_flag

; st_free. Free the chain at clus and sync the window.
; Call. Disk thread. Return. Never.
st_free:
        ld hl, clus
        call ld4_bcde
        call remove_chain
        jp nc, st_bad
        call fat_sync_window
        jp st_flag

; st_lba. Convert clus to a sector in lba. Call. Disk thread.
; Return. Never.
st_lba:
        ld hl, clus
        call ld4_bcde
        call clst2sect
        jp nc, st_bad
        ld hl, lba
        call st4_bcde
        jp st_ok

; st_take. Take the one-writer claim for dir_clus and name11.
; The owner is the shell. Call. Disk thread. Return. Never.
st_take:
        call stage_clus
        ld hl, name11
        call stage_nm
        call ow_take_key
        jp nz, st_bad
        jp st_ok

; st_drop. Release every claim the shell holds. Call. Disk thread.
; Return. Never.
st_drop:
        ld a, BBR_SHELL
        call ow_release_bank
        jp st_ok

; st_load. Copy the directory entry at dir_i into dirent.
; Call. Disk thread. dir_clus and dir_i set. Return. Never.
st_load:
        call dj_at
        jp nc, st_bad
        jp dj_copy

; st_find. Find name11 in the directory at dir_clus. A hit copies
; that entry and stores its index in dir_i. Call. Disk thread.
; Return. Never.
st_find:
        call dj_open
        jp nc, st_bad
        ld hl, 0
        ld (dir_i), hl
sf_lp:
        ld a, h
        cp 16
        jp nc, st_bad
        ld hl, (dir_ptr)
        ld a, (hl)
        or a
        jp z, st_bad
        cp 0xE5
        jr z, sf_next
        ld de, name11
        ld b, 11
sf_cmp:
        ld a, (de)
        cp (hl)
        jr nz, sf_next
        inc de
        inc hl
        djnz sf_cmp
        ld hl, (dir_i)
        jp dj_copy

sf_next:
        call dir_next
        jp nc, st_bad
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        jr sf_lp

; st_store. Write dirent in this turn. The name is found again here, so a
; client request between the shell's find and this store cannot move the
; slot. A new name lands in the first free slot. A deleted name uses name11.
; Call. Disk thread. Return. Never.
st_store:
        call lock_stage
        call ow_other_key
        jp nz, st_bad
        call dj_open
        jp nc, st_bad
        ld hl, 0xFFFF
        ld (ss_hole), hl
        ld hl, 0
ss_lp:
        ld a, h
        cp 16
        jp nc, st_bad
        push hl
        ld hl, (dir_ptr)
        ld a, (hl)
        or a
        jp z, ss_end
        cp 0xE5
        jp z, ss_free
        ld de, ow_nm
        ld b, 11
ss_cmp:
        ld a, (de)
        cp (hl)
        jr nz, ss_next
        inc de
        inc hl
        djnz ss_cmp
        pop hl
        jp ss_write

ss_free:
        ld de, (ss_hole)
        ld a, d
        and e
        inc a
        jr nz, ss_next
        pop hl
        ld (ss_hole), hl
        push hl
ss_next:
        pop hl
        push hl
        call dir_next
        pop hl
        jr c, ss_adv
        jp nz, st_bad
        ld a, (dirent)
        or a
        jp z, st_bad
        cp 0xE5
        jp z, st_bad
        jp ss_have

ss_adv:
        inc hl
        jp ss_lp

ss_end:
        pop hl
        ld a, (dirent)
        or a
        jp z, st_bad
        cp 0xE5
        jp z, st_bad
        ld de, (ss_hole)
        ld a, d
        and e
        inc a
        jr nz, ss_use
        ld (ss_hole), hl
        jp ss_use

ss_have:
        ld de, (ss_hole)
        ld a, d
        and e
        inc a
        jp z, st_bad
ss_use:
        ld hl, (ss_hole)
        ld (dir_i), hl
        call dj_at
        jp nc, st_bad
ss_write:
        ld de, (dir_ptr)
        ld hl, dirent
        ld bc, 32
        ldir
        ld a, 1
        ld (fat_wflag), a
        call fat_sync_window
        jp st_flag

; dj_copy. Copy the current directory entry into dirent and succeed.
; Call. Disk thread. dir_ptr set. Return. Never.
dj_copy:
        ld hl, (dir_ptr)
        ld de, dirent
        ld bc, 32
        ldir
        jp st_ok

; dj_open. Directory at dir_clus, first entry. Cluster 0 is the root.
; Call. Disk thread. Return. Carry set, dir_ptr at the entry.
; Carry clear on a miss. Clobber. AF, BC, DE, HL.
dj_open:
        ld hl, dir_clus
        call ld4_bcde
        ld hl, 0
        jp dir_sdi

; dj_at. Reopen the directory and step dir_i entries.
; dir_next clobbers HL, so the remaining count stays on the stack.
; Call. Disk thread. dir_clus and dir_i set. Return. Carry set on
; that entry. Carry clear on a miss. Clobber. AF, BC, DE, HL.
dj_at:
        call dj_open
        ret nc
        ld hl, (dir_i)
dj_at1:
        ld a, h
        or l
        scf
        ret z
        push hl
        call dir_next
        pop hl
        ret nc
        dec hl
        jr dj_at1

; sh_submit. Queue one job. A is the op. A full queue yields and retries.
; Call. Shell. Return. Carry set when the job stored sh_stat 0.
; Clobber. AF, BC.
sh_submit:
        ld (sh_op), a
sh_again:
        ld a, 0x80
        ld (fn_save), a
        ld c, FN_DISK
        call syscall
        cp 0xFF
        jr nz, sh_statc
        ld c, FN_YIELD
        call syscall
        jr sh_again

sh_statc:
        ld a, (sh_stat)
        or a
        ret nz
        scf
        ret

; claim_take. Write claim for dir_clus and name11. The shell is the owner.
; Call. Name packed. Return. Carry set when this bank holds the name.
; Clobber. AF, BC.
claim_take:
        ld a, OP_TAKE
        jp sh_submit

; claim_all_drop. Release every shell claim. Flags from the caller survive.
; Call. Shell. Return. Flags preserved. Clobber. BC. AF is restored.
claim_all_drop:
        push af
        ld a, OP_DROPALL
        call sh_submit
        pop af
        ret

; card_owner. Z when the disk thread is current. The real card body runs
; then. Any other caller submits one job.
; Call. pxCurrentTCB set. Return. Z or NZ. Clobber. AF, DE, HL.
card_owner:
        ld hl, (pxCurrentTCB)
        ld de, TCB_DISK
        or a
        sbc hl, de
        ret

; stage_clus. Copy the claim cluster into ow_cl. Four zero bytes in
; dir_clus select the FAT32 root cluster. Call. Shell bank mapped.
; Return. ow_cl set. Clobber. AF, BC, DE, HL.
stage_clus:
        ld hl, dir_clus
        ld b, 4
sc_z:
        ld a, (hl)
        or a
        jr nz, sc_dir
        inc hl
        djnz sc_z
        ld hl, _cpm_fat_vol+12
        jr sc_cp

sc_dir:
        ld hl, dir_clus
sc_cp:
        ld de, ow_cl
        ld bc, 4
        ldir
        ret

; stage_nm. Copy the 11-byte name at HL into ow_nm. The owner is
; the shell. Call. HL holds the name. Return. Staged.
; Clobber. AF, BC, DE.
stage_nm:
        ld de, ow_nm
        ld bc, 11
        ldir
        ld a, BBR_SHELL
        ld (ow_bbr), a
        ret

; lock_stage. Build the claim key for the entry about to be written.
; A wiped first byte keeps name11, which still holds the name.
; Call. dirent and dir_clus set. Return. ow_cl, ow_nm, and ow_bbr set.
; Clobber. AF, BC, DE, HL.
lock_stage:
        call stage_clus
        ld a, (dirent)
        or a
        jr z, ls_old
        cp 0xE5
        jr z, ls_old
        ld hl, dirent
        jr stage_nm

ls_old:
        ld hl, name11
        jr stage_nm

; ld4_bcde. Load the dword at HL into BCDE. E is the low byte.
; Call. HL points at the dword. Return. BCDE holds it.
; Clobber. HL, BC, DE.
ld4_bcde:
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld c, (hl)
        inc hl
        ld b, (hl)
        ret

; st4_bcde. Store BCDE at HL. E is the low byte. Call. HL points
; at the dword. Return. Stored. Clobber. HL.
st4_bcde:
        ld (hl), e
        inc hl
        ld (hl), d
        inc hl
        ld (hl), c
        inc hl
        ld (hl), b
        ret

sh_op:          defb 0
sh_stat:        defb 0
ss_hole:        defw 0xFFFF
