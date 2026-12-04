; src/monitor/monitor.asm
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
; SC131 shell. The command names follow YAZ180 yabios/main.c.
; Bank 0 is this shell. Banks 1..6 are BBR 0x90..0xE0.
; Bank 7 is BBR 0x80. BBR 0xF0 aliases common RAM and is not a bank.
; Reset and a jump to 0 land here. Ctrl-^ (0x1E) does too.
; cpm copies the ROM CCP into bank 7. exit and Ctrl-^ return here.
; Transmit is polled. asm_asci0_putc is not used.

        INCLUDE "z180.inc"
        INCLUDE "../boot/z180.inc"

        SECTION code_boot
        ORG 0

; start. Shell reset entry. Programs the register block, copies Common Area 1
; to RAM, starts PRT and polled ASCI0, prints the banner, and enters the
; prompt loop. Reset and JP 0 land here. Call. Hardware reset or break.
; Return. Never returns; loops through mon_prompt.
start:

        di
        ld a, IO_BASE
        out0 (ICR_RESET), a
        xor a
        out0 (RCR), a
        out0 (ITC), a
        ld a, OMCR_M1E
        out0 (OMCR), a
        ld a, DCNTL_SMOKE
        out0 (DCNTL), a
        ld a, CMR_X2
        out0 (CMR), a
        ld a, CCR_XTAL_X2
        out0 (CCR), a
        ld a, 0xF0
        out0 (CBAR), a
        xor a
        out0 (BBR), a
        ld hl, CA1_ORIGIN
        ld bc, 0x1000
; copy_ca1. Common Area 1 copy loop. Bounce-copies 4 KB through CBR.
copy_ca1:

        ld a, (hl)
        ld e, a
        ld a, 0xF0
        out0 (CBR), a
        ld a, e
        ld (hl), a
        xor a
        out0 (CBR), a
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, copy_ca1
        ld a, 0xF0
        out0 (CBR), a
        ld sp, STACK_TOP
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        im 2
        xor a
        out0 (TCR), a
        ld hl, PRT_RELOAD
        out0 (RLDR0L), l
        out0 (RLDR0H), h
        ld a, TCR_TIE0 | TCR_TDE0
        out0 (TCR), a
        ld a, CNTLA0_RE | CNTLA0_TE | CNTLA0_MODE_8N2
        out0 (CNTLA0), a
        ld a, CNTLB0_SS_DIV_2
        out0 (CNTLB0), a
        xor a
        out0 (STAT0), a
        ei
        ld hl, s_banner
        call put_str

; mon_prompt. Command loop. Prints the prompt, reads a line, and dispatches
; it. Call. Shell live. Return. Never returns; loops forever.
mon_prompt:

        xor a
        out0 (STAT0), a
        ld hl, s_prompt
        call put_str
        call getline
        call dispatch
        jr mon_prompt

s_banner:
        defm "SC131 yash", 10
        defm "Type help for commands.", 10
        defm "Ctrl-^ or JP 0 returns here", 10, 0
s_help_head:
        defm "SC131 yash - SC131 shell", 10
        defm "Commands:", 10
        defm "  mkb n - make bank n 1-7 warm", 10
        defm "  rmb n - clear warm lock n", 10
        defm "  cpb s d - copy bank s to d", 10
        defm "  initb n [hhhh] - enter bank n at hhhh, default 0100", 10
        defm "  loadb name n [hhhh] - load root file into bank n", 10
        defm "  saveb n name - save bank n 0100-EFFF to root file", 10
        defm "  md n hhhh - dump 16 bytes from bank n", 10
        defm "  disk - show card sectors and bytes", 10
        defm "  cpm - enter ROM CCP in bank 7", 10
        defm "  format yes - cold-format SD as FAT32", 10
        defm "  GPT card - retype yes to confirm the erase", 10
        defm "  mkcpm name - make CP/M drive tree name/A-P", 10
        defm "  xget name - receive root file by XMODEM-128", 10
        defm "  banks - list banks 1-7 as W warm or C cold", 10
        defm "  halt - print HALT and stop", 10
        defm "  help - print this listing", 10
        defm "Bank states:", 10
        defm "  W warm - initialised by mkb/loadb, ready to enter", 10
        defm "  C cold - never initialised or cleared by rmb", 10
        defm "Operation messages:", 10
        defm "  Initialised Bank: n - mkb warmed bank n", 10
        defm "  Deleted Bank: n - rmb cleared bank n", 10
        defm "  Cloned Bank: s into Bank: d - cpb copied", 10
        defm "  Cold bank - initb refused, bank not warm", 10
        defm "  cold page - initb refused, byte 0 not C3", 10
        defm "  Bank 0 refused - bank 0 is shell flash", 10
        defm "  FAT32 - format done", 10
        defm "  GPT protective MBR - erase warning, retype", 10
        defm "  format aborted - retype refused, card kept", 10
        defm "  CP/M - entering CCP in bank 7", 10
        defm "  Initialised CP/M: name - mkcpm made drive tree", 10
        defm "  exists - mkcpm refused, name taken", 10
        defm "  mkcpm name - usage, one name makes the tree", 10
        defm "  format yes - usage, second word must be yes", 10
        defm "  no disk - card missing or not ready", 10
        defm "  no FAT - card has no FAT volume", 10
        defm "  Waiting for XMODEM - xget ready, NAK starts it", 10
        defm "  bytes/sectors - count suffixes for disk and files", 10
        defm "  timeout - xget 30 NAKs without packet", 10
        defm "  cancelled - xget CAN received", 10
        defm "  Loaded - loadb/xget/saveb staged bytes", 10
        defm "  Returned - Ctrl-^ or guest break to shell", 10
        defm "  HALT - halt command stopped CPU", 10
        defm "  A> - CCP prompt in bank 7", 10
        defm "  Exiting CP/M - CCP EXIT back to shell", 10
        defm "Startup:", 10
        defm "  SC131 yash - shell banner at reset and JP 0", 10
        defm "  Ctrl-^ 0x1E or JP 0 returns here - break to shell", 10
        defm "Controls:", 10
        defm "  CR 0x0D LF 0x0A end line", 10
        defm "  BS 0x08 DEL 0x7F erase one char", 10
        defm "  SOH 0x01 EOT 0x04 ACK 0x06 NAK 0x15 CAN 0x18", 10, 0
