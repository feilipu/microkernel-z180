; Bank page zero targets for the console personality.
;
; (0001) is bios_wboot. JP 0 enters trap_dispatch. A set TRAP bit
; records the hit and returns. A clear bit falls into the CCP reload.
; z88dk-ticks does not raise TRAP or NMI. The host calls the handlers.
; Killing the one task is the drives image. This increment reloads
; the bank on a warm boot, which is what function 0 already does.

bios_boot:
        jp wboot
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

trap_dispatch:
        in0 a, (ITC)
        bit 7, a
        jp nz, trap_kill
        jp wboot

trap_kill:
        di
        in0 a, (ITC)
        and 0x7F
        out0 (ITC), a
        ld hl, trap_ok
        inc (hl)
        ei
        ret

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

bios_port:
        in0 a, (BBR)
        cp BBR_B
        ld b, 0
        ret nz
        ld b, 1
        ret

bios_do_const:
        call bios_port
        ld a, b
        or a
        jr nz, bios_const1
        ld a, (asci0RxCount)
        jr bios_constn
bios_const1:
        ld a, (asci1RxCount)
bios_constn:
        or a
        ld a, 0
        ret z
        dec a
        ret

bios_do_conin:
        call bios_port
        ld c, FN_CONIN
        jp syscall

bios_do_conout:
        ld e, c
        call bios_port
        ld c, FN_CONOUT
        jp syscall

bios_do_err:
        ld a, 1
        ret
