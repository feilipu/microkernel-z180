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
; bdos. Head at 0xE900. CALL 5 lands here. The dispatch is at 0xE906.
; C above 35 returns 0xFF. Call. C is the function. DE is the argument.
; Return. A and L hold the result. H is 0, except functions 24, 27, and 31.
; Clobber. AF, HL. The table walk keeps BC and DE.
bdos:

        jp bd_go
        defb 0, 0, 0
bd_go:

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
        defw bd_rdr
        defw bd_pun
        defw bd_lst
        defw bd_raw
        defw bd_gio
        defw bd_sio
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

; bd_out. Console out call. Sends E on the console path.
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

; bd_stat. Console status. Returns ready or not in A and L.
bd_stat:

        ld a, (3)
        ld d, a
        ld hl, sh_cstat
        call io_task
        ei
        jp bd_hl

; bd_in. Console in. Echoes through the console output path.
bd_in:

        call bd_in_ne
        push af
        call bd_putc
        pop af
        jp bd_hl

; bd_in_ne. One byte and no echo. A rotation key steps the ring.
; The shell routine tries once. This loop pulls the UART again.
bd_in_ne:

        ei
        ld a, (3)
        ld d, a
        ld hl, sh_conin
        call io_task
        jr nc, bd_in_ne
        call bank_eat
        jp c, bd_in_ne
        ei
        jp bd_hl

; bd_rdr. Reader call. A reader that is not TTY returns Ctrl-Z.
bd_rdr:

        ei
        ld a, (3)
        ld d, a
        ld hl, sh_reader
        call io_task
        jr nc, bd_rdr
        ei
        jp bd_hl

; bd_pun. Punch call. E is the byte. A punch that is not TTY drops it.
bd_pun:

        ld c, e
        jr bd_punch_c

; bd_lst. List call. E is the byte. LPT: and UL1: drop it.
bd_lst:

        ld c, e
bd_list_c:

        ld a, (3)
        ld d, a
        ld hl, sh_list
        call io_task
        ei
        jp bd_ok

; bd_punch_c. Punch with the byte in C.
bd_punch_c:

        ld a, (3)
        ld d, a
        ld hl, sh_punch
        call io_task
        ei
        jp bd_ok

; bd_gio. Read the I/O byte into A and L.
bd_gio:

        ld a, (3)
        jp bd_hl

; bd_sio. Store E into the I/O byte. A is 0.
bd_sio:

        ld a, e
        ld (3), a
        xor a
        jp bd_hl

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

; bd_putc. Send A on the console selected by the I/O byte.
; A stuck port drops its byte.
; Call. A holds the byte. Return. Sent or dropped.
; Clobber. AF. BC, DE, and HL stay.
bd_putc:

        push bc
        push de
        push hl
        ld c, a
        ld a, (3)
        ld d, a
        ld hl, sh_conout
        call io_task
        pop hl
        pop de
        pop bc
        ei
        ret

bd_drive:       defb 0
bd_user:        defb 0
bd_dmaa:        defw 0
bdos_end:

; BIOS for one CP/M bank. WBOOT sits at xx03 so LD L,n stays in
; this page. The guest copy is the copy programs call.
; $ here is the offset from ORG 0xE000, not the absolute address.
; 0x0C61 is 0xEC61. That leaves the BIOS on page 0xEF00.
; The console router follows bdos_end.
; Bytes after the router, up to the allocation vector, stay blank.

; CP/M console router. This copy runs in the mapped bank.
; The rings and the attach slots live in common RAM.
; TTY is the creator. CRT is the second port to attach.
; The I/O byte in D selects the device.
; A missing port uses the other attached port.
; The I/O byte stays as the program left it.
; Ctrl-\ detaches the port that sent it.
; 0x1B and 0x1D do not arrive here. io_feed steps the bank first.
; Call. Mapped bank. Return. To the caller. Clobber. AF, BC, DE, HL.

io_arm:

        ld a, (rx_port)
        and 1
        ld (io_tty), a
        ld a, 0xFF
        ld (io_crt), a
        xor a
        ld (cw_io), a
        ret

; sh_cstat. Console status. D holds the I/O byte. A is 0xFF or 0.
; BAT: polls TTY only. UC1 follows CRT.
sh_cstat:

        ld a, d
        and 3
        cp 2
        jr z, sc_tty
        rrca
        jr nc, sc_tty
        ld b, 1
        jr sc_go
sc_tty:

        ld b, 0
sc_go:

        call sh_pick
        jr nc, sc_no
        call sh_peek
        jr z, sc_no
        ld a, 0xFF
        ret
sc_no:

        xor a
        ret

; sh_conin. One console byte. D holds the I/O byte. Carry and A hold
; the byte, or carry is clear when the ring is empty. BAT: uses the reader.
sh_conin:

        ld a, d
        and 3
        cp 2
        jr z, sh_reader
        rrca
        jr c, ic_crt
        ld b, 0
        jr sh_take_b
ic_crt:

        ld b, 1
        jr sh_take_b