s_prompt:
        defm 10, "> ", 0
s_back:
        defm "Returned", 10, 0
s_halt:
        defm "HALT", 10, 0
s_initb:
        defm "Initialised Bank: ", 0
s_rmb:
        defm "Deleted Bank: ", 0
s_cpb:
        defm "Cloned Bank: ", 0
s_into:
        defm " into Bank: ", 0
s_cold:
        defm "Cold bank", 10, 0
s_page:
        defm "cold page", 10, 0
s_need:
        defm "yash: expected argument", 10, 0
s_bank0:
        defm "Bank 0 refused", 10, 0
s_fmt:
        defm "FAT32", 10, 0
s_cpm:
        defm "CP/M", 10, 0
s_nofmt:
        defm "format yes (superfloppy; GPT retypes yes)", 10, 0
s_nodisk:
        defm "no disk", 10, 0
s_wait:
        defm "Waiting for XMODEM", 10, 0
s_bytes:
        defm " bytes", 10, 0
s_sectors:
        defm " sectors", 10, 0
s_nofat:
        defm "no FAT", 10, 0
s_to:
        defm "timeout", 10, 0
s_can:
        defm "cancelled", 10, 0
s_loaded:
        defm "Loaded ", 0
s_gpthaz:
        defm "GPT protective MBR. Format erases the partition table.", 10, 0
s_gptask:
        defm "Retype yes to format. Any other line aborts.", 10, 0
s_fmtno:
        defm "format aborted", 10, 0

; putc. Polled ASCI0 byte out. Saves AF, waits for TDRE, writes TDR0.
; Call. A holds the byte. Return. Sent. Clobber. AF.
putc:

        push af
; pc_w. TDRE wait. Spins until the transmitter is empty.
pc_w:

        in0 a, (STAT0)
        and STAT0_TDRE
        jr z, pc_w
        pop af
        out0 (TDR0), a
        ret

; put_str. Print a zero-terminated string. Call. HL holds the string.
; Return. Printed. Clobber. AF, HL.
put_str:

        ld a, (hl)
        or a
        ret z
        push hl
        call putc
        pop hl
        inc hl
        jr put_str

; put_hex8. Print A as two hex digits. Call. A set. Return. Printed.
put_hex8:

        push af
        rrca
        rrca
        rrca
        rrca
        call put_nib
        pop af
; put_nib. Print the low nibble of A. Call. A set. Return. Printed.
put_nib:

        and 0x0F
        add a, '0'
        cp '9'+1
        jr c, putc
        add a, 'A'-'0'-10
        jp putc

; put_dec16. Print a little-endian value as decimal. dec_num is 6 bytes in
; common RAM; C is the digit count. The last digit prints even at zero.
; Call. Value staged. Return. Printed.
put_dec16:

        xor a
        ld (pd_nz), a
        ld bc, 10000
        call pd_dig
        ld bc, 1000
        call pd_dig
        ld bc, 100
        call pd_dig
        ld bc, 10
        call pd_dig
        ld a, l
        add a, '0'
        jp putc
; pd_dig. One decimal digit step. Divides by 10, keeps the remainder.
pd_dig:

        ld a, '0'-1
; pd_l. Decimal digit loop. Emits digits down to the last.
pd_l:

        inc a
        or a
        sbc hl, bc
        jr nc, pd_l
        add hl, bc
        push hl
        cp '0'
        jr nz, pd_out
        ld a, (pd_nz)
        or a
        jr z, pd_skip
        ld a, '0'
; pd_out. Emit the digit in A plus '0'.
pd_out:

        ld (pd_nz), a
        call putc
; pd_skip. Leading-zero skip. Drops zeros before the first nonzero digit.
pd_skip:

        pop hl
        ret

; dec_num is 6 bytes, little-endian, in common RAM. C is the digit count.
; The last digit is printed even when the value is zero.
; put_dec_n. Print C bytes of dec_num as decimal. Call. C holds the count.
; Return. Printed.
put_dec_n:

        xor a
        ld (pd_nz), a
        ld b, c
; pdn_x. Digit extract. Divides the head byte by 10.
pdn_x:

        push bc
        call div10_6
        pop bc
        push af
        djnz pdn_x
        ld b, c
; pdn_p. Propagate the quotient into the next byte.
pdn_p:

        pop af
        add a, '0'
        call pd_emit
        djnz pdn_p
        ret

; pd_emit. Emit one computed digit.
pd_emit:

        cp '0'
        jr nz, pde_y
        ld a, (pd_nz)
        or a
        jr nz, pde_0
        ld a, b
        cp 1
        jr z, pde_force
        ret
; pde_force. Force the last digit. Prints even when the value is zero.
pde_force:

        ld a, '0'
; pde_y. Digit ready. Emits and continues.
pde_y:

        ld (pd_nz), a
        jp putc
; pde_0. Zero suppress. Skips leading zeros.
pde_0:

        ld a, '0'
        jp putc

; Divide the 6-byte value at dec_num by 10. A is the remainder.
; div10_6. Six-byte divide by 10. Returns quotient and remainder for the
; decimal printer. Call. dec_num staged. Return. Divided.
div10_6:

        xor a
        ld hl, dec_num+5
        ld b, 6
; d6. Divide step. One byte of the long divide.
d6:

        ld c, (hl)
        push bc
        ld b, 8
; d6b. Borrow step of the long divide.
d6b:

        sla c
        rla
        cp 10
        jr c, d6n
        sub 10
        inc c
; d6n. Next byte of the long divide.
d6n:

        djnz d6b
        ld (hl), c
        dec hl
        pop bc
        djnz d6
        ret

; put_sectors. Print the 32-bit sector count with the sectors suffix.
put_sectors:

        ld hl, dec_num
        ld de, totsec
        ld b, 4
; ps_c. Sector-count digits. Walks the four bytes.
ps_c:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz ps_c
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        ld c, 10
        jp put_dec_n

