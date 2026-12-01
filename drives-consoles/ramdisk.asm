; Host RAM-disk backend for mini-FAT.
; ide_read_sector and ide_write_sector: HL = buffer, BCDE = LBA
; (E is the low byte). Carry set and HL advanced by 512 on success.
; The model holds the FAT16 image and a sparse write overlay.

PUBLIC asm_disk_initialize
PUBLIC ide_read_sector
PUBLIC ide_write_sector

asm_disk_initialize:
        ld hl, 0
        scf
        ret

ide_read_sector:
        ld a, 1
        jr ide_sector

ide_write_sector:
        ld a, (write_hits)
        inc a
        ld (write_hits), a
        ld a, 2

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
