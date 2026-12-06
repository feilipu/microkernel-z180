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

        ; Resolved through the build's include path (-I$(CPM_IDE)/common),
        ; so no checkout-relative path is baked in here. The file is the
        ; CPM-IDE CP/M 2.2 CCP, unchanged.
        INCLUDE "cpm22ccp.asm"

; Console BDOS. Disk calls go to the ROM. Function 0 reloads the CCP.
; An 8-bit result is in A and in L. H is 0, except functions 24, 27, and 31.
; bdos. Shell CCP BDOS. Serves the console, the drive, and the disk calls.
; Call. C holds the function, DE the parameter. Return. Per function.
bdos:

        ld a, c
        or a
        jp z, ccp_warm
        cp 1
        jp z, bd_in
        cp 2
        jp z, bd_out
        cp 6
        jp z, bd_raw
        cp 9
        jp z, bd_str
        cp 10
        jp z, bd_line
        cp 11
        jp z, bd_stat
        cp 12
        jr z, bd_ver
        cp 13
        jp z, bd_gate
        cp 14
        jr z, bd_sel
        cp 15
        jp z, bd_gate
        cp 16
        jp z, bd_gate
        cp 17
        jp z, bd_gate
        cp 18
        jp z, bd_gate
        cp 20
        jp z, bd_gate
        cp 24
        jp z, bd_gate
        cp 25
        jr z, bd_drv
        cp 26
        jr z, bd_dma
        cp 27
        jp z, bd_gate
        cp 31
        jp z, bd_gate
        cp 32
        jr z, bd_usr
        cp 19
        jp z, bd_gate
        cp 21
        jp z, bd_gate
        cp 22
        jp z, bd_gate
        cp 23
        jp z, bd_gate
        cp 33
        jp z, bd_gate
        cp 34
        jp z, bd_gate
        cp 35
        jp z, bd_gate
        ld a, 0xFF
        jp bd_hl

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

; bd_ok2. Drive call done. Returns the status.
bd_ok2:

        xor a
        jp bd_hl

; bd_drv. Current drive call. Returns the drive in A and L.
bd_drv:

        ld a, (bd_drive)
        jp bd_hl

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
        jr bd_ok2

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
        push de
        call bd_putc
        pop de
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
; bd_got. Byte arrived. Returns it.
bd_got:

        cp 0x1E
        jp z, mon_break
        jp bd_hl
; bd_wait. Console wait. Spins for the ring byte.
bd_wait:

        ei
        jr bd_in_ne

; DE = max, length, characters. CR or LF ends the line.
; bd_line. Edited line call. Line-edits with backspace and Ctrl-C break;
; Ctrl-C kills back to the shell. Call. DE holds the buffer. Return. Line
; staged. Clobber. AF, BC, DE, HL.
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
; bdl_kill. Edit kill. Ctrl-C breaks to the shell.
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

; BIOS for one CP/M bank. WBOOT sits at xx03 so LD L,n stays in
; this page. The guest copy is the copy programs call.
; $ here is the offset from ORG 0xE000, not the absolute address.
        IF $ > 0x0A00
                ERROR "ccp image crosses the allocation vector"
        ENDIF
        defs 0x0A00 - $, 0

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
        IF $ > 0x0D00
                ERROR "disk parameter block crosses the BIOS"
        ENDIF
        defs 0x0D00 - $, 0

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
        push af
        ld a, (cpm_bank)
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        pop af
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

        IF $ > 0x1000
                ERROR "BIOS crosses common RAM"
        ENDIF