; put_bytes. Print the 32-bit byte count with the bytes suffix.
put_bytes:

        ld hl, dec_num
        ld de, totsec
        ld b, 4
; pb_c. Byte-count digits. Walks the four bytes.
pb_c:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz pb_c
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        ld b, 9
; pb_s. Byte suffix. Prints the trailing text.
pb_s:

        push bc
        ld hl, dec_num
        or a
        ld b, 6
; pb_b. Byte body. Emits one digit group.
pb_b:

        ld a, (hl)
        rla
        ld (hl), a
        inc hl
        djnz pb_b
        pop bc
        djnz pb_s
        ld c, 13
        jp put_dec_n

; getline. Read a command line with editing. Supports backspace; CR ends
; the line. Call. Shell prompt live. Return. line holds the text.
getline:

        ld hl, line
        ld (hl), 0
        ld b, 70
; gl_lp. Line edit loop. One keystroke per pass.
gl_lp:

        call getc
        cp 0x0D
        jr z, gl_end
        cp 0x0A
        jr z, gl_end
        cp 0x08
        jr z, gl_bs
        cp 0x7F
        jr z, gl_bs
        cp 0x20
        jr c, gl_lp
        ld c, a
        ld a, b
        or a
        jr z, gl_lp
        ld (hl), c
        inc hl
        ld (hl), 0
        dec b
        ld a, c
        call putc
        jr gl_lp
; gl_bs. Backspace. Erases one echoed character and one buffer byte.
gl_bs:

        ld de, line
        or a
        sbc hl, de
        jr z, gl_re
        add hl, de
        dec hl
        ld (hl), 0
        inc b
        ld a, 0x08
        call putc
        ld a, ' '
        call putc
        ld a, 0x08
        call putc
        jr gl_lp
; gl_re. Return key. Ends the line.
gl_re:

        add hl, de
        jr gl_lp
; gl_end. Line done. Terminates the buffer and returns.
gl_end:

        ld a, 0x0A
        jp putc

; getc. Polled ASCI0 byte in. Spins until RDRF, then reads RDR0.
; Call. Console idle. Return. A holds the byte. Clobber. AF.
getc:

        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, getc
        in0 a, (RDR0)
        ret

; dispatch. Command dispatch. Matches the first token against the command
; table and jumps to the handler. Unknown input reprints the prompt.
; Call. line holds the text. Return. Handled; jumps, never falls through.
dispatch:

        ld hl, line
        call skip_sp
        ld a, (hl)
        or a
        ret z
        ld de, cmd_mkb
        ld bc, s_mkb
        call cmd_is
        jp z, do_mkb
        ld de, cmd_rmb
        ld bc, s_rmbn
        call cmd_is
        jp z, do_rmb
        ld de, cmd_cpb
        ld bc, s_cpbn
        call cmd_is
        jp z, do_cpb
        ld de, cmd_initb
        ld bc, s_initn
        call cmd_is
        jp z, do_initb
        ld de, cmd_loadb
        ld bc, s_loadn
        call cmd_is
        jp z, do_loadb
        ld de, cmd_saveb
        ld bc, s_saven
        call cmd_is
        jp z, do_saveb
        ld de, cmd_md
        ld bc, s_mdn
        call cmd_is
        jp z, do_md
        ld de, cmd_disk
        ld bc, s_diskn
        call cmd_is
        jp z, do_disk
        ld de, cmd_cpm
        ld bc, s_cpmn
        call cmd_is
        jp z, do_cpm
        ld de, cmd_format
        ld bc, s_formn
        call cmd_is
        jp z, do_format
        ld de, cmd_mkcpm
        ld bc, s_mkcpn
        call cmd_is
        jp z, do_mkcpm
        ld de, cmd_xget
        ld bc, s_xgetn
        call cmd_is
        jp z, do_xget
        ld de, cmd_banks
        ld bc, s_banksn
        call cmd_is
        jp z, do_banks
        ld de, cmd_halt
        ld bc, s_haltn
        call cmd_is
        jp z, do_halt
        ld de, cmd_help
        ld bc, s_helpn
        call cmd_is
        jp z, do_help
        ld hl, s_need
        jp put_str

cmd_mkb:    defm "mkb", 0
cmd_rmb:    defm "rmb", 0
cmd_cpb:    defm "cpb", 0
cmd_initb:  defm "initb", 0
cmd_loadb:  defm "loadb", 0
cmd_saveb:  defm "saveb", 0
cmd_md:     defm "md", 0
cmd_disk:   defm "disk", 0
cmd_cpm:    defm "cpm", 0
cmd_format: defm "format", 0
cmd_mkcpm: defm "mkcpm", 0
cmd_xget:   defm "xget", 0
cmd_banks:  defm "banks", 0
cmd_halt:   defm "halt", 0
cmd_help:   defm "help", 0
s_mkb:      defb 0
s_rmbn:     defb 0
s_cpbn:     defb 0
s_initn:    defb 0
s_loadn:    defb 0
s_saven:    defb 0
s_mdn:      defb 0
s_diskn:   defb 0
s_cpmn:     defb 0
s_formn:    defb 0
s_mkcpn:    defb 0
s_xgetn:    defb 0
s_banksn:   defb 0
s_haltn:    defb 0
s_helpn:    defb 0

; HL = line, BC = unused, DE = name. Z if the word matches.
; cmd_is. Table match. Compares the token with one command name.
; Call. HL names the token, DE the table word. Return. Carry set on match.
cmd_is:

        push hl
; cm_l. Name compare loop. One byte per pass.
cm_l:

        ld a, (de)
        or a
        jr z, cm_end
        cp (hl)
        jr nz, cm_no
        inc hl
        inc de
        jr cm_l
; cm_end. Table end. The token matched nothing.
cm_end:

        ld a, (hl)
        or a
        jr z, cm_yes
        cp ' '
        jr z, cm_yes
; cm_no. No match on this row. Advances to the next table entry.
cm_no:

        pop hl
        ld a, 1
        or a
        ret
