; src/disk/ramdisk.asm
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
; Host RAM-disk backend for mini-FAT. The disk thread's sector layer in
; this image. A write increments write_hits and then both calls write the
; LBA and a command byte to host ports; the model holds the FAT16 image
; and a sparse write overlay. Functions:
;   asm_disk_initialize - report ready at once.
;   ide_read_sector - command 1: model fills the 512-byte buffer.
;   ide_write_sector - command 2: model stores the 512-byte buffer.
; Call (sector calls). HL holds the buffer, BCDE the LBA (E low byte).
; Return. Carry set and HL advanced by 512 on success, carry clear
; (HL kept) when the model refuses. Clobber. AF, BC.

PUBLIC asm_disk_initialize
PUBLIC ide_read_sector
PUBLIC ide_write_sector

; asm_disk_initialize. Disk ready. Reports the card present at once.
; Call. Mount path. Return. HL holds 0, carry set. Clobber. HL.
asm_disk_initialize:
        ld hl, 0
        scf
        ret

        IF PRODUCT
; ide_read_sector. One sector from the CSI/O card into the caller buffer.
; The shell driver already initialised the card. Call. HL holds the
; buffer, BCDE the LBA, E low. Return. Carry set and HL advanced by 512.
; Carry clear and HL kept when the card refuses. Clobber. AF, BC, DE.
ide_read_sector:
        push hl
        call ide_lba
        call sd_read
        jr nc, ide_rd_x
        pop de
        ld hl, secbuf
        ld bc, 512
        ldir
        ex de, hl
        scf
        ret

; ide_rd_x. Card refused. Restore the caller buffer. Carry clear.
ide_rd_x:
        pop hl
        or a
        ret

; ide_write_sector. One sector from the caller buffer to the card.
; Call. HL holds the buffer, BCDE the LBA, E low. Return. Carry set and
; HL advanced by 512. Carry clear and HL kept when the card refuses.
; Clobber. AF, BC, DE.
ide_write_sector:
        push hl
        call ide_lba
        pop hl
        push hl
        ld de, secbuf
        ld bc, 512
        ldir
        call sd_write
        pop hl
        ret nc
        ld bc, 512
        add hl, bc
        scf
        ret

; ide_lba. Store BCDE into the shell LBA. E is the low byte.
; Call. BCDE holds the LBA. Return. lba set. Clobber. AF.
ide_lba:
        ld a, e
        ld (lba), a
        ld a, d
        ld (lba+1), a
        ld a, c
        ld (lba+2), a
        ld a, b
        ld (lba+3), a
        ret
        ELSE
; ide_read_sector. Named sector read. Issues command 1 with the LBA.
; Call. HL holds the buffer, BCDE the LBA. Return. Carry set on success.
ide_read_sector:
        ld a, 1
        jr ide_sector

; ide_write_sector. Named sector write. Counts the hit, then issues
; command 2 with the LBA. Call. HL holds the buffer, BCDE the LBA.
; Return. Carry set on success.
ide_write_sector:
        ld a, (write_hits)
        inc a
        ld (write_hits), a
        ld a, 2

; ide_sector. Shared command path. Writes E/D/C/B/L/H then the command,
; reads the accept flag, and advances HL by 512 on success.
ide_sector:
        push af
        ld a, e
        out (PORT_DISK_E), a
        ld a, d
        out (PORT_DISK_D), a
        ld a, c
        out (PORT_DISK_C), a
        ld a, b
        out (PORT_DISK_B), a
        ld a, l
        out (PORT_DISK_L), a
        ld a, h
        out (PORT_DISK_H), a
        pop af
        out (PORT_DISK_CMD), a
        in a, (PORT_DISK_CMD)
        or a
        ret nz
        ld bc, 512
        add hl, bc
        scf
        ret
        ENDIF
