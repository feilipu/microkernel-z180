; ROM-resident CP/M 2.2 CCP plus a console BDOS.
; The bytes are linked at 0xE000. cpm copies them into bank 7.
; EXIT and Ctrl-^ return to the shell. JP 0 reloads this image.

PUBLIC  _cpm_iobyte
PUBLIC  _cpm_cdisk
PUBLIC  _cpm_ccp_tfcb
PUBLIC  _cpm_ccp_tbuff
PUBLIC  _cpm_ccp_tbase
PUBLIC  _cpm_bdos_fbase
PUBLIC  __Exit

defc _cpm_iobyte    = 3
defc _cpm_cdisk     = 4
defc _cpm_ccp_tfcb  = 0x5C
defc _cpm_ccp_tbuff = 0x80
defc _cpm_ccp_tbase = 0x100
defc _cpm_bdos_fbase = 5
defc __Exit         = mon_break

        SECTION rodata_lib
        ORG 0xE000

        INCLUDE "../../CPM-IDE/common/cpm22ccp.asm"

; Console BDOS. Disk calls return "not found". Function 0 reloads the CCP.
bdos:
        ld a, c
        or a
        jp z, ccp_warm
        cp 1
        jp z, bd_in
        cp 2
        jr z, bd_out
        cp 6
        jr z, bd_raw
        cp 9
        jr z, bd_str
        cp 10
        jp z, bd_line
        cp 11
        jr z, bd_stat
        cp 12
        jr z, bd_ver
        cp 13
        jr z, bd_ok
        cp 14
        jr z, bd_sel
        cp 25
        jr z, bd_drv
        cp 26
        jr z, bd_dma
        cp 32
        jr z, bd_usr
        ld a, 0xFF
        ret

bd_ok:
        xor a
        ret

bd_ver:
        ld hl, 0x0022
        ld a, l
        ret

bd_sel:
        ld a, e
        ld (bd_drive), a
bd_ok2:
        xor a
        ret

bd_drv:
        ld a, (bd_drive)
        ret

bd_usr:
        ld a, e
        cp 0xFF
        jr z, bd_uget
        ld (bd_user), a
        ret
bd_uget:
        ld a, (bd_user)
        ret

bd_dma:
        ld (bd_dmaa), de
        jr bd_ok2

bd_out:
        ld a, e
        jp bd_putc

bd_raw:
        ld a, e
        cp 0xFF
        jr nz, bd_out
        call bd_stat
        or a
        ret z
        jp bd_in_ne

bd_str:
        ld a, (de)
        cp '$'
        ret z
        push de
        call bd_putc
        pop de
        inc de
        jr bd_str

bd_stat:
        di
        ld a, (rx_head)
        ld hl, rx_tail
        cp (hl)
        jr nz, bd_ready
        in0 a, (STAT0)
        and STAT0_RDRF
        jr nz, bd_ready
        ei
        xor a
        ret
bd_ready:
        ei
        ld a, 0xFF
        ret

bd_in:
        call bd_in_ne
        push af
        call bd_putc
        pop af
        ret

bd_in_ne:
        call rx_take
        jr c, bd_got
        di
        call rx_take
        jr c, bd_ei
        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, bd_wait
        in0 a, (RDR0)
bd_ei:
        ei
bd_got:
        cp 0x1E
        jp z, mon_break
        ret
bd_wait:
        ei
        jr bd_in_ne

; DE = max, length, characters. CR or LF ends the line.
bd_line:
        ld a, (de)
        ld b, a
        inc de
        xor a
        ld (de), a
bdl_lp:
        push bc
        push de
        call bd_in_ne
        pop de
        pop bc
        cp 0x0D
        jr z, bdl_cr
        cp 0x0A
        jr z, bdl_cr
        cp 0x08
        jr z, bdl_bs
        cp 0x7F
        jr z, bdl_bs
        cp 0x15
        jr z, bdl_kill
        cp 0x18
        jr z, bdl_kill
        ld c, a
        ld a, (de)
        cp b
        jr nc, bdl_lp
        ld a, c
        call bd_putc
        ld a, (de)
        inc a
        ld (de), a
        ld h, 0
        ld l, a
        add hl, de
        ld (hl), c
        jr bdl_lp
bdl_bs:
        ld a, (de)
        or a
        jr z, bdl_lp
        dec a
        ld (de), a
        ld a, 0x08
        call bd_putc
        ld a, ' '
        call bd_putc
        ld a, 0x08
        call bd_putc
        jr bdl_lp
bdl_kill:
        ld a, (de)
        or a
        jr z, bdl_lp
        dec a
        ld (de), a
        ld a, 0x08
        call bd_putc
        ld a, ' '
        call bd_putc
        ld a, 0x08
        call bd_putc
        jr bdl_kill
bdl_cr:
        ld a, 0x0D
        call bd_putc
        ld a, 0x0A
        jp bd_putc

bd_putc:
        push bc
        push af
bdp_w:
        in0 a, (STAT0)
        and STAT0_TDRE
        jr z, bdp_w
        pop af
        out0 (TDR0), a
        pop bc
        ret

bd_drive:       defb 0
bd_user:        defb 0
bd_dmaa:        defw 0