; cm_yes. Match. Jumps to the row handler.
cm_yes:

        pop de
        xor a
        ret

; skip_sp. Skip spaces. Advances past blanks to the token.
skip_sp:

        ld a, (hl)
        cp ' '
        ret nz
        inc hl
        jr skip_sp

; Next token after HL. HL left on it. NC if none.
; next_tok. Next token. Isolates the next whitespace-ended word in line.
; Call. HL points into line. Return. Carry set with HL at the token,
; clear when no token remains.
next_tok:

        ld a, (hl)
        or a
        jr z, nt_no
        cp ' '
        jr z, nt_sp
        inc hl
        jr next_tok
; nt_sp. Token skip. Past blanks to the word start.
nt_sp:

        call skip_sp
        ld a, (hl)
        or a
        jr z, nt_no
        scf
        ret
; nt_no. No token. Returns clear.
nt_no:

        or a
        ret

; A = bank 1..7 and C = BBR. NC on a bad token.
; parse_bank. Bank argument. Parses one ASCII digit; 1-6 map to
; BBR 0x90-0xE0, 7 is system RAM. Bank 0 and bank 7's common alias are
; refused. Call. Token staged. Return. Carry set with A the bank and
; C the BBR; clear on refusal. The add that builds BBR would leave the
; number in A, so parse_bank keeps the bank number for the message.
parse_bank:

        ld a, (hl)
        cp '1'
        ret c
        cp '8'
        jr nc, pb_no
        sub '0'
        push af
        inc hl
        ld a, (hl)
        or a
        jr z, pb_ok
        cp ' '
        jr nz, pb_pop
; pb_ok. Bank parsed. Returns the bank and BBR.
pb_ok:

        pop af
        cp 7
        jr z, pb_7
        push af
        ld b, a
        ld a, 0x80
; pb_add. BBR build. Adds the stride to the base.
pb_add:

        add a, 0x10
        djnz pb_add
        ld c, a
        pop af
        scf
        ret
; pb_7. Bank 7. Maps to system RAM.
pb_7:

        ld c, 0x80
        ld a, 7
        scf
        ret
; pb_pop. Restore the token pointer and return parsed.
pb_pop:

        pop af
; pb_no. Refusal. Bank 0 or out of range; returns clear.
pb_no:

        or a
        ret

; HL = hex in HL. C if at least one digit. Stops on a non-hex.
; parse_hex. Hex argument. Parses up to four hex digits into HL.
; Call. Token staged. Return. Carry set with HL the value; clear on
; garbage. Clobber. AF, BC, DE, HL.
parse_hex:

        ld de, 0
        ld b, 0
; ph_l. Hex digit loop. One digit per pass.
ph_l:

        ld a, (hl)
        or a
        jr z, ph_done
        cp ' '
        jr z, ph_done
        cp 'a'
        jr c, ph_d
        cp 'z'+1
        jr nc, ph_d
        sub 0x20
; ph_d. Digit accumulate. Shifts HL and adds the nibble.
ph_d:

        cp '0'
        jr c, ph_bad
        cp '9'+1
        jr c, ph_dig
        cp 'A'
        jr c, ph_bad
        cp 'F'+1
        jr nc, ph_bad
        sub 'A'-10
        jr ph_got
; ph_dig. Nibble value. Converts ASCII to 0-15.
ph_dig:

        sub '0'
; ph_got. Digit kept. Stores the nibble and continues.
ph_got:

        push af
        ld a, e
        sla e
        rl d
        sla e
        rl d
        sla e
        rl d
        sla e
        rl d
        pop af
        or e
        ld e, a
        inc b
        inc hl
        jr ph_l
; ph_done. Hex done. Returns the parsed value.
ph_done:

        ld a, b
        or a
        jr z, ph_bad
        ex de, hl
        scf
        ret
; ph_bad. Hex garbage. Returns clear.
ph_bad:

        or a
        ret

; do_help. help command. Prints the full command, state, message,
; startup, and control listing. Call. Shell. Return. Printed.
do_help:

        ld hl, s_help_head
        jp put_str

; do_halt. halt command. Prints HALT and halts the CPU. Call. Shell.
; Return. Never.
do_halt:

        ld hl, s_halt
        call put_str
        jp mon_done

; do_banks. banks command. Lists the lock state of banks 1-7.
do_banks:

        ld b, 1
; db_l. Bank row loop. One row per bank.
db_l:

        ld a, b
        add a, '0'
        call putc
        ld a, ' '
        call putc
        ld e, b
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld a, (hl)
        or a
        jr z, db_c
        ld a, 'W'
        jr db_p
; db_c. Cold row. Marks an uninitialised bank.
db_c:

        ld a, 'C'
; db_p. Print the row. Emits the bank number and lock byte.
db_p:

        call putc
        ld a, 0x0A
        call putc
        inc b
        ld a, b
        cp 8
        jr c, db_l
        ret

; do_mkb. mkb command. Writes the page-zero template into the named bank
; and locks it. Call. line holds 'mkb N'. Return. Bank initialised,
; 'Initialised Bank: N' printed, or the refusal text.
do_mkb:

        ld hl, line
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld (arg_bank), a
        ld a, c
        ld (arg_bbr), a
        ld hl, page0_template
        ld de, secbuf
        ld bc, 256
        ldir
        ld hl, 0
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (arg_bbr)
        ld c, a
        call copy_to_bank
        ld a, (arg_bank)
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld (hl), 1
        ld hl, s_initb
        call put_str
        ld a, (arg_bank)
        add a, '0'
        call putc
        ld a, 0x0A
        jp putc

; do_need. Missing argument. Prints the usage text.
do_need:

        ld hl, s_need
        jp put_str

; do_b0. Bank 0 refused. Prints the refusal text.
do_b0:

        ld hl, s_bank0
        jp put_str

; do_rmb. rmb command. Clears the warm lock only. Call. line holds
; 'rmb N'. Return. Unlocked, 'Deleted Bank: N' printed.
do_rmb:

        ld hl, line
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld (hl), 0
        push af
        ld hl, s_rmb
        call put_str
        pop af
        add a, '0'
        call putc
        ld a, 0x0A
        jp putc

