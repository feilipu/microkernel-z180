; tests/storage/disk/image/ramdisk.asm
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
; Stage RAM-disk backend under proof. The shipped one is src/disk/ramdisk.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host RAM-disk backend for mini-FAT.
; ide_read_sector: HL = buffer, BCDE = LBA (E LSB). Carry set and
; HL advanced by 512 on success. The bytes come from the model, which
; holds the FAT16 image outside the 64 KB bank.
; ide_write_sector returns carry clear. Writes stay deferred until
; reads are stable, and a call is counted so a mount cannot hide one.

PUBLIC asm_disk_initialize
PUBLIC ide_read_sector
PUBLIC ide_write_sector

asm_disk_initialize:
        ld hl, 0
        scf
        ret

ide_read_sector:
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
        ld a, 1
        out (PORT_DISK_CMD), a
        in a, (PORT_DISK_CMD)
        or a
        ret nz
        ld bc, 512
        add hl, bc
        scf
        ret

ide_write_sector:
        ld a, (write_hits)
        inc a
        ld (write_hits), a
        or a
        ret