; sh_reader. Reader byte. A reader that is not TTY returns Ctrl-Z.
sh_reader:

        ld a, d
        and 0x0C
        jr z, rd_tty
        ld a, 0x1A
        scf
        ret
rd_tty:

        ld b, 0
sh_take_b:

        call sh_pick
        jp nc, tq_empty
        jp sh_take

; sh_conout. Send C. D holds the I/O byte. BAT: uses the list.
sh_conout:

        ld a, d
        and 3
        cp 2
        jr z, sh_list
        rrca
        jr c, oc_crt
        ld b, 0
        jr sh_emit
oc_crt:

        ld b, 1
        jr sh_emit

; sh_list. Send C. Bit 7 set discards the byte. CRT is the list device 01.
sh_list:

        ld a, d
        rlca
        ret c
        rlca
        jr c, il_crt
        ld b, 0
        jr sh_emit
il_crt:

        ld b, 1
        jr sh_emit

; sh_punch. Send C. A punch that is not TTY discards the byte.
sh_punch:

        ld a, d
        and 0x30
        ret nz
        ld b, 0

; sh_emit. Send C on slot B. A stuck port drops the byte.
sh_emit:

        ld a, c
        push af
        call sh_pick
        jr nc, se_drop
        ld a, c
        or a
        jr nz, se_1
        pop af
        ld c, a
        ld hl, PUT_SPIN
se_w0:

        in0 a, (STAT0)
        and STAT0_TDRE
        jr nz, se_t0
        dec hl
        ld a, h
        or l
        jr nz, se_w0
        ret
se_t0:

        ld a, c
        out0 (TDR0), a
        ret
se_1:

        pop af
        ld c, a
        ld hl, PUT_SPIN
se_w1:

        in0 a, (STAT1)
        and STAT0_TDRE
        jr nz, se_t1
        dec hl
        ld a, h
        or l
        jr nz, se_w1
        ret
se_t1:

        ld a, c
        out0 (TDR1), a
        ret
se_drop:

        pop af
        ret

; sh_pick. Slot B. C returns the port and carry is set.
; An empty slot uses the other attached port. Both empty clears carry.
; The slots and the I/O byte stay unchanged.
sh_pick:

        ld a, b
        or a
        jr nz, pk_crt
        ld a, (io_tty)
        jr pk_got
pk_crt:

        ld a, (io_crt)
pk_got:

        cp 0xFF
        jr nz, pk_ok
        ld a, b
        or a
        jr nz, pk_oth
        ld a, (io_crt)
        jr pk_alt
pk_oth:

        ld a, (io_tty)
pk_alt:

        cp 0xFF
        jr nz, pk_ok
        xor a
        ret
pk_ok:

        ld c, a
        scf
        ret

; sh_byte. B holds the byte. C holds the port. Ctrl-\ detaches.
; The first byte on an empty TTY slot attaches and is queued.
; The first byte on an empty CRT slot attaches and is not queued.
sh_byte:

        ld a, c
        and 1
        ld c, a
        ld (rx_port), a
        ld a, b
        cp 0x1C
        jr z, sh_detach
        ld a, (io_tty)
        cp 0xFF
        jr z, by_tty
        cp c
        jp z, sh_put
        ld a, (io_crt)
        cp 0xFF
        jr z, by_crt
        cp c
        ret nz
        jp sh_put
by_tty:

        ld a, c
        ld (io_tty), a
        jp sh_put
by_crt:

        ld a, c
        ld (io_crt), a
        ret

; sh_detach. C holds the port. A TTY detach promotes CRT.
sh_detach:

        ld a, (io_tty)
        cp c
        jr nz, dt_crt
        ld a, (io_crt)
        ld (io_tty), a
        ld a, 0xFF
        ld (io_crt), a
        ret
dt_crt:

        ld a, (io_crt)
        cp c
        ret nz
        ld a, 0xFF
        ld (io_crt), a
        ret

; sh_qp. C holds the port. HL returns the tail index. DE returns the buffer.
sh_qp:

        ld hl, rx_q
        ld de, rx_buf
        ld a, c
        or a
        ret z
        inc hl
        inc hl
        ld de, rx_buf+8
        ret

; sh_put. Queue B on port C. A full ring drops the byte.
sh_put:

        call sh_qp
        ld a, (hl)
        ld c, a
        inc a
        and 7
        inc hl
        cp (hl)
        dec hl
        ret z
        ld (hl), a
        ld l, c
        ld h, 0
        add hl, de
        ld (hl), b
        ret

; sh_peek. Port C. Z when that ring is empty. The byte stays queued.
sh_peek:

        call sh_qp
        ld a, (hl)
        inc hl
        cp (hl)
        ret

; sh_take. Port C. Carry and A hold the byte. Carry is clear when empty.
sh_take:

        call sh_qp
        ld a, (hl)
        inc hl
        cp (hl)
        jr z, tq_empty
        ld a, (hl)
        ld c, a
        inc a
        and 7
        ld (hl), a
        ld l, c
        ld h, 0
        add hl, de
        ld a, (hl)
        scf
        ret