; do_cpb. cpb command. Copies 0x0000-0xEFFF and the lock to another bank,
; refusing a copy onto itself. Call. line holds 'cpb A B'. Return. Cloned,
; 'Cloned Bank: A into Bank: B' printed.
do_cpb:

        ld hl, line
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld (arg_bank), a
        ld a, c
        ld (arg_bbr), a
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld b, a
        ld a, (arg_bank)
        cp b
        jp z, do_need
        ld a, b
        ld (arg_bank2), a
        ld a, c
        ld (arg_bbr2), a
        ld hl, 0
; cp_loop. Bank copy loop. 256-byte chunks through secbuf between banks.
cp_loop:

        push hl
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (arg_bbr)
        ld c, a
        call copy_from_bank
        pop hl
        push hl
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (arg_bbr2)
        ld c, a
        call copy_to_bank
        pop hl
        ld de, 256
        add hl, de
        ld a, h
        cp 0xF0
        jr c, cp_loop
        ld a, (arg_bank)
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld a, (hl)
        push af
        ld a, (arg_bank2)
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        pop af
        ld (hl), a
        ld hl, s_cpb
        call put_str
        ld a, (arg_bank)
        add a, '0'
        call putc
        ld hl, s_into
        call put_str
        ld a, (arg_bank2)
        add a, '0'
        call putc
        ld a, 0x0A
        jp putc

; do_initb. initb command. Switches BBR from common code, loads SP from
; 0x0035, sets receive interrupt enable, enables interrupts, and jumps to
; the guest. Call. line holds 'initb N'. Return. Never; enters the bank.
do_initb:

        ld hl, line
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld (arg_bank), a
        ld a, c
        ld (arg_bbr), a
        ld de, 0x0100
        call next_tok
        jr nc, di_go
        call parse_hex
        jp nc, do_need
        ex de, hl
; di_go. Guest entry. Jumps with the bank mapped and SP loaded.
di_go:

        ld (arg_org), de
        ld a, (arg_bank)
        ld c, a
        ld b, 0
        ld hl, bank_lock
        add hl, bc
        ld a, (hl)
        or a
        jp z, di_cold
        ld hl, 0
        ld de, one_byte
        ld bc, 1
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (arg_bbr)
        ld c, a
        call copy_from_bank
        ld a, (one_byte)
        cp 0xC3
        jp nz, di_page
        ld hl, (arg_org)
        ld a, (arg_bbr)
        ld c, a
        jp bank_go
; di_cold. Cold bank. The bank was never initialised; refuses.
di_cold:

        ld hl, s_cold
        jp put_str
; di_page. Cold page. The bank entry is not the template; refuses.
di_page:

        ld hl, s_page
        jp put_str

; do_md. md command. Dumps 256 bytes from the named bank and offset.
; Call. line holds 'md B OOOO'. Return. Dump printed.
do_md:

        ld hl, line
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld a, c
        ld (arg_bbr), a
        call next_tok
        jp nc, do_need
        call parse_hex
        jp nc, do_need
        ld de, secbuf
        ld bc, 16
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (arg_bbr)
        ld c, a
        call copy_from_bank
        ld hl, secbuf
        ld b, 16
; md_p. Dump row. Prints one 16-byte row as hex and ASCII.
md_p:

        ld a, (hl)
        call put_hex8
        inc hl
        ld a, ' '
        call putc
        djnz md_p
        ld a, 0x0A
        jp putc

; do_disk. disk command. Prints the card geometry: sectors and bytes.
do_disk:

        call sd_init
        jp nc, fmt_nd
        call sd_capacity
        jp nc, fmt_nd
        jp disk_show

; do_cpm. cpm command. Copies the ROM CCP into bank 7 and enters it via
; bank_go; exit and Ctrl-^ return here. Call. Shell. Return. On guest exit.
do_cpm:

        ld hl, s_cpm
        call put_str
        jp ccp_warm

; do_format. format command. Formats the card FAT32 on 'format yes'; bare
; 'format' prints the usage text. A protective-MBR card runs the fmt_guard
; retype gate before any write; a refused gate prints its reason line and
; returns with the card untouched. Call. Shell. Return. Formatted.
do_format:

        ld hl, line
        call next_tok
        jr nc, fmt_usage
        ld de, s_yes
        call cmd_is
        jr nz, fmt_usage
        call sd_init
        jp nc, fmt_nd
        call sd_capacity
        jp nc, fmt_nd
        call fmt_guard
        jp nc, fmt_gate
        call format_go
        jp nc, fmt_nd
        ld hl, s_fmt
        jp put_str
; fmt_nd. Format refused. The card was missing or not ready.
fmt_nd:

        ld hl, s_nodisk
        jp put_str
; fmt_gate. Gate refused. fmt_guard already printed the reason line.
fmt_gate:

        ret
; fmt_usage. Format usage. Prints the confirmation text.
fmt_usage:

        ld hl, s_nofmt
        jp put_str

s_yes:  defm "yes", 0

; do_mkcpm. mkcpm command. Makes the name11 drive tree: the named root
; directory populated with A through P subdirectories. Call. line holds
; 'mkcpm NAME'. Return. Tree made and reported, or the refusal text.
do_mkcpm:

        ld hl, line
        call next_tok
        jp nc, mkc_usage
        push hl
        ex de, hl
        call name_pack
        jp nc, mkc_need
        ld a, (vol_ok)
        or a
        jr z, mkc_nd
        call mk_cpm_tree
        jr nc, mkc_taken
        ld hl, s_mkcp
        call put_str
        pop hl
; mkc_name. Name echo. Prints the token to the space.
mkc_name:

        ld a, (hl)
        or a
        jr z, mkc_done
        cp ' '
        jr z, mkc_done
        call putc
        inc hl
        jr mkc_name
; mkc_done. Tree reported. Prints the line end.
mkc_done:

        ld a, 0x0A
        jp putc
; mkc_need. Bad name. Drops the token and prints the usage text.
mkc_need:

        pop hl
        ld hl, s_need
        jp put_str
