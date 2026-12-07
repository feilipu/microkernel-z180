; tests/storage/disk/image/disk.asm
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
; Frozen proof fixture for storage-disk.
; Stage server under proof. The shipped server is src/disk/disk.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
; Oracle cross-link: the shipped src/disk/disk.asm owns the ROM loop and
; the v1 letter check; the bytes come from tests/fixtures/mkfat_disk.py.
; The oracle is one fact in three places (HELLO/O starts, the (0x5A+i)
; pattern, the 64-byte check): change it in all three together.
;
; BANK_0 disk thread. The only caller of mini-FAT.
; A client enqueues a named read or the card-ready wait. This thread
; runs at priority 2, above the client, and blocks when the queue is
; empty. Sector bytes come from the RAM disk. The card wait uses the
; PRT tick and does not touch the volume.

EXTERN fat_mount
EXTERN _fat_dir_open
EXTERN dir_find
EXTERN clst2sect
EXTERN _cpm_fat_vol
EXTERN _cpm_dir_sclust
EXTERN fat_found_sclust
EXTERN fat_found_size

disk_thread:
        call disk_clear
        call fat_mount
        ld a, l
        ld (mount_rc), a
        jr c, disk_mounted
        in a, (PORT_GPT_PROBE)
        or a
        jr nz, disk_probe
        jr disk_mount_bad

disk_mounted:
        in a, (PORT_GPT_PROBE)
        or a
        jr nz, disk_probe
        ld a, (_cpm_fat_vol)
        ld (vol_type), a
disk_loop:
        xor a
        ld (cur_kind), a
        ld c, FN_ACCEPT
        call syscall
        or a
        jr z, disk_loop
        ld a, (cur_kind)
        cp REQ_READ
        jr z, disk_do_read
        cp REQ_TIMEOUT
        jr z, disk_do_time
        ld e, 'K'
        jp nu_fail

disk_do_read:
        call disk_read_named
        ld e, a
        ld c, FN_DONE
        call syscall
        jr disk_loop

disk_do_time:
        ld a, 1
        out (PORT_MARK), a
        ld a, (wait_preset)
        cp PRESET_WRAP
        jr z, time_wrap
        cp PRESET_EDGE
        jr z, time_edge
        jr time_snap

time_wrap:
        ld hl, TICK_WRAP
        call store_ticks
        jr time_snap

time_edge:
        ld hl, TICK_EDGE
        call store_ticks
time_snap:
        ; One snapshot. wait_ready measures from this word.
        call load_ticks
        ld (wait_base), hl
        call wait_ready
        call load_ticks
        ld de, (wait_base)
        or a
        sbc hl, de
        ld (wait_delta), hl
        ld a, 2
        out (PORT_MARK), a
        ld a, (sd_stat)
        ld e, a
        ld c, FN_DONE
        call syscall
        jr disk_loop

disk_mount_bad:
        ld e, 'M'
        jp nu_fail

; Mount-probe mode for the GPT hostile vectors. The model answers
; PORT_GPT_PROBE nonzero when the card under test is a GPT vector
; image (MK_DISK_GPT_PROBE=1). Mount already ran; report its L and
; the volume fs_type, then stop. The named read, the timeouts, and
; the client never run here, so a miss (L == 13) is PASS content,
; not a server failure. The default path above is untouched.
; Carry discipline: the IN that reads the probe port sits strictly
; after the mount's jr c on each path, because OR would clear carry.
disk_probe:
        ld a, (_cpm_fat_vol)
        ld (vol_type), a
        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_gptrc
        call puts
        ld a, (mount_rc)
        call puthex8
        ld hl, s_gptfs
        call puts
        ld a, (vol_type)
        call puthex8
        ld a, 10
        call putc
        ld hl, s_pass_probe
        call puts
        ld a, 1
        out (PORT_STOP), a
        jp proof_done

s_gptrc:        defm "GPTRC="
                defb 0
s_gptfs:        defm " FS="
                defb 0
s_pass_probe:   defm "PASS"
                defb 10, 0

; Zero the mini-FAT RAM before the first mount.
disk_clear:
        ld hl, _cpm_dir_sclust
        ld de, _cpm_dir_sclust+1
        ; FAT_BSS_BYTES is __bss_compiler_size - 1 from the link map.
        ; The block is z88dk libsrc/classic/minifat/fat_bss.asm.
        ld bc, FAT_BSS_BYTES
        ld (hl), 0
        ldir
        ret

; OUT: A = 0 and the file bytes are in file_buf. A nonzero is the
; mini-FAT miss (L) or 1 when the sector did not read.
disk_read_named:
        ld a, 3
        out (PORT_MARK), a
        ld hl, root_zero
        call _fat_dir_open
        jr nc, disk_read_bad
        ld hl, cur_name
        call dir_find
        jr nc, disk_read_miss
        ld hl, (fat_found_size+2)
        ld a, h
        or l
        jr nz, disk_read_bad
        ld hl, (fat_found_size)
        ld a, h
        or a
        jr nz, disk_read_bad
        ld a, l
        cp FILE_BYTES
        jr nz, disk_read_bad
        ld (file_n), a
        ld de, (fat_found_sclust)
        ld bc, (fat_found_sclust+2)
        call clst2sect
        jr nc, disk_read_bad
        ld hl, sector_buf
        call ide_read_sector
        jr nc, disk_read_bad
        ld hl, sector_buf
        ld de, file_buf
        ld bc, FILE_BYTES
        ldir
        ld a, 4
        out (PORT_MARK), a
        xor a
        ret

disk_read_miss:
        ld a, l
        ld (file_n), a
        ld a, 4
        out (PORT_MARK), a
        ld a, l
        or a
        ret nz
        ld a, 1
        ret

disk_read_bad:
        ld a, 4
        out (PORT_MARK), a
        ld a, 1
        ret

root_zero:      defb 0, 0, 0, 0
sector_buf:     defs 512, 0