tq_empty:

        or a
        ret

; hold_sp. Resume stack for this bank. cpm_load copies a zero over it.
; The word sits in the image so a BBR change stays inside this copy.
hold_sp:        defw 0

; bank_hold. Store the resume stack in the bank selected by A.
; A holds that BBR. HL holds the stack. BBR is 0 on entry.
; The routine is in the copied image, so the BBR change fetches here.
; Call. As above. Return. BBR is 0. Clobber. AF, BC.
bank_hold:

        ld c, a
        out0 (BBR), a
        ld (hold_sp), hl
        xor a
        out0 (BBR), a
        ret

; bank_held. Saved-stack test. A holds the bank BBR.
; This routine is in the copied image, so the BBR write still fetches it.
; Call. A holds BBR. Return. Z when hold_sp is zero. BBR is 0.
; Clobber. AF, HL.
bank_held:

        di
        out0 (BBR), a
        ld hl, (hold_sp)
        xor a
        out0 (BBR), a
        ei
        ld a, h
        or l
        ret

; bank_back. Resume the bank selected by A when its stack is saved.
; A holds that BBR. An empty slot returns with BBR 0.
; A saved slot maps the bank, drops the slot, and returns on that stack.
; The three pops match the pushes in bank_key.
; Call. BBR is 0. Return. Only when the slot is empty. Clobber. AF, HL.
bank_back:

        di
        ld c, a
        out0 (BBR), a
        ld hl, (hold_sp)
        ld a, h
        or l
        jr z, bb_none
        xor a
        ld (hold_sp), a
        ld (hold_sp+1), a
        ld sp, hl
        pop bc
        pop de
        pop hl
        ret
bb_none:

        xor a
        out0 (BBR), a
        ret

        IF $ > 0x0C61
                ERROR "ccp image crosses the allocation vector"
        ENDIF
        defs 0x0C61 - $, 0

bios_alv:       defs 512
bios_dph:       defw 0
                defw 0
                defw 0
                defw 0
                defw bd_rec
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

; io_task. Pull one UART byte from each port, then run HL.
; BC and DE survive the pull, so C still holds a character.
; The router is in this bank. Call. Mapped bank. Return. From HL.
io_task:

        push bc
        push de
        push hl
        call io_pull
        pop hl
        pop de
        pop bc
        jp (hl)

; io_pull. Read at most one byte from each receiver.
; The read stays in this bank. Call. Mapped bank.
; Return. Rings updated. Clobber. AF, BC, HL.
io_pull:

        di
        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, ip_1
        in0 a, (RDR0)
        ld c, 0
        call io_feed
ip_1:

        in0 a, (STAT1)
        and STAT0_RDRF
        jr z, ip_dn
        in0 a, (RDR1)
        ld c, 1
        call io_feed
ip_dn:

        ret

; io_feed. Deliver one console byte in the mapped bank.
; 0x1B and 0x1D step the bank on this stack. A move does not return.
; Any other byte, including Ctrl-\, goes to the router in this bank.
; Call. A holds the byte. C holds the port.
; Return. Only when the byte did not step the bank.
; Clobber. AF, BC, DE, HL.
io_feed:

        push af
        ld a, c
        and 1
        ld (rx_port), a
        ld c, a
        pop af
        cp 0x1B
        jr z, fd_key
        cp 0x1D
        jr z, fd_key
        ld b, a
        jp sh_byte
fd_key:

        call bank_key
        ret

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
        jp bd_list_c
        jp bd_punch_c
        jp bd_rdr
        jp bios_ret
        jp bios_sel
        jp bios_ret
        jp bios_ret
        jp bios_ret
        jp bios_io
        jp bios_io
        jp bios_lst
        jp bios_trn

; bios_out. CONOUT. Sends C on the console selected by the I/O byte.
; Call. C holds the byte. Return. Sent or dropped.
; Clobber. AF. BC, DE, and HL stay.
bios_out:

        ld a, c
        jp bd_putc

; bios_rdr. Reader stub. Not in the jump table. The table uses bd_rdr.
; Call. None. Return. A holds Ctrl-Z. Clobber. AF.
bios_rdr:

        ld a, 0x1A
        ret

; bios_ret. Unused BIOS slot. Call. None. Return. Immediate.
; Clobber. None.
bios_ret:

        ret

; bios_io. HOME and SETIO stubs. Call. None. Return. A holds 1.
; Clobber. AF.
bios_io:

        ld a, 1
        ret

; bios_lst. LISTST. Call. None. Return. A holds 0xFF. Clobber. AF.
bios_lst:

        ld a, 0xFF
        ret

; bios_trn. SECTRAN. The translation table is empty.
; Call. BC holds the sector. DE holds the table.
; Return. HL holds the same sector. Clobber. HL.
bios_trn:

        ld hl, bc
        ret

; bios_sel. SELDSK. 0xFF asks for the current drive.
; Call. C holds the drive, or 0xFF.
; Return. HL is bios_dph, or 0 when that letter has no cluster.
; Clobber. AF, BC, DE.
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