; mkc_taken. Name taken. Drops the token; the directory already exists.
mkc_taken:

        pop hl
        ld hl, s_mktaken
        jp put_str
; mkc_nd. Card refused. Drops the token; volume or tree write failed.
mkc_nd:

        pop hl
        ld hl, s_nodisk
        jp put_str
; mkc_usage. Usage. Prints the confirmation text.
mkc_usage:

        ld hl, s_mkuse
        jp put_str

s_mkuse:  defm "mkcpm name (drive tree name/A-P)", 10, 0
s_mkcp:   defm "Initialised CP/M: ", 0
s_mktaken: defm "exists", 10, 0

; do_xget. xget command. Receives one file by XMODEM into the named bank
; at 0x0100. Timeouts, cancellations, and overruns print their text and
; abort. Call. line holds 'xget N'. Return. Received and 'Loaded N bytes'.
do_xget:

        ld hl, line
        call next_tok
        jp nc, do_need
        ex de, hl
        call name_pack
        jp nc, do_need
        ld a, (vol_ok)
        or a
        jp z, fmt_nd
        call file_begin
        jp nc, fmt_nd
        ld hl, s_wait
        call put_str
        ld a, 0x15
        call putc
        ld a, 1
        ld (xm_expect), a
        ld b, 30
; xg_wait. XMODEM wait. Sends NAK until the first packet or timeout.
xg_wait:

        push bc
        call xm_getc
        pop bc
        jr nc, xg_nak
        cp 0x04
        jr z, xg_eot
        cp 0x18
        jr z, xg_can
        cp 0x01
        jr nz, xg_wait
        call xm_packet
        jr nc, xg_nak
        or a
        jr nz, xg_ack
        call xm_save
        jp nc, fmt_nd
        ld hl, xm_expect
        inc (hl)
; xg_ack. Packet accepted. ACKs and stores the 128 bytes.
xg_ack:

        ld a, 0x06
        call putc
        ld b, 30
        jr xg_wait
; xg_nak. Packet bad. NAKs for a retry.
xg_nak:

        djnz xg_retry
        ld hl, s_to
        jp put_str
; xg_retry. Retry limit. Too many NAKs aborts the transfer.
xg_retry:

        ld a, 0x15
        call putc
        jr xg_wait
; xg_can. Cancelled. CAN bytes abort the transfer.
xg_can:

        ld hl, s_can
        jp put_str
; xg_eot. End of transfer. ACKs EOT and closes.
xg_eot:

        ld a, 0x06
        call putc
        call file_end
        jp nc, fmt_nd
        ld hl, (file_size)
        call put_dec16
        ld hl, s_bytes
        jp put_str

; C and A=0 new, A=1 duplicate. NC bad.
; xm_packet. Packet read. Collects 133 bytes with a one-second watchdog.
xm_packet:

        call xm_getc
        ret nc
        ld c, a
        call xm_getc
        ret nc
        xor c
        cp 0xFF
        jr nz, xm_bad
        ld hl, xm_pkt
        ld b, 128
        ld e, 0
; xmp_d. Packet data. One byte per pass with timeout.
xmp_d:

        push bc
        call xm_getc
        pop bc
        jr nc, xm_bad
        ld (hl), a
        add a, e
        ld e, a
        inc hl
        djnz xmp_d
        push de
        call xm_getc
        pop de
        jr nc, xm_bad
        cp e
        jr nz, xm_bad
        ld a, c
        ld hl, xm_expect
        cp (hl)
        jr z, xm_new
        dec a
        cp (hl)
        jr z, xm_dup
; xm_bad. Bad packet. Wrong sequence or checksum; NAK.
xm_bad:

        or a
        ret
; xm_new. New packet. In-sequence data; stores it.
xm_new:

        xor a
        scf
        ret
; xm_dup. Duplicate packet. ACKs without storing.
xm_dup:

        ld a, 1
        scf
        ret

; xm_save. Store the packet. Copies 128 bytes to the bank image.
xm_save:

        ld hl, xm_pkt
        ld b, 128
; xms_l. Store loop. One byte per pass.
xms_l:

        push bc
        ld a, (hl)
        push hl
        call file_putc
        pop hl
        pop bc
        ret nc
        inc hl
        djnz xms_l
        scf
        ret

; One second, then NC. arm_ticks uses HL, so the caller's HL stays.
; xm_getc. Timed byte in. One-second watchdog per byte.
xm_getc:

        push hl
        push de
        ld de, SD_TICKS_1S
        call arm_ticks
; xmg. Getc poll. Spins on RDRF with the watchdog running.
xmg:

        call armed_up
        jr c, xmg_to
        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, xmg
        in0 a, (RDR0)
        pop de
        pop hl
        scf
        ret
; xmg_to. Getc timeout. The watchdog fired; aborts.
xmg_to:

        pop de
        pop hl
        or a
        ret

; do_loadb. loadb command. Loads 128 bytes from the card file into the
; named bank and enters it. Call. line holds 'loadb N'. Return. Entered.
do_loadb:

        ld hl, line
        call next_tok
        jp nc, do_need
        ex de, hl
        call name_pack
        jp nc, do_need
        ex de, hl
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld (arg_bank), a
        ld a, c
        ld (arg_bbr), a
        ld de, 0x0100
        call next_tok
        jr nc, ld_go
        call parse_hex
        jp nc, do_need
        ld a, h
        cp 0x01
        jp c, do_need
        cp 0xF0
        jp nc, do_need
        ex de, hl
; ld_go. Loaded image entry. Jumps to the bank at 0x0100.
ld_go:

        ex de, hl
        ld a, (arg_bbr)
        ld c, a
        call file_load
        jp nc, fmt_nd
        ld a, (arg_bank)
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld (hl), 1
        ld hl, s_loaded
        call put_str
        ld hl, (file_size)
        call put_dec16
        ld hl, s_bytes
        jp put_str

