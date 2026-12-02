; Bank page zero targets. Every user bank has this copy.
;
; (0001) is bios_wboot. The BIOS base is that address minus 3.
; JP 0 and a Z180 TRAP both enter here. The TRAP bit in ITC
; separates an illegal opcode from a warm boot.
; z88dk-ticks does not raise TRAP or NMI. The host calls these
; handlers. The pin and the illegal fetch are hardware-only.

bios_boot:
        jp bios_cold
bios_wboot:
        jp trap_dispatch
bios_const:
        jp bios_do_const
bios_conin:
        jp bios_do_conin
bios_conout:
        jp bios_do_conout
bios_list:
        jp bios_do_err
bios_punch:
        jp bios_do_err
bios_reader:
        jp bios_do_err
bios_home:
        jp bios_do_err
bios_seldsk:
        jp bios_do_err
bios_settrk:
        jp bios_do_err
bios_setsec:
        jp bios_do_err
bios_setdma:
        jp bios_do_err
bios_read:
        jp bios_do_err
bios_write:
        jp bios_do_err

bios_cold:
        ld e, 'C'
        jp nu_fail

trap_dispatch:
        in0 a, (ITC)
        bit 7, a
        jp nz, trap_kill
        jp wboot

; Clear the TRAP bit and stop only this task.
trap_kill:
        di
        in0 a, (ITC)
        and 0x7F
        out0 (ITC), a
        ld a, 1
        ld (trap_ok), a
        ld c, FN_KILL
        jp syscall

nmi_land:
        push af
        ld hl, nmi_hits
        inc (hl)
        pop af
        retn

rst_land:
        push af
        ld hl, rst_hits
        inc (hl)
        pop af
        ret

; A is 00 when the console has no byte and FF when one is waiting.
; bind_port returns 0xFF once the operator has moved the console, and
; FN_CONST then yields with A = 0. The ring is not peeked from here.
bios_do_const:
        call bind_port
        ld c, FN_CONST
        jp syscall

bios_do_conin:
        call bind_port
        ld c, FN_CONIN
        jp syscall

; CP/M CONOUT passes the character in C.
bios_do_conout:
        ld e, c
        call bind_port
        ld c, FN_CONOUT
        jp syscall

; Sector and list entries have no second disk path. A is the error.
bios_do_err:
        ld a, 1
        ret
