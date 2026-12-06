; src/monitor/ccpimage.asm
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
; ROM-resident CP/M 2.2 CCP plus a console BDOS.
; The bytes are linked at 0xE000. cpm copies them into the selected bank.
; EXIT returns to the shell. Ctrl-[ and Ctrl-] rotate warm banks.
; JP 0 reloads this image.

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

        ; Resolved through the build's include path (-I$(CPM_IDE)/common),
        ; so no checkout-relative path is baked in here. The file is the
        ; CPM-IDE CP/M 2.2 CCP, unchanged.
        INCLUDE "cpm22ccp.asm"

; Console BDOS. Disk calls go to the ROM. Function 0 reloads the CCP.
; An 8-bit result is in A and in L. H is 0, except functions 24, 27, and 31.
; bdos. Dispatch on C through a 36-word table.
; C above 35 returns 0xFF. Call. C is the function. DE is the argument.
; The table walk keeps BC and DE.
bdos:

        ld a, c
        cp 36
        jr nc, bd_bad
        add a, a
        ld hl, bd_tab
        add a, l
        ld l, a
        jr nc, bd_pick
        inc h
bd_pick:

        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        jp (hl)
bd_bad:

        ld a, 0xFF
        jp bd_hl
bd_tab:

        defw ccp_warm
        defw bd_in
        defw bd_out
        defw bd_bad
        defw bd_bad
        defw bd_bad
        defw bd_raw
        defw bd_bad
        defw bd_bad
        defw bd_str
        defw bd_line
        defw bd_stat
        defw bd_ver
        defw bd_gate
        defw bd_sel
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_gate
        defw bd_drv
        defw bd_dma
        defw bd_gate
        defw bd_bad
        defw bd_bad
        defw bd_bad
        defw bd_gate
        defw bd_usr
        defw bd_gate
        defw bd_gate
        defw bd_gate

; bd_ok. Call done. Returns to the CCP with the status.
bd_ok:

        xor a
        jp bd_hl

; bd_hl. Status in A and L. H is 0. A is kept.
bd_hl:

        ld l, a
        ld h, 0
        ret

; bd_ver. Version call. Returns the 0x22 version word.
bd_ver:

        ld hl, 0x0022
        ld a, l
        ret

; bd_sel. Select drive call. Records the drive, then asks the ROM.
bd_sel:

        ld a, e
        ld (bd_drive), a
        jp bd_gate

; bd_drv. Current drive call. Returns the drive in A and L.
bd_drv:

        ld a, (bd_drive)
        jr bd_hl

; bd_usr. User number call. Records and returns it in A and L.
bd_usr:

        ld a, e
        cp 0xFF
        jr z, bd_uget
        ld (bd_user), a
        jp bd_hl
; bd_uget. User get. Returns the recorded number in A and L.
bd_uget:

        ld a, (bd_user)
        jp bd_hl

; bd_dma. Set DMA call. Records the address.
bd_dma:

        ld (bd_dmaa), de
        jp bd_ok

; bd_out. Console out call. Routes to the shell putc.
bd_out:

        ld a, e
        jp bd_putc

; bd_raw. Raw console call. Returns the byte without cooking.
bd_raw:

        ld a, e
        cp 0xFF
        jr nz, bd_out
        call bd_stat
        or a
        ret z
        jp bd_in_ne

; bd_str. Print string call. $-terminated output.
bd_str:

        ld a, (de)
        cp '$'
        ret z
        call bd_putc
        inc de
        jr bd_str

; bd_stat. Console status call. Returns ready or not.
bd_stat:

        di
        ld a, (rx_head)
        ld hl, rx_tail
        cp (hl)
        jr nz, bd_ready
        in0 a, (STAT0)
        and STAT0_RDRF
        jr nz, bd_ready
        in0 a, (STAT1)
        and STAT0_RDRF
        jr nz, bd_ready
        ei
        xor a
        jp bd_hl
; bd_ready. Ready path. Returns nonzero.
bd_ready:

        ei
        ld a, 0xFF
        jp bd_hl

; bd_in. Console in call. Reads one cooked byte.
bd_in:

        call bd_in_ne
        push af
        call bd_putc
        pop af
        jp bd_hl

; bd_in_ne. Echo and wait. Echoes and blocks for the byte.
bd_in_ne:

        call rx_take
        jr c, bd_got
        di
        call rx_take
        jr c, bd_ei
        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, bin_1
        in0 a, (RDR0)
        jr bd_ei
bin_1:

        in0 a, (STAT1)
        and STAT0_RDRF
        jr z, bd_wait
        in0 a, (RDR1)
; bd_ei. Enable around the wait. Lets the console ISR deliver.
bd_ei:

        ei
; bd_got. Byte arrived. A rotation key steps the ring.
; Any other byte returns to the caller.
bd_got:

        call bank_eat
        jp c, bd_in_ne
        jp bd_hl