; do_saveb. saveb command. Saves 128 bytes from the named bank to HELLO.
; Call. line holds 'saveb N'. Return. Stored and reported.
do_saveb:

        ld hl, line
        call next_tok
        jp nc, do_need
        call parse_bank
        jp nc, do_b0
        ld (arg_bank), a
        ld a, c
        ld (arg_bbr), a
        call next_tok
        jp nc, do_need
        ex de, hl
        call name_pack
        jp nc, do_need
        call file_begin
        jp nc, fmt_nd
        ld hl, 0x0100
        ld de, 0xEF00
; sv_l. Save loop. Stages the 128 bytes for the write.
sv_l:

        push hl
        push de
        ld de, one_byte
        ld bc, 1
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (arg_bbr)
        ld c, a
        call copy_from_bank
        ld a, (one_byte)
        call file_putc
        jr nc, sv_bad
        pop de
        pop hl
        inc hl
        dec de
        ld a, d
        or e
        jr nz, sv_l
        call file_end
        jp nc, fmt_nd
        ld hl, s_loaded
        call put_str
        ld hl, 0xEF00
        call put_dec16
        ld hl, s_bytes
        jp put_str
; sv_bad. Save failed. Prints the error text.
sv_bad:

        pop de
        pop hl
        jp fmt_nd

        INCLUDE "disk.asm"
        INCLUDE "fatfile.asm"

; page0_template. Guest page-zero template. mkb copies 256 bytes.
; 0x0000 is JP mon_break. 0x0005 is JP bdos_unready. The word at
; 0x0035 is 0xF000. bank_go loads SP from that word. The JPs after
; 0x0005 are packed. They are not on the RST boundaries.
page0_template:

        jp mon_break
        nop
        nop
        jp bdos_unready
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        jp mon_break
        defw 0xF000
        defs 256-0x37
page0_pad_end:

IF page0_pad_end - page0_template != 256
        ERROR "page0 template is not 256 bytes"
ENDIF

        SECTION code_common
        ORG 0xF000

; C = BBR, HL = dest in that bank, DE = source, copy_n = count.
; Restores BBR 0.
; copy_to_bank. Copy secbuf to a bank. Copies copy_n bytes at the bank's
; 0x0000. Call. C holds the BBR, copy_n the length. Return. Copied.
copy_to_bank:

        di
        ld a, c
        out0 (BBR), a
; ct_lp. Copy-out loop. 256 bytes per pass through secbuf.
ct_lp:

        ld a, (copy_n)
        ld b, a
        ld a, (copy_n+1)
        or b
        jr z, ct_dn
        ld a, (de)
        ld (hl), a
        inc de
        inc hl
        push hl
        ld hl, (copy_n)
        dec hl
        ld (copy_n), hl
        pop hl
        jr ct_lp
; ct_dn. Copy-out done. Returns to the caller.
ct_dn:

        xor a
        out0 (BBR), a
        ei
        ret

; C = BBR, HL = source in that bank, DE = dest, copy_n = count.
; copy_from_bank. Copy a bank to secbuf. Copies copy_n bytes from the
; bank's 0x0000. Return. Staged.
copy_from_bank:

        di
        ld a, c
        out0 (BBR), a
; cf_lp. Copy-in loop. 256 bytes per pass.
cf_lp:

        ld a, (copy_n)
        ld b, a
        ld a, (copy_n+1)
        or b
        jr z, cf_dn
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        push hl
        ld hl, (copy_n)
        dec hl
        ld (copy_n), hl
        pop hl
        jr cf_lp
; cf_dn. Copy-in done. Returns to the caller.
cf_dn:

        xor a
        out0 (BBR), a
        ei
        ret

; C = BBR, HL = address in that bank. Does not return.
; bank_go. Enter a bank. Assumes the bank holds the template; a cold bank
; or a cold page refuses. Call. C holds the BBR. Return. Never on entry;
; returns here on guest break.
bank_go:

        di
        ld a, c
        out0 (BBR), a
        ld sp, (0x0035)
        ld a, STAT0_RIE
        out0 (STAT0), a
        ei
        jp (hl)

; Copy the ROM CCP into bank 7 and enter it with C = 0.
; ccp_warm. CCP warm entry. Enters the ROM CCP copy in bank 7.
; Reloads on JP 0, on BDOS function 0, and on TPA return: cpm_load
; copies the ROM image, ccp_patch rewrites the DRI return JP to this
; entry, and cpm_page0 plants page zero. Call. Bank 7 staged.
; Return. On CCP exit.
ccp_warm:

        di
        ld sp, STACK_TOP
        call cpm_load
        call ccp_patch
        call cpm_page0
        xor a
        ld (rx_head), a
        ld (rx_tail), a
        ld hl, bank_lock+7
        ld (hl), 1
        ld a, 0x80
        out0 (BBR), a
        ld a, STAT0_RIE
        out0 (STAT0), a
        ei
        ld c, 0
        jp 0xE000

; cpm_load. Load the ROM CCP into bank 7. Copies ccpimage into the bank
; and frames it at 0x0100. Call. Shell. Return. Staged.
cpm_load:

        ld hl, 0xE000
; cl_lp. CCP copy loop. 256 bytes per pass.
cl_lp:

        push hl
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld c, a
        call copy_from_bank
        pop hl
        push hl
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld c, 0x80
        call copy_to_bank
        pop hl
        ld de, 256
        add hl, de
        ld a, h
        cp 0xF0
        jr c, cl_lp
        ret

; ccp_patch. Patch the bank-7 CCP copy so a TPA return reloads.
; The DRI CCP does CALL 0100 then JP CMMND1 on return; that return
; would continue with a possibly overwritten CCP. Overwrite that JP
; (at 0xE75A, the JP after CALL TBASE/MOVECD/DSKSEL in cpm22ccp.asm)
; with JP ccp_warm, so every return reloads CCP, page zero, and BDOS
; state. cpm_load copies the unpatched ROM image first; this patch
; runs after every load so the next return also reloads. Call. Bank 0
; mapped. Return. Patched. Clobber. AF, DE, HL.
ccp_patch:

        di
        ld a, 0x80
        out0 (BBR), a
        ld hl, 0xE75A
        ld (hl), 0xC3
        inc hl
        ld de, ccp_warm
        ld (hl), e
        inc hl
        ld (hl), d
        xor a
        out0 (BBR), a
        ei
        ret