; bd_wait. Console wait. Spins for the ring byte.
bd_wait:

        ei
        jr bd_in_ne

; DE = max, length, characters. CR or LF ends the line.
; bd_line. Edited line call. Line-edits with backspace.
; Ctrl-U and Ctrl-X clear the line. Call. DE holds the buffer.
; Return. Line staged. Clobber. AF, BC, DE, HL.
bd_line:

        ld a, (de)
        ld b, a
        inc de
        xor a
        ld (de), a
; bdl_lp. Line edit loop. One keystroke per pass.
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
; bdl_bs. Edit backspace. Erases one character.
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
; bdl_kill. Edit kill. Clears the line.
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
; bdl_cr. Edit done. Terminates the line.
bdl_cr:

        ld a, 0x0D
        call bd_putc
        ld a, 0x0A
        jp bd_putc

; bd_putc. CCP putc. Sends the byte on ASCI0 and ASCI1.
; Each wait is bounded. A stuck port drops its byte.
; Call. A holds the byte. Return. Sent or dropped. Preserves BC, DE, HL.
bd_putc:

        push hl
        push af
        ld hl, PUT_SPIN
; bdp_w. ASCI0 TDRE wait.
bdp_w:

        in0 a, (STAT0)
        and STAT0_TDRE
        jr nz, bdp_tx
        dec hl
        ld a, h
        or l
        jr nz, bdp_w
        jr bdp_w1
bdp_tx:

        pop af
        push af
        out0 (TDR0), a
bdp_w1:

        ld hl, PUT_SPIN
bdp_w1l:

        in0 a, (STAT1)
        and STAT0_TDRE
        jr nz, bdp_tx1
        dec hl
        ld a, h
        or l
        jr nz, bdp_w1l
        jr bdp_dn
bdp_tx1:

        pop af
        out0 (TDR1), a
        pop hl
        ret
bdp_dn:

        pop af
        pop hl
        ret

bd_drive:       defb 0
bd_user:        defb 0
bd_dmaa:        defw 0
bdos_end:

; BIOS for one CP/M bank. WBOOT sits at xx03 so LD L,n stays in
; this page. The guest copy is the copy programs call.
; $ here is the offset from ORG 0xE000, not the absolute address.
; 0x0C61 is 0xEC61. That leaves the BIOS on page 0xEF00.
        IF $ > 0x0C61
                ERROR "ccp image crosses the allocation vector"
        ENDIF
        defs 0x0C61 - $, 0

bios_alv:       defs 512
bios_dirbuf:    defs 128
bios_dph:       defw 0
                defw 0
                defw 0
                defw 0
                defw bios_dirbuf
                defw bios_dpb
                defw 0
                defw bios_alv
bios_dpb:       defw 128
                defb 4
                defb 15
                defb 0
                defw 4095
                defw 511
                defb 0
                defb 0
                defw 0
                defw 0
        IF $ > 0x0F00
                ERROR "disk parameter block crosses the BIOS"
        ENDIF
        defs 0x0F00 - $, 0

bios_base:
        jp ccp_warm
bios_wboot:
        jp ccp_warm
        jp bd_stat
        jp bd_in_ne
        jp bios_out
        jp bios_ret
        jp bios_ret
        jp bios_rdr
        jp bios_ret
        jp bios_sel
        jp bios_ret
        jp bios_ret
        jp bios_ret
        jp bios_io
        jp bios_io
        jp bios_lst
        jp bios_trn

bios_out:

        ld a, c
        jp bd_putc

bios_rdr:

        ld a, 0x1A
        ret

bios_ret:

        ret

bios_io:

        ld a, 1
        ret

bios_lst:

        ld a, 0xFF
        ret

; BC is the sector. DE is the translation table, which is empty.
bios_trn:

        ld h, b
        ld l, c
        ret

; C is the drive. 0xFF asks for the current drive.
; HL is bios_dph, or 0 when that letter has no cluster.
bios_sel:

        ld a, c
        cp 0xFF
        jr nz, bs_num
        ld a, (bd_drive)
bs_num:

        cp 16
        jr nc, bs_no
        ld b, a
        ld a, (cpm_bank)
        ld h, a
        ld l, 64
        mlt hl
        ld a, b
        add a, a
        add a, a
        ld e, a
        ld d, 0
        add hl, de
        ld de, drv_tab
        add hl, de
        push hl
        inc hl
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr nz, bs_hi
        pop hl
        ld a, (hl)
        cp 2
        jr c, bs_no
        jr bs_dph
bs_hi:

        pop hl
bs_dph:

        ld hl, bios_dph
        ret
bs_no:

        ld hl, 0
        ret

; The directory record starts here. cpm_load does not copy it.
CPM_PATH:

        IF $ + 89 > 0x1000
                ERROR "bank path crosses common RAM"
        ENDIF
        IF $ > 0x1000
                ERROR "BIOS crosses common RAM"
        ENDIF