; cpm_page0. Plant the CCP page zero in bank 7. Writes the template with
; the CCP break entry. Call. Bank 7 mapped. Return. Planted.
cpm_page0:

        ld hl, secbuf
        ld de, secbuf+1
        ld bc, 255
        ld (hl), 0
        ldir
        ld hl, secbuf
        ld (hl), 0xC3
        inc hl
        ld de, ccp_warm
        ld (hl), e
        inc hl
        ld (hl), d
        ld hl, secbuf+5
        ld (hl), 0xC3
        inc hl
        ld de, bdos
        ld (hl), e
        inc hl
        ld (hl), d
        ld hl, 0xF000
        ld (secbuf+0x35), hl
        ld hl, 0
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld c, 0x80
        jp copy_to_bank

; C if the ring held a byte.
; rx_take. Console take for the shell. Reads the ring without blocking;
; Ctrl-^ (0x1E) in the ASCI0 service routine jumps to the shell without
; returning instead. Call. Shell input. Return. A holds the byte or Z when
; the ring is empty.
rx_take:

        ld a, (rx_head)
        ld hl, rx_tail
        cp (hl)
        jr z, rx_empty
        ld e, a
        inc a
        and 15
        ld (rx_head), a
        ld hl, rx_buf
        ld d, 0
        add hl, de
        ld a, (hl)
        scf
        ret
; rx_empty. Ring empty. Returns Z for the shell loop.
rx_empty:

        or a
        ret

; rx_put. Ring store. Queues the byte for the shell reader.
rx_put:

        push bc
        push de
        push hl
        ld c, a
        ld a, (rx_tail)
        ld e, a
        inc a
        and 15
        ld hl, rx_head
        cp (hl)
        jr z, rx_drop
        ld (rx_tail), a
        ld hl, rx_buf
        ld d, 0
        add hl, de
        ld (hl), c
; rx_drop. Ring full. Discards the byte and counts the drop.
rx_drop:

        pop hl
        pop de
        pop bc
        ret

; bdos_unready. Guest BDOS trap. CALL 5 in a guest returns 0xFF at once;
; there is no BDOS and no CCP in this image. Call. Guest CALL 5.
; Return. A holds 0xFF. Clobber. AF.
bdos_unready:

        ld a, 0xFF
        ret

; mon_break. Shell break entry. Ctrl-^ or a guest break lands here, then
; prints 'Returned' and returns to the prompt loop. Call. Break event.
; Return. To mon_prompt.
mon_break:

        di
        xor a
        out0 (STAT0), a
        out0 (BBR), a
        ld sp, STACK_TOP
        ld hl, s_back
        call put_str
        jp mon_prompt

; prt0_isr. Shell tick stub. Counts the tick for the XMODEM watchdog.
; Call. Hardware interrupt. Return. reti. Clobber. AF.
prt0_isr:

        push af
        push hl
        in0 a, (TCR)
        in0 a, (TMDR0L)
        ld hl, tick_count
        inc (hl)
        jr nz, prt_out
        inc hl
        inc (hl)
; prt_out. Tick exit. Common ISR return.
prt_out:

        pop hl
        pop af
        ei
        reti

; asci0_isr. Shell console stub. Stores the byte for rx_take; Ctrl-^
; breaks to the shell. Call. Hardware interrupt. Return. reti.
; Clobber. AF, HL.
asci0_isr:

        push af
        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, as_out
        in0 a, (RDR0)
        cp 0x1E
        jr z, mon_break
        call rx_put
; as_out. Console ISR exit. Common return.
as_out:

        pop af
        ei
        reti

tick_count:     defw 0
tick_arm:       defw 0
tick_lim:       defw 0
tick_now:       defw 0
copy_n:         defs 4
arg_bank:       defb 0
arg_bank2:      defb 0
arg_bbr:        defb 0
arg_bbr2:       defb 0
arg_org:        defw 0
one_byte:       defb 0
bank_lock:      defs 8
line:           defs 80
secbuf:         defs 512
lba:            defs 4
cmd_arg:        defs 4
totsec:         defs 4
fatsz:          defs 4
nclst:          defs 4
work:           defs 4
database:       defs 4
vol_csize:      defb 0
vol_ok:         defb 0
card_ok:        defb 0
; try_cs is phase-shared, never live across phases: the GPT walk counts
; entries 0-15 (disk_gpt), the geometry fit halves from 64 (geom_pick),
; and the format root loop counts sectors (fmt_root). One byte is enough
; because only one phase runs at a time.
try_cs:         defb 0
vol_res:        defw 0
name11:         defs 11
dirent:         defs 32
dir_i:          defw 0
clus:           defs 4
fatent:         defs 4
clus_next:      defs 4
fat_off:        defw 0
; mkcpm scratch. Parent and dot-parent clusters, dot cluster, staged
; letter name, letter, and parent slot. Call. mkcpm only.
mk_parent:      defs 4
mk_dotpar:      defs 4
mk_dc:          defs 4
mk_name:        defs 11
mk_letter:      defb 0
mk_slot:        defb 0
mk_clu:         defs 4
mk_sec:         defb 0
mk_save:        defs 4
file_size:      defs 4
file_clus:      defs 4
file_pos:       defw 0
file_sec:       defb 0
step_n:         defw 0
load_bbr:       defb 0
load_at:        defw 0
copied:         defw 0
room:           defw 0
sec_left:       defb 0
xm_pkt:         defs 128
xm_expect:      defb 0
pd_nz:          defb 0
dec_num:        defs 6
rx_head:        defb 0
rx_tail:        defb 0
rx_buf:         defs 16

PUBLIC _cpm_bios_canary
_cpm_bios_canary: defw 0

spur_isr:
        ei
        reti

        SECTION code_vectors
        ORG 0xFFE0

        defw spur_isr
        defw spur_isr
        defw prt0_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw asci0_isr
        defw spur_isr

        SECTION code_boot

mon_done:
        di
        halt

        INCLUDE "ccpimage.asm"
