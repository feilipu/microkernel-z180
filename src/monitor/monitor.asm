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
; SC131 shell.
; The product shell is BBR 0xF0, physical 0xF0000-0xFEFFF.
; Product clients 1..7 are BBR 0x80..0xE0.
; The standalone shell stays in flash at BBR 0.
; Standalone banks 1..6 are BBR 0x90..0xE0. Bank 7 is BBR 0x80.
; Sector 0 is the reset stub. It jumps to shell_main at 0x1000.
; Reset and a jump to 0 land on the stub.
; Ctrl-[ (0x1B) steps to the lower warm bank.
; Ctrl-] (0x1D) steps to the higher warm bank.
; The shell is in that ring. A step onto the shell prints Returned.
; On the product a client receives 0x1B and 0x1D as data and steps
; with the Ctrl-\ (0x1C) prefix. The shell keeps the single-key step.
; Shell line controls: BS deletes; DEL cold-restarts; Ctrl-P/Ctrl-N
; replay; Ctrl-C aborts a line; Ctrl-U/Ctrl-X erase it.
; cpm with no bank takes the next free bank and prints Bank N.
; cpm n starts that bank. A running bank takes this port.
; cpm name n remounts a cold bank.
; cpm enters through ccp_warm. That reload copies the CCP.
; exit returns here.
; Transmit is polled on ASCI0 and ASCI1. asm_asci0_putc is not used.
; The two ports are one console. ASCI1 does not wait on CTS.
; The product link sets PRODUCT. This file is then the shell client.
; The standalone image leaves PRODUCT at 0.

        IFNDEF PRODUCT
        defc PRODUCT = 0
        ENDIF

        IF PRODUCT
defc STAT0_ERR          = STAT0_OVRN | STAT0_PE | STAT0_FE
defc LED_PORT           = 0x0E
defc LED_BIT            = 0x04
defc CNTR               = 0xCA
defc TRDR               = 0xCB
defc CNTR_RE            = 0x20
defc CNTR_TE            = 0x10
defc CNTR_SS_DIV_20     = 0x00
defc CNTR_SS_DIV_160    = 0x03
defc SD_CS_PORT         = 0x0C
defc SD_CS_OFF          = 0x0C
defc SD_CS_ON           = 0x08
defc SD_TICKS_4S        = 1024
defc SD_TICKS_1S        = 256
defc LED_HOLD           = 0
defc LED_BANK           = 1
defc LED_SLOW           = 2
defc LED_FAST           = 3
        ENDIF

        IF !PRODUCT
        INCLUDE "z180.inc"
        INCLUDE "../boot/z180.inc"

        SECTION code_boot
        ORG 0

; start. Reset stub in sector 0. Programs the register block, copies Common
; Area 1 to RAM, starts PRT and polled ASCI0, then jumps to shell_main.
; The stub has no call into the shell. Reset and JP 0 land here.
; Call. Hardware reset. Return. Never returns.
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
        ld e, (hl)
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
        jp shell_main

        SECTION code_shell
        ORG 0x1000
        ENDIF

        IF PRODUCT
        SECTION code_bank0

; shell_task. Product monitor. The kernel framed this entry.
; Console bytes go through the syscall so this task blocks.
; Call. The shell bank is mapped. Return. Never returns.
shell_task:
        call led_hold
        ELSE

; shell_main. First byte of the movable shell. The reset stub jumps here.
; section_image rejects this section unless its head is 0x1000.
; Call. Reset, after the common copy. Return. Never. Loops in mon_prompt.
shell_main:
        ld a, CNTLA0_RE | CNTLA0_TE | CNTLA0_MODE_8N2
        out0 (CNTLA0), a
        out0 (CNTLA1), a
        ld a, CNTLB0_SS_DIV_2
        out0 (CNTLB0), a
        out0 (CNTLB1), a
        xor a
        out0 (STAT0), a
        out0 (STAT1), a
        call led_hold
        ei
        ENDIF
        ld hl, s_banner
        call put_str
        ld hl, s_hw
        call put_str
        ld hl, s_yright
        call put_str
        ld hl, s_hint
        call put_str

; mon_prompt. Command loop. Prints the prompt, reads a line, and dispatches
; it. Call. Shell live. Return. Never returns; loops forever.
mon_prompt:
        IF !PRODUCT
        xor a
        out0 (STAT0), a
        out0 (STAT1), a
        call led_hold
        ei
        ENDIF
        IF PRODUCT
        call sh_owned
        jr nz, mp_wait
        ENDIF
        ld hl, s_prompt
        call put_str
mp_wait:
        call getline
        call dispatch
        jr mon_prompt

s_banner:
        defm "SC131 yash", 10, 0
s_hw:
        defm "36.864 MHz, 1 memory wait, 3 I/O waits, ASCI0 115200 8N2, ASCI1 115200 8N2, CSI/O SD", 10, 0
s_yright:
        defm "Microkernel Z180, Copyright 2026 feilipu, MIT", 10, 0
s_hint:
        defm "Type help for commands.", 10
        IF !PRODUCT
        defm "Ctrl-[ lower bank, Ctrl-] higher bank, Ctrl-\\ detaches, JP 0 resets", 10
        ENDIF
        defb 0
s_help_head:
        defm "SC131 yash - SC131 shell", 10
        defm 10, "System:", 10
        defm "  disk - show card sectors and bytes", 10
        IF PRODUCT
        defm "  flash - reset into the ROM burner", 10
        ELSE
        defm "  flash name [hhhhh] - program one file name from the working directory into the chip", 10
        ENDIF
        IF !PRODUCT
        defm "  md n hhhh - dump 16 bytes from bank n", 10
        ENDIF
        defm "  halt - print HALT and stop", 10
        defm "  help - print this listing", 10
        defm 10, "Disk:", 10
        defm "  format yes - cold-format SD as MBR FAT32", 10
        defm "  mkcpm name - make CP/M drive tree name/A-P in the volume root", 10
        defm "  cd [path] - working directory", 10
        defm "  pwd - print the working directory", 10
        defm "  ls [path] - list that directory; a name uses * and ? here", 10
        defm "  cp src dst - copy; src and dst are paths or files", 10
        defm "  mv src dst - rename or move; src and dst are paths or files", 10
        defm "  rm path - delete; path is a path or a file", 10
        defm "  xget name - receive one file name in the working directory by XMODEM-128 CRC", 10
        defm 10, "Client:", 10
        defm "  cpm - mount A-P on the next free bank and start that task", 10
        defm "  cpm path [n] - mount that directory", 10
        IF PRODUCT
        defm "  cpm n - start bank n, or take this port when it is running", 10
        defm "  Ctrl-[ / Ctrl-] - step this port at the shell prompt", 10
        defm "  Ctrl-\\ Ctrl-[ / Ctrl-] - step this port from a client", 10
        defm "  Ctrl-P / Ctrl-N - replay previous / next command", 10
        defm "  Ctrl-C aborts a line, Ctrl-U or Ctrl-X erases it", 10
        defm "  DEL cold-restarts (Ctrl-Alt-Backspace)", 10
        ELSE
        defm "  cpm n - enter bank n with its saved drives", 10
        ENDIF
        defm "  banks - cold, warm, stopped, or running, and a live directory", 10
        IF !PRODUCT
        defm "  Ctrl-[ - lower warm bank, shell included", 10
        defm "  Ctrl-] - higher warm bank, shell included", 10
        defm "  Ctrl-\\ - detach this CP/M port", 10
        ENDIF
        defm "  rmb n - clear task n", 10, 0
s_led:
        defm 10, "Hardware:", 10
        defm "  LED on - shell, off - bank, slow - disk read, fast - disk write", 10, 0
s_prompt:
        defm 10, "> ", 0
s_back:
        defm "Returned", 10, 0
s_halt:
        defm "HALT", 10, 0
s_rmb:
        defm "Deleted Bank: ", 0
s_need:
        defm "yash: expected argument", 10, 0
s_bank0:
        defm "Bank 0 refused", 10, 0
s_bankn:
        defm "Bank 1-7", 10, 0
s_unk:
        defm "yash: unknown command", 10, 0
s_full:
        defm "path full", 10, 0
s_nodrv:
        defm "no drives", 10, 0
s_bnk:
        defm "Bank ", 0
s_warm:
        defm "warm bank ", 0
s_cold:
        defm "cold", 0
s_stwarm:
        defm "warm", 0
s_stop:
        defm "stopped", 0
s_run:
        defm "running", 0
s_nobank:
        defm "no bank", 10, 0
s_lsf:
        defm " File(s), ", 0
s_lst:
        defm " bytes total", 10, 0
s_lsd:
        defm " Dir(s), ", 0
s_lsfr:
        defm " bytes free", 10, 0
s_nofile:
        defm "no file", 10, 0
s_denied:
        defm "denied", 10, 0
s_exists:
        defm "exists", 10, 0
s_fmt:
        defm "FAT32", 10, 0
s_nofmt:
        defm "format yes (MBR type 0C, GPT retypes yes)", 10, 0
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
s_ycan:
        defm "cancelled", 10, 0
s_gpthaz:
        defm "GPT protective MBR. Format erases the partition table.", 10, 0
s_gptask:
        defm "Retype yes to format. Any other line aborts.", 10, 0
s_fmtno:
        defm "format aborted", 10, 0

; sh_putc. Polled byte out on ASCI0 and ASCI1. Each wait is bounded.
; ASCI0 clears TDRE while its CTS pin is high. ASCI1 does not,
; because STAT1 CTS1E stays clear. A port that does not empty
; drops that byte. The other port still sends.
; Call. A holds the byte. Return. Sent or dropped. Preserves BC, DE, HL.
; The product path blocks in FN_CONOUT. The kernel sh_putc stays the fail path.
        IF PRODUCT
; shell_trap. Page zero of the shell bank. The disk thread and idle
; share it. ITC bit 7 kills the current task. There is no recovery
; task when that task is the shell. JP 0 while the shell is current
; reloads the shell stack, and restarts the command loop.
; JP 0 in the disk thread or idle kills that task.
; Call. JP 0 or TRAP with this bank mapped. Return. Never.
shell_trap:
        di
        in0 a, (ITC)
        bit 7, a
        jr z, st_user
        and 0x7F
        out0 (ITC), a
        ld c, FN_KILL
        jp syscall

st_user:
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jr z, st_shell
        ld c, FN_KILL
        jp syscall

st_shell:
        xor a
        ld (in_kernel), a
        ld (nest_depth), a
        ld sp, CCP_ORG
        ei
        jp shell_task

; sh_port. ASCI port bound to the shell. Call. Shell bank mapped.
; Return. B is 0 or 1. Clobber. AF, DE, HL.
sh_port:
        ld hl, (PORT_TASK0)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        ld b, 0
        ret z
        ld b, 1
        ret

; sh_owned. Z when the shell holds ASCI0 or ASCI1.
; Call. Shell bank mapped. Return. Z when a port names the shell.
; Clobber. AF, DE, HL.
sh_owned:
        ld hl, (PORT_TASK0)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        ret z
        ld hl, (PORT_TASK1)
        or a
        sbc hl, de
        ret

sh_putc:
        push bc
        push de
        push hl
        push af
        call sh_port
        pop af
        ld e, a
        ld c, FN_CONOUT
        call syscall
        pop hl
        pop de
        pop bc
        ret

        ELSE
defc PUT_SPIN           = 0x8000
sh_putc:
putc:
        push hl
        push af
        ld hl, PUT_SPIN
; pc_w. ASCI0 TDRE wait. Bound is PUT_SPIN.
pc_w:
        in0 a, (STAT0)
        and STAT0_TDRE
        jr nz, pc_tx
        dec hl
        ld a, h
        or l
        jr nz, pc_w
        jr pc_w1

; pc_tx. ASCI0 transmit. The saved byte is still on the stack.
pc_tx:
        pop af
        push af
        out0 (TDR0), a
; pc_w1. ASCI1 TDRE wait. Its own bound, so ASCI0 cannot block it.
pc_w1:
        ld hl, PUT_SPIN
pc_w1l:
        in0 a, (STAT1)
        and STAT0_TDRE
        jr nz, pc_tx1
        dec hl
        ld a, h
        or l
        jr nz, pc_w1l
        jr pc_dn

; pc_tx1. ASCI1 transmit.
pc_tx1:
        pop af
        out0 (TDR1), a
        pop hl
        ret

; pc_dn. ASCI1 dropped the byte. The stack still holds it.
pc_dn:
        pop af
        pop hl
        ret
        ENDIF

; put_str. Print a zero-terminated string. Call. HL holds the string.
; Return. Printed. Clobber. AF, HL.
put_str:
        ld a, (hl)
        or a
        ret z
        push hl
        call sh_putc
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
        jr c, sh_putc
        add a, 'A'-'0'-10
        jp sh_putc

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
        jp sh_putc

; pde_0. Zero suppress. Skips leading zeros.
pde_0:
        ld a, '0'
        jp sh_putc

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
        ld (hl-), c
        pop bc
        djnz d6
        ret

; Print the 32-bit value at DE. Two high zeros keep the six-byte divider.
; put_u32. Call. DE points at the value. Return. Printed.
; Clobber. AF, BC, DE, HL.
put_u32:
        ld hl, dec_num
        ld b, 4
pu_c:
        ld a, (de+)
        ld (hl+), a
        djnz pu_c
        xor a
        ld (hl+), a
        ld (hl), a
        ld c, 10
        jp put_dec_n

; put_sectors. Print the 32-bit sector count. The caller prints the suffix.
put_sectors:
        ld de, totsec
        jp put_u32

; put_bytes. Print the card size in bytes. totsec is a sector count.
; Nine shifts multiply by 512. put_dec_n prints the result.
put_bytes:
        ld hl, dec_num
        ld de, totsec
        ld b, 4
; pb_c. Byte-count digits. Walks the four bytes.
pb_c:
        ld a, (de+)
        ld (hl+), a
        djnz pb_c
        xor a
        ld (hl+), a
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
        ld (hl+), a
        djnz pb_b
        pop bc
        djnz pb_s
        ld c, 13
        jp put_dec_n

; getline. Read a command line with editing. CR or LF ends the line.
; BS deletes one character. On the product shell DEL is the cold
; restart key; Ctrl-P and Ctrl-N walk an eight-line replay buffer;
; Ctrl-C abandons the line; Ctrl-U or Ctrl-X erases it.
; Call. Shell prompt live. Return. line holds the text.
getline:
        ld hl, line
        ld (hl), 0
        ld b, 70
        IF PRODUCT
        ld a, (hist_n)
        ld (hist_pos), a        ; the live line sits at the newest entry
        ENDIF
; gl_lp. Line edit loop. One keystroke per pass.
gl_lp:
        call getc
        IF PRODUCT
        push af
        ld a, (con_back)
        or a
        jr z, gl_keep
        xor a
        ld (con_back), a
        ld hl, s_back
        call put_str
        ld hl, s_prompt
        call put_str
        pop af
        cp 0x20
        jp c, getline
        ld hl, line
        ld (hl), 0
        ld b, 70
        jr gl_ch

gl_keep:
        pop af
        ENDIF
        cp 0x1B
        jr z, gl_key
        cp 0x1D
        jr z, gl_key
        cp 0x0D
        jr z, gl_enter
        cp 0x0A
        jr z, gl_enter
        cp 0x08
        jr z, gl_bs
        cp 0x7F
        jr z, gl_del
        IF PRODUCT
        cp 0x10
        jp z, gl_prev
        cp 0x0E
        jp z, gl_next
        cp 0x03
        jp z, gl_abort
        cp 0x15
        jp z, gl_kill
        cp 0x18
        jp z, gl_kill
        ENDIF
        cp 0x20
        jr c, gl_lp
gl_ch:
        ld c, a
        ld a, b
        or a
        jp z, gl_lp
        ld (hl+), c
        ld (hl), 0
        dec b
        ld a, c
        call sh_putc
        jp gl_lp

; gl_key. Ctrl-[ or Ctrl-]. The yash file steps one bank.
; The product kernel consumes the key for the shell before it reaches
; this loop. A byte that still arrives is not stored in the line.
gl_key:
        IF !PRODUCT
        call bank_key
        ENDIF
        jp gl_lp

; gl_del. DEL. On the product shell this is the cold restart that
; Ctrl-Alt-Backspace sends. The yash file keeps DEL as backspace.
gl_del:
        IF PRODUCT
        jp cold_reset
        ELSE
        jr gl_bs
        ENDIF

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
        call sh_putc
        ld a, ' '
        call sh_putc
        ld a, 0x08
        call sh_putc
        jp gl_lp

; gl_re. Return key. Ends the line.
gl_re:
        add hl, de
        jp gl_lp

; gl_enter. Line done. A non-empty line joins the replay buffer, then
; the loop prints LF and returns. Call. HL and B are the live cursor.
gl_enter:
        IF PRODUCT
        ld hl, line
        ld a, (hl)
        or a
        jr z, gl_end
        call hist_add
        ENDIF
gl_end:
        ld a, 0x0A
        jp sh_putc

        IF PRODUCT
; gl_prev. Ctrl-P. Step back through the replay buffer. The oldest
; entry stays put. Call. Shell prompt live. Return. Line updated.
gl_prev:
        ld a, (hist_n)
        or a
        jp z, gl_lp
        ld a, (hist_pos)
        or a
        jp z, gl_lp
        dec a
        ld (hist_pos), a
        call hist_show
        jp gl_lp

; gl_next. Ctrl-N. Step forward. Past the newest entry is a blank
; live line. Call. Shell prompt live. Return. Line updated.
gl_next:
        ld a, (hist_n)
        or a
        jp z, gl_lp
        ld c, a
        ld a, (hist_pos)
        cp c
        jp z, gl_lp
        inc a
        ld (hist_pos), a
        call hist_show
        jp gl_lp

; gl_abort. Ctrl-C. Abandon the line. The shell is not CP/M, so this
; does not warm boot. Call. Shell prompt live. Return. New prompt.
gl_abort:
        ld a, '^'
        call sh_putc
        ld a, 'C'
        call sh_putc
        jr gl_fresh

; gl_kill. Ctrl-U or Ctrl-X. Erase the line and start again.
gl_kill:
        call gl_erase

; gl_fresh. Discard the buffer, reset the replay cursor, and reprint
; the prompt on a new line. HL and B go back to the line buffer: put_str
; leaves HL on the prompt string, and gl_ch writes through HL.
; Call. Return. gl_lp continues.
gl_fresh:
        ld hl, line
        ld (hl), 0
        ld b, 70
        ld a, (hist_n)
        ld (hist_pos), a
        ld hl, s_prompt
        call put_str
        ld hl, line
        ld b, 70
        jp gl_lp

; gl_erase. Remove the echoed line with backspace-space-backspace.
; Call. Return. Cursor at the start of the line.
gl_erase:
        ld hl, line
gl_er_lp:
        ld a, (hl)
        or a
        ret z
        push hl
        ld a, 0x08
        call sh_putc
        ld a, ' '
        call sh_putc
        ld a, 0x08
        call sh_putc
        pop hl
        inc hl
        jr gl_er_lp

; hist_add. Append line to the eight-entry replay ring. An empty line
; or one equal to the newest entry is skipped. A full ring drops the
; oldest. Call. line holds the text. Return. Ring and cursor updated.
hist_add:
        ld hl, line
        ld a, (hist_n)
        or a
        jr z, ha_put
        ld a, (hist_next)
        dec a
        and 7
        call hist_addr
        ex de, hl
        ld hl, line
ha_cmp:
        ld a, (de)
        cp (hl)
        jr nz, ha_put
        or a
        ret z                   ; same as the newest: no new entry
        inc de
        inc hl
        jr ha_cmp
ha_put:
        ld a, (hist_next)
        call hist_addr
        ex de, hl
        ld hl, line
ha_cp:
        ld a, (hl+)
        ld (de+), a
        or a
        jr nz, ha_cp
        ld a, (hist_next)
        inc a
        and 7
        ld (hist_next), a
        ld a, (hist_n)
        cp 8
        jr nc, ha_n
        inc a
        ld (hist_n), a
ha_n:
        ld a, (hist_n)
        ld (hist_pos), a
        ret

; hist_show. Replace the live line with replay entry hist_pos. A
; position equal to hist_n is the blank live line. The old echo is
; erased first, then the entry is echoed. Call. Shell prompt live.
; Return. HL is the new cursor and B the remaining count.
hist_show:
        call gl_erase
        ld a, (hist_pos)
        ld c, a
        ld a, (hist_n)
        cp c
        jr z, hs_empty
        ld a, (hist_next)
        ld d, a
        ld a, (hist_n)
        ld e, a
        ld a, d
        sub e
        add a, c                ; oldest slot plus this position
        and 7
        call hist_addr
        ld de, line
        ld c, 0
hs_cp:
        ld a, (hl+)
        ld (de+), a
        or a
        jr z, hs_end
        inc c
        jr hs_cp
hs_end:
        ld hl, line
hs_echo:
        ld a, (hl)
        or a
        jr z, hs_done
        push hl
        call sh_putc
        pop hl
        inc hl
        jr hs_echo
hs_done:
        ld a, 70
        sub c
        ld b, a
        ld hl, line
        ld e, c
        ld d, 0
        add hl, de
        ret
hs_empty:
        ld hl, line
        ld (hl), 0
        ld b, 70
        ret

; hist_addr. Address of a replay ring slot. Call. A is 0 to 7.
; Return. HL holds hist_buf + A*80. Clobber. AF, DE, HL.
hist_addr:
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl              ; *16
        ld de, hl
        add hl, hl
        add hl, hl              ; *64
        add hl, de              ; *80
        ld de, hist_buf
        add hl, de
        ret
        ENDIF

; getc. Polled byte in from ASCI0 or ASCI1. The ports take turns
; so one stream cannot hold the other off. Spins until a byte arrives.
; Call. Console idle. Return. A holds the byte. Clobber. AF.
; The product path blocks in FN_CONIN so the disk task can run.
; sh_port clobbers HL and DE. getline keeps the line pointer in HL.
getc:
        IF PRODUCT
        ; B is the line count in getline. The port lives in B only for the call.
        push hl
        push de
        push bc
        call sh_port
        ld c, FN_CONIN
        call syscall
        pop bc
        pop de
        pop hl
        ret
        ELSE
        call rx_poll
        jr nc, getc
        ret
        ENDIF

; rx_poll. One try on both ports. Carry and A hold a byte, or carry
; is clear when both receivers are empty. Call. Console up.
; Return. Carry set on a byte. Clobber. AF.
rx_poll:
        call rx_clear_err
        ld a, (rx_turn)
        xor 1
        ld (rx_turn), a
        or a
        jr nz, rp_1
        call rx_p0
        ret c
        jp rx_p1

rp_1:
        call rx_p1
        ret c

; rx_p0. ASCI0 receiver. Carry when RDRF was set.
rx_p0:
        in0 a, (STAT0)
        and STAT0_RDRF
        ret z
        in0 a, (RDR0)
        push af
        xor a
        ld (rx_port), a
        pop af
        scf
        ret

; rx_p1. ASCI1 receiver. Carry when RDRF was set.
rx_p1:
        in0 a, (STAT1)
        and STAT0_RDRF
        ret z
        in0 a, (RDR1)
        push af
        ld a, 1
        ld (rx_port), a
        pop af
        scf
        ret

; rx_clear_err. Clear a sticky error on both ports. OVRN, PE, and FE
; stay set until EFR is written 0. Reading RDR does not clear them.
; A stuck error drops every later byte on that port.
; Call. Both ports on. Return. Flags clear. Clobber. AF.
rx_clear_err:
        in0 a, (STAT0)
        and STAT0_ERR
        call nz, rx_e0
        in0 a, (STAT1)
        and STAT0_ERR
        ret z
        in0 a, (CNTLA1)
        and ~CNTLA0_EFR
        out0 (CNTLA1), a
        ret

; rx_e0. Clear the ASCI0 error flags.
rx_e0:
        in0 a, (CNTLA0)
        and ~CNTLA0_EFR
        out0 (CNTLA0), a
        ret

; dispatch. Command dispatch. Matches the first token against the command
; table and jumps to the handler. An unknown name prints s_unk.
; A blank line returns. Call. line holds the text. Return. Handled.
dispatch:
        ld hl, line
        call skip_sp
        ld a, (hl)
        or a
        ret z
        ld de, cmd_rmb
        ld bc, s_rmbn
        call cmd_is
        jp z, do_rmb
        ld de, cmd_rm
        ld bc, s_rmn
        call cmd_is
        IF PRODUCT
        jp z, go_rm
        ELSE
        jp z, do_rm
        ENDIF
        ld de, cmd_cp
        ld bc, s_cpn
        call cmd_is
        IF PRODUCT
        jp z, go_cp
        ELSE
        jp z, do_cp
        ENDIF
        ld de, cmd_mv
        ld bc, s_mvn
        call cmd_is
        IF PRODUCT
        jp z, go_mv
        ELSE
        jp z, do_mv
        ENDIF
        IF !PRODUCT
        ld de, cmd_md
        ld bc, s_mdn
        call cmd_is
        jp z, do_md
        ENDIF
        ld de, cmd_disk
        ld bc, s_diskn
        call cmd_is
        IF PRODUCT
        jp z, go_disk
        ELSE
        jp z, do_disk
        ENDIF
        ld de, cmd_cd
        ld bc, s_cdn
        call cmd_is
        IF PRODUCT
        jp z, go_cd
        ELSE
        jp z, do_cd
        ENDIF
        ld de, cmd_pwd
        ld bc, s_pwdn
        call cmd_is
        IF PRODUCT
        jp z, go_pwd
        ELSE
        jp z, do_pwd
        ENDIF
        ld de, cmd_ls
        ld bc, s_lsn
        call cmd_is
        IF PRODUCT
        jp z, go_ls
        ELSE
        jp z, do_ls
        ENDIF
        ld de, cmd_cpm
        ld bc, s_cpmn
        call cmd_is
        IF PRODUCT
        jp z, go_cpm
        ELSE
        jp z, do_cpm
        ENDIF
        ld de, cmd_format
        ld bc, s_formn
        call cmd_is
        IF PRODUCT
        jp z, go_format
        ELSE
        jp z, do_format
        ENDIF
        ld de, cmd_mkcpm
        ld bc, s_mkcpn
        call cmd_is
        IF PRODUCT
        jp z, go_mkcpm
        ELSE
        jp z, do_mkcpm
        ENDIF
        ld de, cmd_flash
        ld bc, s_fln
        call cmd_is
        jp z, do_flash
        ld de, cmd_xget
        ld bc, s_xgetn
        call cmd_is
        IF PRODUCT
        jp z, go_xget
        ELSE
        jp z, do_xget
        ENDIF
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
        ld hl, s_unk
        jp put_str

cmd_rmb:    defm "rmb", 0
cmd_rm:     defm "rm", 0
cmd_cp:     defm "cp", 0
cmd_mv:     defm "mv", 0
cmd_md:     defm "md", 0
cmd_disk:   defm "disk", 0
cmd_cd:     defm "cd", 0
cmd_pwd:    defm "pwd", 0
cmd_ls:     defm "ls", 0
cmd_cpm:    defm "cpm", 0
cmd_format: defm "format", 0
cmd_mkcpm: defm "mkcpm", 0
cmd_flash:  defm "flash", 0
cmd_xget:   defm "xget", 0
cmd_banks:  defm "banks", 0
cmd_halt:   defm "halt", 0
cmd_help:   defm "help", 0
s_rmbn:     defb 0
s_rmn:      defb 0
s_cpn:      defb 0
s_mvn:      defb 0
s_mdn:      defb 0
s_diskn:   defb 0
s_cdn:      defb 0
s_pwdn:     defb 0
s_lsn:      defb 0
s_cpmn:     defb 0
s_formn:    defb 0
s_mkcpn:    defb 0
s_fln:      defb 0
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
; parse_bank. Bank argument. Parses one ASCII digit.
; Product banks 1-7 map to BBR 0x80-0xE0.
; Standalone banks 1-6 map to BBR 0x90-0xE0. Bank 7 is 0x80.
; Exact token 0 returns carry clear
; and A = 0 (Bank 0 refused, no write). Any other bad token returns
; carry clear and A = 1 (Bank 1-7). Call. Token staged. Return. Carry
; set with A the bank and C the BBR. The add that builds BBR would
; leave the number in A, so parse_bank keeps the bank number.
parse_bank:
        ld a, (hl)
        cp '0'
        jr z, pb_zero
        cp '1'
        jr c, pb_bad
        cp '8'
        jr nc, pb_bad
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
        IF !PRODUCT
        cp 7
        jr z, pb_7
        ENDIF
        push af
        ld b, a
        IF PRODUCT
        ld a, 0x70
        ELSE
        ld a, 0x80
        ENDIF
; pb_add. BBR build. Adds the stride to the base.
pb_add:
        add a, 0x10
        djnz pb_add
        ld c, a
        pop af
        scf
        ret

; pb_7. Standalone bank 7. BBR 0x80. The product path does not use this.
        IF !PRODUCT
pb_7:
        ld c, 0x80
        ld a, 7
        scf
        ret
        ENDIF

; pb_pop. Multi-character token. Drops the digit and refuses.
pb_pop:
        pop af
; pb_bad. Out of range. A = 1 so the message is not Bank 0 refused.
pb_bad:
        ld a, 1
        or a
        ret

; pb_zero. Token starts with 0. Exact 0 is bank 0. 01 and 0x are range.
pb_zero:
        inc hl
        ld a, (hl)
        or a
        jr z, pb_is0
        cp ' '
        jr z, pb_is0
        ld a, 1
        or a
        ret

; pb_is0. Exact bank 0. A = 0, carry clear. No BBR and no write.
pb_is0:
        xor a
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

; do_help. help command. Prints the machine line and the copyright
; line, then the command groups, then the LED line. Call. Shell.
; Return. Printed.
do_help:
        ld hl, s_hw
        call put_str
        ld hl, s_yright
        call put_str
        ld hl, s_help_head
        call put_str
        ld hl, s_led
        jp put_str

; do_halt. halt command. Prints HALT and halts the CPU. Call. Shell.
; Return. Never.
do_halt:
        ld hl, s_halt
        call put_str
        jp mon_done

; do_banks. banks command. Lists banks 1-7, then the shell row.
; The shell row is the port digit, then shell. On ASCI0 it is 0 shell.
; cold has no task. warm is a live client that is not current.
; A live client with no port is warm. stopped is blocked and holds
; a port. running is the current task.
; A warm, stopped, or running bank also prints its filesystem root.
; A cold bank does not. The standalone row prints a saved tree too.
do_banks:
        IF PRODUCT
        ld b, 1
; dbk_l. One row from FN_LOOK. 0xFF is cold. Blocked with no port
; is warm. Blocked with a port is stopped. Ready and current is
; running. Ready and not current is warm.
dbk_l:
        ld a, b
        add a, '0'
        call sh_putc
        ld a, ' '
        call sh_putc
        push bc
        ld e, b
        ld d, 0
        ld b, 0
        ld c, FN_LOOK
        call syscall
        pop bc
        cp 0xFF
        ld hl, s_cold
        jr z, dbk_p
        cp STATE_BLOCKED
        jr nz, dbk_rdy
        push bc
        ld a, b
        dec a
        ld e, a
        ld d, 0
        ld hl, cl_tcb_tab
        add hl, de
        add hl, de
        ld e, (hl+)
        ld d, (hl)
        ld hl, (PORT_TASK0)
        or a
        sbc hl, de
        jr z, dbk_held
        ld hl, (PORT_TASK1)
        or a
        sbc hl, de
dbk_held:
        pop bc
        ld hl, s_stop
        jr z, dbk_p
        ld hl, s_stwarm
        jr dbk_p
dbk_rdy:
        push bc
        ld a, b
        dec a
        ld e, a
        ld d, 0
        ld hl, cl_tcb_tab
        add hl, de
        add hl, de
        ld e, (hl+)
        ld d, (hl)
        ld hl, (pxCurrentTCB)
        or a
        sbc hl, de
        pop bc
        ld hl, s_run
        jr z, dbk_p
        ld hl, s_stwarm
dbk_p:
        push hl
        call put_str
        pop hl
        ld de, s_cold
        or a
        sbc hl, de
        call nz, db_root
        push bc
        ld a, b
        dec a
        ld e, a
        ld d, 0
        ld hl, cl_tcb_tab
        add hl, de
        add hl, de
        ld e, (hl+)
        ld d, (hl)
        ld hl, (PORT_TASK0)
        or a
        sbc hl, de
        jr z, dbk_a0
        ld hl, (PORT_TASK1)
        or a
        sbc hl, de
        jr nz, dbk_ae
        ld a, '1'
        jr dbk_ch

dbk_a0:
        ld a, '0'

dbk_ch:
        push af
        ld a, ' '
        call sh_putc
        pop af
        call sh_putc

dbk_ae:
        pop bc
        ld a, 0x0A
        call sh_putc
        inc b
        ld a, b
        cp 8
        jp c, dbk_l
        call sh_port
        ld a, b
        add a, '0'
        call sh_putc
        ld a, ' '
        call sh_putc
        ld hl, s_shellp
        call put_str
        ld a, 0x0A
        jp sh_putc

; db_root. Filesystem root of a live bank. Same shape as the
; standalone row: a space, then / or /NAME. Nothing when this bank
; has no saved tree. Call. B is the bank. Return. Printed. B is kept.
; Clobber. AF, DE, HL.
db_root:
        push bc
        ld e, b
        ld d, 0
        ld hl, cpm_have
        add hl, de
        ld a, (hl)
        or a
        jr z, dbr_no
        ld hl, 0
        ld b, CPM_PATH_N
dbr_mul:
        add hl, de
        djnz dbr_mul
        ld de, cpm_root
        add hl, de
        ld a, ' '
        call sh_putc
        ld a, (hl)
        or a
        jr z, dbr_rt
        ld b, a
        inc hl
dbr_nm:
        push bc
        ld a, '/'
        call sh_putc
        call pw_name
        pop bc
        djnz dbr_nm
        jr dbr_no

dbr_rt:
        ld a, '/'
        call sh_putc
dbr_no:
        pop bc
        ret
        ENDIF
        IF !PRODUCT
        ld b, 1
; db_l. Bank row loop. One row per bank.
db_l:
        ld a, b
        add a, '0'
        call sh_putc
        ld a, ' '
        call sh_putc
        ld a, (bank_run)
        cp b
        ld hl, s_run
        jr z, db_p
        ld e, b
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld a, (hl)
        or a
        ld hl, s_cold
        jr z, db_p
        push bc
        ld a, b
        cp 7
        jr z, db_b7
        ld c, a
        ld a, 0x80
; db_add. BBR for this bank. One stride per step from 0x80.
db_add:
        add a, 0x10
        dec c
        jr nz, db_add
        jr db_rd

db_b7:
        ld a, 0x80
db_rd:
        call bank_held
        pop bc
        ld hl, s_stop
        jr z, db_p
        ld hl, s_stwarm
; db_p. Print the row. Emits the bank number, the state, and the path.
db_p:
        call put_str
        call db_dir
        ld a, 0x0A
        call sh_putc
        inc b
        ld a, b
        cp 8
        jr c, db_l
        ret

; db_dir. Directory for this row. Prints nothing when the bank has no tree.
; Call. B is the bank. Return. Printed. B is kept. Clobber. AF, DE, HL.
db_dir:
        push bc
        ld e, b
        ld d, 0
        ld hl, cpm_have
        add hl, de
        ld a, (hl)
        or a
        jr z, db_no
        ld a, b
        call cpm_setbn
        ld hl, CPM_PATH_N
        ld (copy_n), hl
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld a, (cpm_bbr)
        ld c, a
        ld hl, CPM_PATH
        ld de, secbuf
        call copy_from_bank
        ld a, ' '
        call sh_putc
        ld a, (secbuf)
        or a
        jr z, db_rt
        ld b, a
        ld hl, secbuf+1
; db_nm. One path component. Slash, then the 8.3 name.
db_nm:
        push bc
        ld a, '/'
        call sh_putc
        call pw_name
        pop bc
        djnz db_nm
        jr db_no

; db_rt. Volume root. Prints a slash.
db_rt:
        ld a, '/'
        call sh_putc
db_no:
        pop bc
        ret
        ENDIF

; do_need. Missing argument. Prints the usage text.
do_need:
        ld hl, s_need
        jp put_str

; do_b0. Bank refusal. A = 0 prints Bank 0 refused. A nonzero prints
; Bank 1-7. Call. parse_bank returned clear. Return. Printed.
do_b0:
        or a
        ld hl, s_bankn
        jr nz, db0_p
        ld hl, s_bank0
db0_p:
        jp put_str

; led_enter. A holds LED_SLOW or LED_FAST. Depth 0 saves the steady
; lamp and selects the rate. A nested call only counts, so a write
; command stays fast while it reads a sector.
; Call. Shell bank mapped. Return. Mode armed. Clobber. AF.
led_enter:
        push af
        ld a, (led_depth)
        or a
        jr nz, le_nest
        ld a, (led_mode)
        ld (led_idle), a
        pop af
        ld (led_mode), a
        IF PRODUCT
        ld (led_mode_c), a
        ENDIF
        ld a, 1
        ld (led_depth), a
        xor a
        ld (led_div), a
        ld a, (led_image)
        xor LED_BIT
        ld (led_image), a
        out (LED_PORT), a
        ret

le_nest:
        inc a
        ld (led_depth), a
        pop af
        ret

; led_leave. Drop one LED nest. Depth 0 restores the lamp the console
; left: shell on, guest off. Call. Shell bank mapped.
; Return. Depth updated. Clobber. AF.
led_leave:
        ld a, (led_depth)
        or a
        ret z
        dec a
        ld (led_depth), a
        ret nz
        ld a, (led_idle)
        ld (led_mode), a
        IF PRODUCT
        ld (led_mode_c), a
        ENDIF
        or a
        jr z, ll_on
        ld a, LED_BIT
ll_on:
        ld (led_image), a
        out (LED_PORT), a
        ret

; do_rmb. rmb command. Clears the task. The drive tree stays.
; Call. line holds 'rmb N'. Return. Cold, 'Deleted Bank: N' printed.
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
        ld a, (bank_run)
        cp e
        jr nz, rmb_stk
        xor a
        ld (bank_run), a
rmb_stk:
        IF PRODUCT
        push bc
        push de
        ld a, e
        dec a
        ld e, a
        ld b, 0
        ld c, FN_CLEAR
        call syscall
        pop de
        pop bc
        ELSE
        ld a, c
        ld hl, 0
        call bank_hold
        ENDIF
        ei
        ld a, e
        push af
        ld hl, s_rmb
        call put_str
        pop af
        add a, '0'
        call sh_putc
        ld a, 0x0A
        jp sh_putc

; do_md. md command. Dumps 16 bytes from the named bank and offset.
; Call. line holds 'md B OOOO'. Return. Dump printed.
; The product shell has no bank window. md stays on the standalone shell.
        IF !PRODUCT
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
        call sh_putc
        djnz md_p
        ld a, 0x0A
        jp sh_putc
        ENDIF

; do_disk. disk command. Prints the card geometry: sectors and bytes.
; Mounts a usable FAT32 BPB. The lamp flashes slow for the whole command.
do_disk:
        ld a, LED_SLOW
        call led_enter
        call sd_init
        jp nc, disk_nd
        call sd_capacity
        jp nc, disk_nd
        call disk_show
        jp led_leave

; disk_nd. Card refused. The read flash ends, then the no-disk line.
disk_nd:
        call led_leave
        jp fmt_nd

; do_cd. cd command. No name returns to the volume root.
; A path may contain /. . is here. .. is the parent.
; cd ../.. climbs two levels. A failed step leaves the directory unchanged.
; ensure_vol keeps the path in HL across the first mount.
; Call. line holds the text. Return. cwd updated, or no file.
do_cd:
        ld hl, line
        call next_tok
        jr nc, cd_root
        call ensure_vol
        jp nc, fmt_nd
        push hl
        call path_save
        pop hl
        call path_go
        jr c, cd_good
        push af
        call path_restore
        pop af
        ret nz
        ld hl, s_nofile
        jp put_str

cd_good:
        ret

; cd_top. Parent is the root. The path is cleared. Carry set.
cd_top:
        xor a
        ld (cwd_depth), a
        ld hl, cwd_clus
        call u32_zero
        scf
        ret

; cd_root. Volume root. cwd_clus 0 selects it.
cd_root:
        xor a
        ld (cwd_depth), a
        ld hl, cwd_clus
        jp u32_zero

; cd_enter. The name fits. Store the cluster and the path component.
cd_enter:
        ld hl, cwd_clus
        call ent_clus
        call path_push
        ret

; path_save. Copy the working directory into xm_pkt. 93 bytes.
; Call. Shell. Return. Saved. Clobber. AF, BC, DE, HL.
path_save:
        ld hl, cwd_clus
        ld de, xm_pkt
        ld bc, 93
        jp dma_bytes

; path_restore. Copy xm_pkt back over the working directory.
; Call. path_save has run. Return. Restored. Clobber. AF, BC, DE, HL.
path_restore:
        ld hl, xm_pkt
        ld de, cwd_clus
        ld bc, 93
        jp dma_bytes

; path_go. Walk a path into the working directory.
; . stays. .. climbs one level. / starts at the root.
; Call. HL at the token. Volume mounted. Return. Carry set and HL at
; the stopper. NC and A = 0 when a step is missing. NC and A = 1 when
; the path is full; that line is already printed.
path_go:
        ld a, (hl)
        cp '/'
        jr nz, pg_loop
        push hl
        call pg_root
        pop hl
        inc hl
pg_loop:
        ld a, (hl)
        cp '/'
        jr nz, pg_tok
        inc hl
        jr pg_loop

pg_tok:
        or a
        jr z, pg_ok
        cp ' '
        jr z, pg_ok
        cp '.'
        jr nz, pg_name
        inc hl
        ld a, (hl)
        cp '.'
        jr z, pg_pp
        cp '/'
        jr z, pg_loop
        or a
        jr z, pg_ok
        cp ' '
        jr z, pg_ok
        dec hl
        jr pg_name

pg_pp:
        inc hl
        ld a, (hl)
        cp '/'
        jr z, pg_up
        or a
        jr z, pg_up
        cp ' '
        jr z, pg_up
        xor a
        ret

pg_up:
        push hl
        call path_up
        pop hl
        ret nc
        jr pg_loop

pg_name:
        call path_down
        ret nc
        jr pg_loop

pg_ok:
        scf
        ret

pg_root:
        xor a
        ld (cwd_depth), a
        ld hl, cwd_clus
        jp u32_zero

; path_up. One parent. The root stays the root.
; Call. Volume mounted. Return. Carry set. Clobber. AF, BC, DE, HL.
path_up:
        ld hl, cwd_clus
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        jr nz, pu_go
        scf
        ret

pu_go:
        ld hl, name11
        ld (hl+), '.'
        ld (hl+), '.'
        ld b, 9
        ld a, 0x20
pu_pad:
        ld (hl+), a
        djnz pu_pad
        call dir_use_cwd
        call dir_find
        jr c, pu_hit
        xor a
        ret

pu_hit:
        ld hl, cwd_clus
        call ent_clus
        ld hl, cwd_clus
        call clus_ge2
        jr c, pu_pop
        jp cd_top

pu_pop:
        call path_pop
        scf
        ret

; path_down. Enter one name. HL returns on the stopper.
; Call. HL at the name. Return. Carry set on a directory.
; Clobber. AF, BC, DE.
path_down:
        ld a, (cwd_depth)
        cp 8
        jr c, pd_room
        ld hl, s_full
        call put_str
        ld a, 1
        or a
        ret

pd_room:
        push hl
pd_scan:
        ld a, (hl)
        or a
        jr z, pd_cut
        cp ' '
        jr z, pd_cut
        cp '/'
        jr z, pd_cut
        inc hl
        jr pd_scan

pd_cut:
        ld c, a
        ld (hl), 0
        pop de
        push hl
        push bc
        call name_pack
        pop bc
        pop hl
        ld (hl), c
        jr nc, pd_bad
        push hl
        call dir_use_cwd
        call dir_find
        jr nc, pd_pop
        ld a, (dirent+11)
        and 0x10
        jr z, pd_pop
        call cd_enter
        pop hl
        scf
        ret

pd_pop:
        pop hl
pd_bad:
        xor a
        ret

; path_push. Append name11 to the working path. Depth is below 8.
; Call. name11 packed. Return. Stored. Clobber. AF, BC, DE, HL.
path_push:
        ld a, (cwd_depth)
        ld h, a
        ld l, 11
        mlt hl
        ld de, cwd_path
        add hl, de
        ex de, hl
        ld hl, name11
        ld bc, 11
        ldir
        ld hl, cwd_depth
        inc (hl)
        ret

; path_pop. Drop the last path component. A zero depth stays zero.
; Call. Shell. Return. Depth updated. Clobber. AF, HL.
path_pop:
        ld hl, cwd_depth
        ld a, (hl)
        or a
        ret z
        dec (hl)
        ret

; do_pwd. pwd command. Prints / and each component of the working path.
; Call. Shell. Return. Printed.
do_pwd:
        ld a, (cwd_depth)
        or a
        jr z, pw_root
        ld b, a
        ld hl, cwd_path
; pw_one. One component. Slash, then the 8.3 name.
pw_one:
        push bc
        ld a, '/'
        call sh_putc
        call pw_name
        pop bc
        djnz pw_one
        ld a, 10
        jp sh_putc

; pw_root. The volume root. Prints a slash.
pw_root:
        ld a, '/'
        call sh_putc
        ld a, 10
        jp sh_putc

; pw_name. Print one 11-byte FAT name. Spaces are trimmed.
; A dot is printed when the extension is not blank.
; Call. HL names 11 bytes. Return. HL past them. Clobber. AF, BC, DE.
pw_name:
        push hl
        ld b, 8
; pwn_s. Stem. Skip spaces. sh_putc keeps HL and BC.
pwn_s:
        ld a, (hl+)
        cp 0x20
        call nz, sh_putc
        djnz pwn_s
        pop hl
        ld de, 8
        add hl, de
        ld a, (hl)
        cp 0x20
        jr z, pwn_sk
        ld a, '.'
        call sh_putc
        ld b, 3
; pwn_e. Extension. Skip spaces.
pwn_e:
        ld a, (hl+)
        cp 0x20
        call nz, sh_putc
        djnz pwn_e
        ret

; pwn_sk. No extension. Step past the three blanks.
pwn_sk:
        ld de, 3
        add hl, de
        ret

; do_ls. ls command. Lists a directory.
; No token lists the working directory. . and .. and a slash are a path.
; The shell lists every name there, then restores the working directory.
; Any other token is a pattern. * fills the rest of a field.
; A star with no dot also fills the extension. ? matches one byte.
; Call. line holds the text. Return. Printed, or no file.
do_ls:
        ld hl, line
        call next_tok
        jp nc, yls_all
        call ls_ispath
        jr nc, ls_pat
        push hl
        call next_tok
        jr nc, ls_one
        pop hl
        jp do_need

ls_one:
        pop hl
        call ensure_vol
        jp nc, fmt_nd
        push hl
        call path_save
        pop hl
        call path_go
        jr nc, ls_bad
        call yls_all
        jp path_restore

ls_bad:
        push af
        call path_restore
        pop af
        ret nz
        ld hl, s_nofile
        jp put_str

ls_pat:
        ex de, hl
        call wild_pack
        jp nc, do_need
        ex de, hl
        call next_tok
        jp c, do_need
        jr yls_go

; ls_ispath. Carry when the token is a directory path.
; . and .. are paths. A slash anywhere in the token is a path.
; Call. HL at the token. Return. HL unchanged. Carry set for a path.
ls_ispath:
        push hl
        ld a, (hl)
        cp '/'
        jr z, lip_y
        cp '.'
        jr nz, lip_sc
        inc hl
        ld a, (hl)
        cp '.'
        jr z, lip_dd
        or a
        jr z, lip_y
        cp ' '
        jr z, lip_y
        cp '/'
        jr z, lip_y
        jr lip_sc

lip_dd:
        inc hl
        ld a, (hl)
        cp '/'
        jr z, lip_y
        or a
        jr z, lip_y
        cp ' '
        jr z, lip_y

lip_sc:
        pop hl
        push hl
lip_s2:
        ld a, (hl)
        or a
        jr z, lip_n
        cp ' '
        jr z, lip_n
        cp '/'
        jr z, lip_y
        inc hl
        jr lip_s2

lip_y:
        pop hl
        scf
        ret

lip_n:
        pop hl
        or a
        ret

; yls_all. No pattern. Eleven question marks match every name.
yls_all:
        ld hl, name11
        ld b, 11
        ld a, '?'
; yls_q. Fill the pattern.
yls_q:
        ld (hl+), a
        djnz yls_q

; yls_go. Walk the working directory.
yls_go:
        call ensure_vol
        jp nc, fmt_nd
        ld a, LED_SLOW
        call led_enter
        call dir_use_cwd
        xor a
        ld (ls_any), a
        ld hl, mk_parent
        call u32_zero
        ld hl, mk_dotpar
        call u32_zero
        ld hl, 0
        ld (dir_i), hl
; yls_lp. One directory entry.
yls_lp:
        call dir_load
        jr nc, yls_end
        ld a, (dirent)
        or a
        jr z, yls_end
        cp 0xE5
        jr z, yls_nx
        ld a, (dirent+11)
        and 0x0F
        cp 0x0F
        jr z, yls_nx
        ld a, (dirent+11)
        and 0x08
        jr nz, yls_nx
        call yls_match
        jr nz, yls_nx
        call yls_show
        ld a, 1
        ld (ls_any), a
; yls_nx. Next entry. The same bound as dir_find.
yls_nx:
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, h
        cp 16
        jr c, yls_lp

; yls_end. A match prints the footer. No match prints no file.
; The read flash ends before either line, so the shell lamp returns.
yls_end:
        call led_leave
        ld a, (ls_any)
        or a
        jr z, yls_none
        ld hl, (mk_dotpar)
        call yls_u16
        ld hl, s_lsf
        call put_str
        ld de, mk_parent
        call put_u32
        ld hl, s_lst
        call put_str
        ld hl, (mk_dotpar+2)
        call yls_u16
        ld hl, s_lsd
        call put_str
        call fat_free
        call ff_print
        ld hl, s_lsfr
        jp put_str

yls_none:
        ld hl, s_nofile
        jp put_str

; yls_u16. Print the word in HL. Call. HL holds the count. Return. Printed.
yls_u16:
        ld (dec_num), hl
        xor a
        ld (dec_num+2), a
        ld (dec_num+3), a
        ld (dec_num+4), a
        ld (dec_num+5), a
        ld c, 5
        jp put_dec_n

; yls_match. Compare dirent with name11. ? matches one byte.
; Return. Z on a match. Clobber. AF, BC, DE, HL.
yls_match:
        ld hl, dirent
        ld de, name11
        ld b, 11
; ylm. One name byte.
ylm:
        ld a, (de)
        cp '?'
        jr z, ylm_ok
        cp (hl)
        ret nz

; ylm_ok. This byte matched.
ylm_ok:
        inc hl
        inc de
        djnz ylm
        xor a
        ret

; yls_show. Print attributes, size, and the 8.3 name.
; D R H S A, or a dash when that bit is clear. Then the size and the name.
; A directory still prints its size. Only a file adds to the byte total.
; Call. dirent staged. Return. Printed. Clobber. AF, BC, DE, HL.
yls_show:
        ld a, (dirent+11)
        ld c, a
        ld b, 'D'
        bit 4, a
        call yls_bit
        ld a, c
        ld b, 'R'
        bit 0, a
        call yls_bit
        ld a, c
        ld b, 'H'
        bit 1, a
        call yls_bit
        ld a, c
        ld b, 'S'
        bit 2, a
        call yls_bit
        ld a, c
        ld b, 'A'
        bit 5, a
        call yls_bit
        ld a, ' '
        call sh_putc
        ld de, dirent+28
        call put_u32
        ld a, ' '
        call sh_putc
        ld a, ' '
        call sh_putc
        ld hl, dirent
        call pw_name
        ld a, 10
        call sh_putc
        ld a, (dirent+11)
        and 0x10
        jr nz, yls_dir
        ld hl, mk_parent
        ld de, dirent+28
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, (mk_dotpar)
        inc hl
        ld (mk_dotpar), hl
        ret

yls_dir:
        ld hl, (mk_dotpar+2)
        inc hl
        ld (mk_dotpar+2), hl
        ret

; yls_bit. Print B when Z is clear, else a dash. sh_putc keeps C.
; Call. Z from the attribute bit. B holds the letter. Return. Printed.
yls_bit:
        jr nz, yb_on
        ld a, '-'
        jp sh_putc

yb_on:
        ld a, b
        jp sh_putc

; fat_free. Count free clusters into ls_free. One sector holds 128 links.
; A stored FSI_Free_Count at or below nclst is used.
; $FFFFFFFF and a count above nclst are unknown, so the FAT is walked.
; The scan stops after nclst+2 entries. Entries 0 and 1 are not free.
; A finished scan stores the count in both info sectors.
; Call. Volume mounted. Return. ls_free valid when ls_fok is set.
; Clobber. AF, BC, DE, HL, work, lba, secbuf.
fat_free:
        IF PRODUCT
; The mounted count lives in the volume record. ldir reads HL and
; writes DE, so the record is the source. A kept count sets ls_fok
; for the free-byte line. An unknown count stays 0.
        ld a, (_cpm_fat_vol+25)
        or a
        jr z, ff_none
        ld hl, _cpm_fat_vol+28
        ld de, ls_free
        ld bc, 4
        ldir
        ld a, 1
        ld (ls_fok), a
        xor a
        ld (fsi_dirty), a
        ret

ff_none:
        xor a
        ld (ls_fok), a
        ld hl, ls_free
        jp u32_zero
        ENDIF
        ld a, (ls_fok)
        or a
        jr z, ff_need
        jp fsi_flush

ff_need:
        call fsi_seed
        ret c
        ld hl, ls_free
        call u32_zero
        ld hl, work
        ld de, nclst
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, work
        ld de, const2
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, lba
        ld de, fatbase
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
ff_sec:
        ld hl, work
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        jr z, ff_ok
        call sd_read
        jr nc, ff_fail
        ld hl, secbuf
        ld b, 128
ff_ent:
        push hl
        ld hl, work
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        pop hl
        jr z, ff_ok
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl+)
        jr nz, ff_nz
        push hl
        ld hl, ls_free
        call u32_inc
        pop hl
ff_nz:
        push hl
        ld hl, work
        call u32_dec
        pop hl
        djnz ff_ent
        ld hl, lba
        call u32_inc
        jr ff_sec

ff_fail:
        ld hl, ls_free
        jp u32_zero

ff_ok:
        ld a, 1
        ld (ls_fok), a
        xor a
        ld (one_byte), a
        call fsi_commit
        xor a
        ld (fsi_dirty), a
        ret

; ff_print. Print free bytes. Clusters times sectors per cluster times 512.
; Call. ls_free set. Return. Printed. Clobber. AF, BC, DE, HL.
ff_print:
        ld hl, dec_num
        ld de, ls_free
        ld b, 4
ff_c:
        ld a, (de+)
        ld (hl+), a
        djnz ff_c
        xor a
        ld (hl+), a
        ld (hl), a
        ld b, 9
        ld a, (vol_csize)
        or a
        jr z, ff_sh

ff_cs:
        srl a
        jr z, ff_sh
        inc b
        jr ff_cs

ff_sh:
        push bc
        ld hl, dec_num
        or a
        ld c, 6
ff_b:
        ld a, (hl)
        rla
        ld (hl+), a
        dec c
        jr nz, ff_b
        pop bc
        djnz ff_sh
        ld c, 13
        jp put_dec_n

; wild_pack. Pack a pattern into name11. DE names the token.
; Carry set when it fits. Call. DE set. Return. DE past the token.
; Clobber. AF, BC, HL.
wild_pack:
        ld hl, name11
        ld b, 11
        ld a, ' '
; wp_sp. Blank the pattern.
wp_sp:
        ld (hl+), a
        djnz wp_sp
        ld hl, name11
        ld b, 0
; wp_n. Stem.
wp_n:
        ld a, (de)
        or a
        jp z, wp_end
        cp ' '
        jp z, wp_end
        cp '.'
        jr z, wp_dot
        cp '*'
        jr z, wp_star
        cp '?'
        jr z, wp_qm
        call name_char
        ret nc
        jr wp_put

; wp_qm. One-byte wildcard.
wp_qm:
        ld a, '?'
; wp_put. Store one stem byte.
wp_put:
        inc b
        ld (hl+), a
        inc de
        ld a, b
        cp 9
        jr c, wp_n
        or a
        ret

; wp_star. Fill the rest of the stem. No dot also fills the extension.
wp_star:
        ld a, '?'
; wp_sf. Stem fill.
wp_sf:
        ld (hl+), a
        inc b
        ld a, b
        cp 8
        ld a, '?'
        jr c, wp_sf
        inc de
        ld a, (de)
        cp '.'
        jr z, wp_dot
        or a
        jr z, wp_stare
        cp ' '
        jr z, wp_stare
        or a
        ret

; wp_stare. Star with no dot. The extension matches any name.
wp_stare:
        ld hl, name11+8
        ld b, 3
        ld a, '?'
; wp_se. Extension fill for a bare star.
wp_se:
        ld (hl+), a
        djnz wp_se
        scf
        ret

; wp_dot. Extension. DE points at the dot.
wp_dot:
        inc de
        ld hl, name11+8
        ld b, 0
; wp_e. Extension bytes.
wp_e:
        ld a, (de)
        or a
        jr z, wp_end
        cp ' '
        jr z, wp_end
        cp '.'
        jr z, wp_bad
        cp '*'
        jr z, wp_estar
        cp '?'
        jr z, wp_eqm
        call name_char
        ret nc
        jr wp_eput

; wp_eqm. One extension wildcard.
wp_eqm:
        ld a, '?'
; wp_eput. Store one extension byte.
wp_eput:
        inc b
        ld (hl+), a
        inc de
        ld a, b
        cp 4
        jr c, wp_e

; wp_bad. The pattern does not fit.
wp_bad:
        or a
        ret

; wp_estar. Fill the rest of the extension.
wp_estar:
        ld a, '?'
; wp_ef. Extension star fill.
wp_ef:
        ld (hl+), a
        inc b
        ld a, b
        cp 3
        ld a, '?'
        jr c, wp_ef
        inc de
        ld a, (de)
        or a
        jr z, wp_ok
        cp ' '
        jr z, wp_ok
        or a
        ret

; wp_end. Reject a blank stem.
wp_end:
        ld a, (name11)
        cp ' '
        jr z, wp_bad

; wp_ok. Pattern accepted.
wp_ok:
        scf
        ret

; do_cpm. cpm command. Mounts A-P and creates the client task.
; No token mounts the working directory on the next free bank.
; A bare digit enters that bank on its saved drives.
; A name with no bank mounts that directory on the next free bank.
; A name and a bank mounts only when that bank has no client.
; A bare digit on a running bank gives this port to that bank.
; The warm lock is tested before the drive row is written.
; It is tested again before the bank is entered.
; A live client prints warm bank N and keeps its drives.
; A lock with no client is cold. Exit leaves that lock clear.
; Free is the lowest bank 1-7 whose cpm_have byte is zero.
; Every entry prints Bank N. ccp_warm does not print it.
; A missing A: does not enter. Call. line holds the text.
; Return. On guest exit, or on refusal.
do_cpm:
        ld hl, line
        call next_tok
        jp nc, cpm_free
        ld a, (hl)
        cp '0'
        jr c, cpm_dir
        cp '8'
        jr nc, cpm_dir
        call parse_bank
        jp nc, do_b0
        ld (cpm_bank), a
        ld a, c
        ld (cpm_bbr), a
        call next_tok
        jp c, do_need
        jp cpm_old

; cpm_dir. A path, then an optional bank. . is here. .. is the parent.
; The bank is read before the walk. A bad bank does not mount.
; The walk does not keep the user's working directory.
cpm_dir:
        push hl
        call next_tok
        jr nc, cpm_nobank
        call parse_bank
        jr nc, cpm_badb
        ld (cpm_bank), a
        ld a, c
        ld (cpm_bbr), a
        call next_tok
        jr c, cpm_need3
        pop hl
        call cpm_walk
        ret nc
        jp cpm_go

cpm_need3:
        pop hl
        jp do_need

cpm_badb:
        pop hl
        jp do_b0

cpm_nobank:
        pop hl
        call cpm_walk
        ret nc
        jp cpm_new

; cpm_walk. Enter the path, keep its cluster, restore the working directory.
; Call. HL at the path. Return. Carry set and dir_clus staged.
; A failure is already printed. Clobber. AF, BC, DE, HL.
cpm_walk:
        call ensure_vol
        jr c, cw_go
        ld hl, s_nodisk
        call put_str
        or a
        ret

cw_go:
        push hl
        call path_save
        pop hl
        call path_go
        jr nc, cw_bad
        ld hl, dir_clus
        ld de, cwd_clus
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        call cpm_snap
        call path_restore
        scf
        ret

cw_bad:
        push af
        call path_restore
        pop af
        ret nz
        ld hl, s_nofile
        call put_str
        or a
        ret

; cpm_free. No token. Take the next free bank for the working directory.
cpm_free:
        call cpm_alloc
        jp nc, cpm_nob
        jr cpm_cwd

; cpm_new. Path and no bank. Take the next free bank, then mount the path.
cpm_new:
        call cpm_alloc
        jp nc, cpm_nob
        jr cpm_go

; cpm_cwd. Mount the letter directories of the working directory.
cpm_cwd:
        call ensure_vol
        jp nc, fmt_nd
        call cpm_snap
        call dir_use_cwd
; cpm_go. Stage A-P, then store the row and enter.
; The warm lock is read before the row is stored, and again before
; the CCP starts. A live client leaves the old row in place and
; does not enter. No client is mounted.
; Call. dir_clus staged, or the working directory for a bare cpm.
; Return. On refusal, or not at all when the bank is entered.
cpm_go:
        call cpm_cold
        ret nc
        ld a, LED_SLOW
        call led_enter
        call cpm_mount
        jp nc, cpm_nom
        call cpm_cold
        jp nc, cpm_back
        call cpm_commit
        call cpm_cold
        jp nc, cpm_back
        call cpm_mark
        call led_bank
; cpm_enter. Report the bank, then warm reboot. ccp_warm copies the CCP.
; The guest lamp is already steady off. This entry stays in the shell
; bank on the product path. The standalone re-entry has already mapped
; the guest, so the lamp is not touched again here.
cpm_enter:
        ld hl, s_bnk
        call put_str
        ld a, (cpm_bank)
        add a, '0'
        call sh_putc
        ld a, 10
        call sh_putc
        jp ccp_warm

; cpm_old. Bank only. Reuse the drives stored for that bank.
cpm_old:
        ld a, (cpm_bank)
        ld e, a
        ld d, 0
        ld hl, cpm_have
        add hl, de
        ld a, (hl)
        or a
        jr z, cpm_none
        IF PRODUCT
        call led_bank
        jp cpm_enter
        ELSE
        call led_bank
        ld a, STAT0_RIE
        out0 (STAT0), a
        out0 (STAT1), a
        ld a, (cpm_bbr)
        call bank_back
        jr cpm_enter
        ENDIF

; ccp_attach. The named client is already running. Give it this port.
; cpm_enter has printed Bank N. The command loop then waits with no port.
; A shell with no port leaves the client alone and says so.
; Call. E holds the client, 0 through 6. Return. Attached, detached,
; or busy when the bind is refused. Clobber. AF, BC, DE, HL.
        IF PRODUCT
ccp_attach:
        push de
        call sh_owned
        pop de
        jp nz, ccp_detached
        push de
        call led_bank
        call sh_port
        pop de
        ld c, FN_BIND
        call syscall
        cp 0xFF
        jp z, ccp_busy
        ret
        ENDIF

; cpm_commit. Store the staged drive row. xm_pkt holds 16 clusters.
; The product copy and the epoch bump run with interrupts disabled, so
; a tick cannot install a half-written row or the new row under the old
; epoch. A bump that wraps stores 0xFF in drv_seen_bbr. The next
; drives_install copies the row.
; Call. cpm_bank set. Return. The live row matches. dvp_alt is clear.
; Clobber. AF, BC, DE, HL.
cpm_commit:
        xor a
        ld (dvp_alt), a
        call dvp_row
        ld de, hl
        ld hl, xm_pkt
        ld bc, 64
        IF PRODUCT
        di
        ENDIF
        ldir
        IF PRODUCT
        ld hl, drv_epoch
        inc (hl)
        jr nz, cpm_ep_on
        ld a, 0xFF
        ld (drv_seen_bbr), a
cpm_ep_on:
        ei
        ENDIF
        ret

; cpm_mark. Remember that this bank has a drive set.
; The standalone image also stores the directory at CPM_PATH.
cpm_mark:
        call cpm_store
        ld a, (cpm_bank)
        ld e, a
        ld d, 0
        ld hl, cpm_have
        add hl, de
        ld (hl), 1
        IF PRODUCT
        ld hl, bank_lock
        add hl, de
        ld (hl), 1
        ENDIF
        ret

; cpm_snap. Copy the working directory into bd_rec.
; Byte 0 is the depth. The next 88 bytes are the 8.3 components.
defc CPM_PATH_N          = 89
; Call. The working directory is the mount directory.
; Return. Staged. Clobber. AF, BC, DE, HL.
cpm_snap:
        ld hl, cwd_depth
        ld de, bd_rec
        ld bc, CPM_PATH_N
        ldir
        ret

; cpm_store. Write bd_rec to CPM_PATH in the selected bank.
; The product client image occupies that address. client_load
; replaces the page, so the product keeps the snapshot in cpm_root.
; Call. cpm_bbr set. cpm_snap has run. Return. Stored.
; Clobber. AF, BC, DE, HL.
cpm_store:
        IF PRODUCT
        ld a, (cpm_bank)
        ld e, a
        ld d, 0
        ld hl, 0
        ld b, CPM_PATH_N
cst_mul:
        add hl, de
        djnz cst_mul
        ld de, cpm_root
        add hl, de
        ex de, hl
        ld hl, bd_rec
        ld bc, CPM_PATH_N
        ldir
        ret
        ELSE
        ld hl, CPM_PATH_N
        ld (copy_n), hl
        xor a
        ld (copy_n+2), a
        ld (copy_n+3), a
        ld hl, CPM_PATH
        ld de, bd_rec
        ld a, (cpm_bbr)
        ld c, a
        jp copy_to_bank
        ENDIF

; cpm_none. This bank has never mounted a tree.
; The product client is the kernel slot. The host proof has no card,
; so a bare bank still enters that slot.
cpm_none:
        IF PRODUCT
        jp cpm_enter
        ENDIF
        ld hl, s_nodrv
        jp put_str

; cpm_nom. Drive A is absent. Stay at the shell.
cpm_nom:
        call led_leave
        ld hl, s_nomnt
        jp put_str

; cpm_back. The bank warmed during the mount. The shell lamp returns.
cpm_back:
        call led_leave
        ret

; cpm_miss. The directory name is not here.
cpm_miss:
        ld hl, s_nofile
        jp put_str

; cpm_nob. Every bank already has a drive set.
cpm_nob:
        ld hl, s_nobank
        jp put_str

; cpm_alloc. Lowest bank 1-7 with cpm_have clear. Sets cpm_bank and cpm_bbr.
; Call. Shell. Return. Carry set on a free bank. Clear when none remain.
; Clobber. AF, BC, DE, HL.
cpm_alloc:
        ld b, 1
ca_l:
        ld e, b
        ld d, 0
        ld hl, cpm_have
        add hl, de
        ld a, (hl)
        or a
        jr z, ca_got
        inc b
        ld a, b
        cp 8
        jr c, ca_l
        or a
        ret

ca_got:
        ld a, b
        call cpm_setbn
        scf
        ret

; A = bank 1..7. Same BBR as parse_bank.
; Product banks 1..7 are 0x80..0xE0. The shell is 0xF0.
; Standalone bank 7 is 0x80. Banks 1-6 add 0x10 from 0x80.
; Call. A holds the bank. Return. cpm_bank and cpm_bbr stored.
; Clobber. AF, BC.
cpm_setbn:
        ld (cpm_bank), a
        IF !PRODUCT
        cp 7
        jr z, cs_7
        ENDIF
        ld b, a
        IF PRODUCT
        ld a, 0x70
        ELSE
        ld a, 0x80
        ENDIF
cs_add:
        add a, 0x10
        djnz cs_add
        ld (cpm_bbr), a
        ret

        IF !PRODUCT
cs_7:
        ld a, 0x80
        ld (cpm_bbr), a
        ret
        ENDIF

; bank_walk. Step the warm ring. The shell is slot 0.
; The product shell is a kernel client. The nucleus owns BBR.
        IF !PRODUCT
; Warm banks follow in ascending order. Ctrl-[ steps down.
; Ctrl-] steps up. The shell wraps to the highest warm bank.
; The highest warm bank wraps to the shell. No warm bank stays.
; A move resumes a saved stack, or reloads the CCP when the slot is empty.
; It does not mount again.
; Entered by jp from bank_key. A holds 0x1B or 0x1D.
; B holds the captured BBR. HL holds the guest stack.
; BBR is 0. SP is STACK_TOP. A stay restores that stack.
; A move does not return. Clobber. AF, BC, DE, HL.
bank_walk:
        push hl
        ld c, a
        ld a, b
        or a
        jr z, bw_s0
        cp 0x80
        jr nz, bw_sub
        ld d, 7
        jr bw_dir

bw_sub:
        sub 0x80
        rrca
        rrca
        rrca
        rrca
        and 15
        cp 7
        jr c, bw_ok
        xor a
bw_ok:
        ld d, a
        jr bw_dir

bw_s0:
        ld d, 0
bw_dir:
        ld a, c
        cp 0x1B
        jr z, bw_lo
        ld e, d
bw_up:
        inc e
        ld a, e
        cp 8
        jr nc, bw_upw
        call bw_warm
        jr nz, bw_hit
        jr bw_up

bw_upw:
        ld a, d
        or a
        jr z, bw_stay
        xor a
        jr bw_go

bw_lo:
        ld a, d
        or a
        jr z, bw_top
        ld e, d
bw_lo2:
        dec e
        ld a, e
        or a
        jr z, bw_go
        call bw_warm
        jr nz, bw_hit
        jr bw_lo2

bw_top:
        ld e, 8
bw_top2:
        dec e
        ld a, e
        or a
        jr z, bw_stay
        call bw_warm
        jr nz, bw_hit
        jr bw_top2

bw_stay:
        pop hl
        ld a, b
        out0 (BBR), a
        ld sp, hl
        pop bc
        pop de
        pop hl
        ei
        ret

bw_hit:
        ld a, e
bw_go:
        pop hl
        ld e, a
        ld a, d
        or a
        jr z, bg_nos
        ld a, b
        call bank_hold
bg_nos:
        ld a, e
        or a
        jp z, mon_break
        ld (cpm_bank), a
        call cpm_setbn
        call led_bank
        ld a, STAT0_RIE
        out0 (STAT0), a
        out0 (STAT1), a
        ld a, (cpm_bbr)
        IF !PRODUCT
        call bank_back
        ENDIF
        ld sp, STACK_TOP
        ld hl, lck_tab
        ld de, lck_tab+1
        ld bc, LCK_N*24-1
        ld (hl), 0
        ldir
        xor a
        out0 (BBR), a
        jp cpm_enter

; bw_warm. A holds a bank 1-7. NZ when that warm lock is set.
; Preserves BC and DE. Call. A set. Return. Flags set.
bw_warm:
        push bc
        push hl
        ld c, a
        ld b, 0
        ld hl, bank_lock
        add hl, bc
        ld a, (hl)
        or a
        pop hl
        pop bc
        ret
        ENDIF

; cpm_cold. Carry when this bank may be mounted.
; A clear lock is cold. On the product, FN_LOOK names a lock
; with no client cold as well. A live client prints warm bank N
; and returns clear, so the caller does not remount.
; The standalone image uses the lock alone.
; Call. cpm_bank set. Return. Carry set when cold.
; Clobber. AF, BC, DE, HL.
cpm_cold:
        ld a, (cpm_bank)
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld a, (hl)
        or a
        jr z, cc_yes
        IF PRODUCT
        ld b, 0
        ld c, FN_LOOK
        call syscall
        cp 0xFF
        jr z, cc_yes
        ENDIF
        ld hl, s_warm
        call put_str
        ld a, (cpm_bank)
        add a, '0'
        call sh_putc
        ld a, 10
        call sh_putc
        or a
        ret

cc_yes:
        scf
        ret

s_nomnt:
        defm "A: not mounted", 10, 0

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
        ld a, LED_FAST
        call led_enter
        IF PRODUCT
        ld a, OP_FORMAT
        call sh_submit
        ELSE
        call format_go
        ENDIF
        jp nc, fmt_led
        call led_leave
        ld hl, s_fmt
        jp put_str

; fmt_led. Format failed after the write flash started.
fmt_led:
        call led_leave
        jp fmt_nd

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
        call ensure_vol
        jr nc, mkc_nd
        ld a, LED_FAST
        call led_enter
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
        call sh_putc
        inc hl
        jr mkc_name

; mkc_done. Tree reported. Prints the line end.
mkc_done:
        call led_leave
        ld a, 0x0A
        jp sh_putc

; mkc_need. Bad name. Drops the token and prints the usage text.
mkc_need:
        pop hl
        ld hl, s_need
        jp put_str

; mkc_taken. Name taken. Drops the token; the directory already exists.
mkc_taken:
        call led_leave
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

s_mkuse:  defm "mkcpm name (drive tree name/A-P in the volume root)", 10, 0
s_mkcp:   defm "Initialised CP/M: ", 0
s_mktaken: defm "exists", 10, 0

; do_flash. Flash command. The product path jumps to flash_enter.
; That entry resets the machine and jumps to ROM 0x0003.
; The burner builds its own RAM image and cold-boots when it finishes.
; The standalone path programs a working-directory file into the chip.
; The offset is optional hex of at most five digits, aligned to 4096.
; Sector 0 is never erased. Call. line holds the text. Return. On refusal only.
do_flash:
        IF PRODUCT
        call skip_sp
        ld a, (hl)
        or a
        jr z, yf_prod_arg_ok
        ld hl, s_flnoarg
        jp put_str
yf_prod_arg_ok:
        call sh_port
        ld a, b
        or a
        jr z, yf_prod_port_ok
        ld hl, s_flport
        jp put_str
yf_prod_port_ok:
        ld hl, s_flprod
        call put_str
        call getline
        ld hl, line
        call skip_sp
        ld de, s_yes
        call cmd_is
        jr z, yf_prod_go
        ld hl, s_flno
        jp put_str
yf_prod_go:
        jp flash_enter

s_flnoarg: defm "flash takes no argument", 10, 0
s_flport:  defm "flash needs ASCI0; Ctrl-[ to return the shell", 10, 0
s_flprod:  defm "Retype yes to program the chip.", 10, 0
s_flno:    defm "program aborted", 10, 0
        ENDIF
        IF !PRODUCT
        xor a
        ld (fl_wrote), a
        ld (fl_wrote+1), a
        ld (fl_wrote+2), a
        ld (fl_wrote+3), a
        ld hl, line
        call next_tok
        jp nc, yf_use
        ex de, hl
        call name_pack
        jp nc, do_need
        ex de, hl
        call next_tok
        jr nc, yf_zadr
        call yf_hex
        ret nc
        call skip_sp
        ld a, (hl)
        or a
        jr z, yf_vol
        ld hl, s_fltok
        jp put_str

yf_zadr:
        ld hl, fl_addr
        call u32_zero
yf_vol:
        call ensure_vol
        jp nc, fmt_nd
        call file_open
        jp nc, cpm_miss
        call yf_zleft
        jr nz, yf_nonempty
        ld hl, s_flempty
        jp put_str

yf_nonempty:
        call yf_fit
        ret nc
        call fl_hold
        call fl_id
        push af
        call fl_back
        pop af
        jp nc, yf_idno
        ld a, (fl_addr)
        or a
        jr nz, yf_ask
        ld a, (fl_addr+1)
        or a
        jr nz, yf_ask
        ld a, (fl_addr+2)
        or a
        jr nz, yf_ask
        ld a, (fl_addr+3)
        or a
        jr nz, yf_ask
        call fl_onesec
        jp nc, fmt_nd
        ld a, (fl_diff)
        or a
        jr z, yf_s0
        ld hl, s_flkeep
        call put_str
        jr yf_after

yf_s0:
        call yf_zleft
        jr nz, yf_after
        ld hl, s_flsame
        jp put_str

yf_after:
        call yf_zleft
        jr nz, yf_ask
        ld hl, s_flnone
        jp put_str

yf_ask:
        call yf_bigchk
        ret nc
        call yf_partial
        ld hl, s_flask
        call put_str
        call getline
        ld hl, line
        call skip_sp
        ld de, s_yes
        call cmd_is
        jr z, yf_go
        ld hl, s_flno
        jp put_str

; Stage the file, then program from common RAM. fl_commit does not return.
; The shell copy of this loop used to sit in a sector fl_erase can blank.
yf_go:
        ld a, LED_FAST
        call led_enter
        ld a, (bank_run)
        cp 7
        jr z, yf_b7
        ld a, (bank_lock+7)
        or a
        jr z, yf_stage
yf_b7:
        ld hl, s_flb7
        jp put_str
yf_stage:
        call fl_stage
        ret nc
        jp fl_commit

; C when the staged bytes fit the 64 KB bank. NC prints the refusal.
yf_bigchk:
        ld a, (fl_left+3)
        or a
        jr nz, yf_big
        ld a, (fl_left+2)
        cp 2
        jr nc, yf_big
        cp 1
        jr nz, yf_big_ok
        ld a, (fl_left)
        or a
        jr nz, yf_big
        ld a, (fl_left+1)
        or a
        jr nz, yf_big
yf_big_ok:
        scf
        ret
yf_big:
        ld hl, s_flbig
        call put_str
        or a
        ret

; Warn when the file does not fill its last 4096-byte sector. The
; existing yes gate acknowledges it. The erase unit does not change.
yf_partial:
        ld a, (fl_left)
        or a
        jr nz, yf_part
        ld a, (fl_left+1)
        and 0x0F
        ret z
yf_part:
        ld hl, s_flpart
        jp put_str

        IF !PRODUCT
; Copy the open file to SRAM at physical 0x80000. At most 65536 bytes.
; Call. BBR 0, file open, no sector erased. Return. Carry set and BBR 0.
; The length stays in fl_mleft. fl_addr stays at the first program byte.
; NC prints the reason and leaves the chip alone. Clobber. AF, BC, DE, HL.
fl_stage:
        ld a, (fl_left+3)
        or a
        jr nz, fs_big
        ld a, (fl_left+2)
        cp 2
        jr nc, fs_big
        cp 1
        jr nz, fs_len
        ld a, (fl_left)
        or a
        jr nz, fs_big
        ld a, (fl_left+1)
        or a
        jr nz, fs_big

fs_len:
        ld hl, fl_mleft
        ld de, fl_left
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, 0
        ld (fl_i), hl
fs_pull:
        call yf_zleft
        jr z, fs_done
        call file_pull
        jr nc, fs_disk
        call fs_copy
        jr fs_pull

fs_done:
        xor a
        out0 (BBR), a
        scf
        ret

fs_disk:
        xor a
        out0 (BBR), a
        ld hl, s_nodisk
        call put_str
        or a
        ret

fs_big:
        ld hl, s_flbig
        call put_str
        or a
        ret

; Copy fl_n bytes from secbuf to the SRAM image at fl_i.
; Call. secbuf holds the pull. Return. BBR 0. fl_i advanced.
fs_copy:
        ld hl, secbuf
        ld de, (fl_n)
fsc_l:
        ld a, d
        or e
        ret z
        ld a, (hl+)
        push hl
        push de
        call fs_store
        pop de
        pop hl
        dec de
        jr fsc_l

; Store A at SRAM index fl_i. The write is in common RAM.
; A BBR write in this shell would fetch the next instruction from SRAM.
fs_store:
        jp fc_store
        ENDIF

; C when fl_addr + fl_left ends at or before 0x80000.
yf_fit:
        ld hl, work
        ld de, fl_addr
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, work
        ld de, fl_left
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        jr c, yf_end
        ld a, (work+3)
        or a
        jr nz, yf_end
        ld a, (work+2)
        cp 0x08
        jr c, yf_yes
        jr nz, yf_end
        ld a, (work)
        or a
        jr nz, yf_end
        ld a, (work+1)
        or a
        jr nz, yf_end

yf_yes:
        scf
        ret

yf_end:
        ld hl, s_flend
        call put_str
        or a
        ret

yf_idno:
        ld hl, s_flid
        call put_str
        ld a, (fl_idm)
        call put_hex8
        ld a, (fl_idd)
        call put_hex8
        ld a, 10
        jp sh_putc

yf_use:
        ld hl, s_fluse
        jp put_str

; Z when no file bytes remain.
yf_zleft:
        ld hl, fl_left
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        ret

; Parse 1 to 5 hex digits at HL into fl_addr. C when aligned and in range.
yf_hex:
        xor a
        ld (fl_addr), a
        ld (fl_addr+1), a
        ld (fl_addr+2), a
        ld (fl_addr+3), a
        ld b, 0
yh_l:
        ld a, (hl)
        or a
        jr z, yh_done
        cp ' '
        jr z, yh_done
        call yh_nib
        jr nc, yh_arg
        ld d, a
        inc b
        ld a, b
        cp 6
        jp nc, yh_arg
        ld a, d
        push hl
        ld hl, fl_addr
        ld c, 4
yh_r:
        rld
        inc hl
        dec c
        jr nz, yh_r
        pop hl
        inc hl
        jr yh_l

yh_done:
        ld a, b
        or a
        jr z, yh_arg
        ld a, (fl_addr)
        or a
        jr nz, yh_al
        ld a, (fl_addr+1)
        and 0x0F
        jr nz, yh_al
        ld a, (fl_addr+3)
        or a
        jp nz, yh_big
        ld a, (fl_addr+2)
        cp 0x08
        jp nc, yh_big
        scf
        ret

yh_arg:
        ld hl, s_flarg
        call put_str
        or a
        ret

yh_big:
        ld hl, s_flrange
        call put_str
        or a
        ret

yh_al:
        ld hl, s_flal
        call put_str
        or a
        ret

; A is a hex digit 0-15 and C, else NC.
yh_nib:
        cp 'a'
        jr c, yh_d
        cp 'z'+1
        jr nc, yh_d
        sub 0x20
yh_d:
        cp '0'
        jr c, yh_no
        cp '9'+1
        jr c, yh_dig
        cp 'A'
        jr c, yh_no
        cp 'F'+1
        jr nc, yh_no
        sub 'A'-10
        scf
        ret

yh_dig:
        sub '0'
        scf
        ret

yh_no:
        or a
        ret

; Compare one sector, at most 4096 bytes. C, fl_diff set, file advanced.
fl_onesec:
        xor a
        ld (fl_diff), a
        ld h, a
        ld l, a
        ld (fl_span), hl
os_l:
        ld a, (fl_span+1)
        cp 0x10
        jr nc, os_ok
        call yf_zleft
        jr z, os_ok
        call file_pull
        ret nc
        call fl_cmpwin
        jr os_l

os_ok:
        scf
        ret

fl_cmpwin:
        ld hl, secbuf
        ld (fl_ptr), hl
        ld hl, (fl_n)
        ld (fl_i), hl
cw_l:
        ld hl, (fl_i)
        ld a, h
        or l
        jr z, cw_add
        dec hl
        ld (fl_i), hl
        call fl_read
        ld hl, (fl_ptr)
        ld a, (fl_data)
        cp (hl)
        jr z, cw_ok
        ld a, 1
        ld (fl_diff), a
cw_ok:
        inc hl
        ld (fl_ptr), hl
        ld hl, fl_addr
        call u32_inc
        jr cw_l

cw_add:
        ld hl, fl_span
        ld a, (fl_n)
        add a, (hl)
        ld (hl+), a
        ld a, (fl_n+1)
        adc a, (hl)
        ld (hl), a
        ret

s_fluse:  defm "flash name [hhhhh]", 10, 0
s_flask:  defm "Retype yes to program the chip.", 10, 0
s_flno:   defm "program aborted", 10, 0
s_flkeep: defm "sector 0 kept", 10, 0
s_flsame: defm "flash: sector 0 matches; nothing to program", 10, 0
s_flnone: defm "flash: nothing to program", 10, 0
s_flempty: defm "flash: file is empty", 10, 0
s_flpart: defm "flash: last sector is partial; tail becomes 0xFF", 10, 0
s_flbig:  defm "flash: more than 64 KB to stage", 10, 0
s_flb7:   defm "flash: bank 7 holds a client; rmb 7 first", 10, 0
s_fltok:  defm "flash: unexpected argument", 10, 0
s_flid:   defm "flash: expected id BFB7, got ", 0
s_flarg:  defm "flash: offset needs 1-5 hex digits", 10, 0
s_flal:   defm "flash: offset must be a multiple of 4096", 10, 0
s_flrange: defm "flash: offset must be below 0x80000", 10, 0
s_flend:  defm "flash: file ends past 0x80000", 10, 0
        ENDIF

; do_xget. Receive one file by XMODEM-128 CRC-16.
; The poll character is C. No byte before the first block sends C again.
; A bad block sends NAK. There is no checksum path.
; CR replaces C before the result text.
; Call. line holds 'xget name'. Return. 'N bytes' or an error line.
; Clobber. AF, BC, DE, HL.
do_xget:
        ld hl, line
        call next_tok
        jp nc, do_need
        ex de, hl
        call name_pack
        jp nc, do_need
        call ensure_vol
        jp nc, fmt_nd
        ld a, LED_FAST
        call led_enter
        call file_begin
        jp nc, xg_nd
        ld hl, s_wait
        call put_str
        xor a
        ld (xm_mode), a
        ld a, 1
        ld (xm_expect), a
        ld b, 30
        jr xg_c

; xg_poll. Poll again. CR keeps a single C on the screen.
xg_poll:
        call xm_wipe
; xg_c. CRC poll. C asks the sender for a CRC block.
xg_c:
        ld a, 'C'
        call sh_putc
; xg_wait. XMODEM wait. One byte, or a timeout, per pass.
xg_wait:
        push bc
        call xm_getc
        pop bc
        jr nc, xg_to
        cp 0x04
        jr z, xg_eot
        cp 0x18
        jr z, xg_can
        cp 0x01
        jr nz, xg_wait
        ld a, 1
        ld (xm_mode), a
        push bc
        call xm_packet
        pop bc
        jr nc, xg_nak
        or a
        jr nz, xg_ack
        call xm_save
        jp nc, xg_fmt
        ld hl, xm_expect
        inc (hl)
; xg_ack. Packet accepted. ACKs and waits for the next block.
xg_ack:
        ld a, 0x06
        call sh_putc
        ld b, 30
        jr xg_wait

; xg_to. Startup timeout. No block yet sends C again. A started
; transfer NAKs the block. B is the tries still left.
xg_to:
        ld a, (xm_mode)
        or a
        jr nz, xg_nak
        djnz xg_poll
        jr xg_stop

; xg_nak. Packet bad. NAKs for a retry. B is the tries still left.
xg_nak:
        djnz xg_retry
        jr xg_stop

; xg_stop. Transfer failed. Tells the sender to stop, closes the file,
; and clears a sticky ASCI error so the prompt can read the keyboard.
xg_stop:
        ld a, 0x18
        call sh_putc
        call sh_putc
        call rx_clear_err
        call led_leave
        call file_end
        call xm_wipe
        ld hl, s_to
        jp put_str

; xg_retry. Retry limit. Too many NAKs aborts the transfer.
xg_retry:
        ld a, 0x15
        call sh_putc
        jr xg_wait

; xg_can. Cancelled. CAN bytes abort the transfer.
xg_can:
        call rx_clear_err
        call led_leave
        call file_end
        call xm_wipe
        ld hl, s_ycan
        jp put_str

; xg_eot. End of transfer. ACKs EOT, erases C, and prints the count.
xg_eot:
        ld a, 0x06
        call sh_putc
        call file_end
        jp nc, xg_fmt
        call led_leave
        call xm_wipe
        ld de, file_size
        call put_u32
        ld hl, s_bytes
        jp put_str

; xg_nd. The file was not opened. The write flash ends.
xg_nd:
        call led_leave
        jp fmt_nd

; xg_fmt. Card error after the poll. Erases C, then prints no disk.
xg_fmt:
        call led_leave
        call xm_wipe
        jp fmt_nd

; xm_packet. Read one CRC-16 block. The two CRC bytes follow the data.
; Call. xm_expect holds the next sequence. The caller saves BC.
; Return. Carry set and A = 0 for a new block. Carry set and A = 1
; for a duplicate. Carry clear when the block is bad or timed out.
; Clobber. AF, BC, DE, HL.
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
; xmp_d. Packet data. One byte per pass. xm_getc keeps BC and HL.
xmp_d:
        call xm_getc
        jr nc, xm_bad
        ld (hl+), a
        djnz xmp_d
        push bc
        ld hl, xm_pkt
        ld bc, 128
        call xm_crc16
        pop bc
        push hl
        call xm_getc
        pop hl
        jr nc, xm_bad
        cp h
        jr nz, xm_bad
        push hl
        call xm_getc
        pop hl
        jr nc, xm_bad
        cp l
        jr nz, xm_bad

; xmp_seq. Sequence check. C holds the block number.
xmp_seq:
        ld a, c
        ld hl, xm_expect
        cp (hl)
        jr z, xm_new
        dec a
        cp (hl)
        jr z, xm_dup

; xm_bad. Bad packet. Wrong sequence or CRC. NAK.
xm_bad:
        or a
        ret

; xm_new. New packet. In-sequence data. The caller stores it.
xm_new:
        xor a
        scf
        ret

; xm_dup. Duplicate packet. The caller ACKs and does not store.
xm_dup:
        ld a, 1
        scf
        ret

; xm_crc16. XMODEM CRC-16. Polynomial 0x1021. Initial value 0.
; "123456789" yields 0x31C3. Call. HL holds the bytes. BC holds the count.
; Return. HL holds the CRC. Clobber. AF, BC, DE.
xm_crc16:
        ld de, hl
        ld hl, 0
xmc_lp:
        ld a, (de)
        xor h
        ld h, a
        add hl, hl
        jr nc, xmc_b6
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b6:
        add hl, hl
        jr nc, xmc_b5
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b5:
        add hl, hl
        jr nc, xmc_b4
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b4:
        add hl, hl
        jr nc, xmc_b3
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b3:
        add hl, hl
        jr nc, xmc_b2
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b2:
        add hl, hl
        jr nc, xmc_b1
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b1:
        add hl, hl
        jr nc, xmc_b0
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_b0:
        add hl, hl
        jr nc, xmc_nx
        ld a, h
        xor 0x10
        ld h, a
        ld a, l
        xor 0x21
        ld l, a
xmc_nx:
        inc de
        dec bc
        ld a, b
        or c
        jr nz, xmc_lp
        ret

; xm_save. Store one 128-byte block in the sector window.
; Four blocks fill the sector, and the fifth starts the next one.
; Call. xm_pkt holds the block. file_pos is the window offset.
; Return. Carry set when the bytes are stored. Carry clear when
; the window or the card refuses.
; Clobber. AF, BC, DE, HL.
xm_save:
        ld hl, (file_pos)
        ld a, h
        cp 2
        jr c, xms_go
        or a
        ret

; xms_go. Window store. DMA0 cycle steal moves the 128-byte block.
xms_go:
        ld de, secbuf
        add hl, de
        ex de, hl
        ld hl, xm_pkt
        ld bc, 128
        call dma_bytes
        ld hl, (file_pos)
        ld bc, 128
        add hl, bc
        ld (file_pos), hl
        ld hl, file_size
        ld a, (hl)
        add a, 128
        ld (hl+), a
        ld a, (hl)
        adc a, 0
        ld (hl+), a
        ld a, (hl)
        adc a, 0
        ld (hl+), a
        ld a, (hl)
        adc a, 0
        ld (hl), a
        ld hl, (file_pos)
        ld a, h
        cp 2
        jr c, xms_ok
        ld a, l
        or a
        jr nz, xms_ok
        jp file_advance

; xms_ok. Block stored. The sector is not full yet.
xms_ok:
        scf
        ret

; xm_wipe. Erase the poll character. CR returns the cursor to column 0
; so the next text replaces C. The sender ignores CR before a block.
; Call. The poll character is on the screen. Return. Cursor at column 0.
; Clobber. AF.
xm_wipe:
        ld a, 0x0D
        jp sh_putc

; xm_getc. Timed byte in. One-second watchdog per byte.
; The product ring is filled by the receive interrupt. RIE stays on,
; and a read of RDR sees an empty register. FN_CONST reports a waiting
; byte. FN_CONIN takes it. The standalone path polls RDR with RIE off.
; Call. Return. Carry set and A holds the byte. Carry clear on timeout.
; Clobber. AF. BC, DE, and HL stay.
xm_getc:
        IF PRODUCT
        ld a, 1
        ld (con_raw), a
        push hl
        push de
        push bc
        ld de, SD_TICKS_1S
        call arm_ticks

xmg_p:
        call armed_up
        jr c, xmg_pto
        ld b, 0
        ld c, FN_CONST
        call syscall
        or a
        jr z, xmg_p1
        ld b, 0
        ld c, FN_CONIN
        call syscall
        jr xmg_pgot

xmg_p1:
        ld b, 1
        ld c, FN_CONST
        call syscall
        or a
        jr z, xmg_p
        ld b, 1
        ld c, FN_CONIN
        call syscall

xmg_pgot:
        pop bc
        pop de
        pop hl
        push af
        xor a
        ld (con_raw), a
        pop af
        scf
        ret

xmg_pto:
        pop bc
        pop de
        pop hl
        xor a
        ld (con_raw), a
        ret
        ELSE
        push hl
        push de
        ld de, SD_TICKS_1S
        call arm_ticks
; xmg. Getc poll. Spins on RDRF with the watchdog running.
xmg:
        call armed_up
        jr c, xmg_to
        call rx_poll
        jr nc, xmg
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
        ENDIF

        IF PRODUCT
        INCLUDE "monitor/disk.asm"
        INCLUDE "monitor/fatfile.asm"
        INCLUDE "monitor/bdosdisk.asm"
        INCLUDE "monitor/dma.asm"
        ELSE
        INCLUDE "disk.asm"
        INCLUDE "fatfile.asm"
        INCLUDE "bdosdisk.asm"
        INCLUDE "dma.asm"
        ENDIF

; page0_template. Unused 256-byte guest image. cpm_page0 plants the CCP page.
; The product client does not enter through this image.
        IF !PRODUCT
; 0x0000 is JP mon_break. 0x0005 is JP bdos_unready. The word at
; 0x0035 is 0xF000. bank_go loads SP from that word. The JPs after
; 0x0005 are packed. They are not on the RST boundaries.
; 0x0066 stays zero. NMI is not handled.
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
        defs 0x66-0x37
        defs 256-0x66
page0_pad_end:

IF page0_pad_end - page0_template != 256
        ERROR "page0 template is not 256 bytes"
ENDIF
        ENDIF

; MBR formatter. Lives past the seated code so flash can program it
; without moving a call in sector 0. format_go jumps here.
fmt_mbr:
        ld a, (card_ok)
        or a
        ret z
        ld hl, disksec
        ld de, totsec
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, part_lba
        ld de, fm_2048
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        call fm_fit
        jr c, fm_lay
        ld hl, part_lba
        ld de, const32
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        call fm_fit
        ret nc

fm_lay:
        call fm_abs
        call fm_mbr
        ld hl, const0
        call lba_load
        call put_lba
        ret nc
        call sec_zero
        ld hl, const1
        call lba_load
        call put_lba
        ret nc
        ld hl, disksec
        call lba_load
        ld hl, lba
        call u32_dec
        call put_lba
        ret nc
        call vbr_store
        ld hl, part_lba
        ld de, secbuf+28
        ld bc, 4
        ldir
        ld hl, part_lba
        call lba_load
        call put_lba
        ret nc
        ld hl, const6
        call fm_vol
        call put_lba
        ret nc
        call fsinfo_store
        ld hl, const1
        call fm_vol
        call put_lba
        ret nc
        ld hl, const7
        call fm_vol
        call put_lba
        ret nc
        call fat_head
        ld hl, const32
        call fm_vol
        call put_lba
        ret nc
        ld hl, lba
        ld de, fatsz
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        call put_lba
        ret nc
        call sec_zero
        ld hl, work
        ld de, fatsz
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, work
        call u32_dec
        ret c

fm_z:
        ld hl, work
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        jp z, fm_root
        ld hl, lba
        ld de, const1
        call u32_sub
        jr fm_rest

fm_rest:
        ld hl, lba
        ld de, const32
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, lba
        ld de, part_lba
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, lba
        call u32_inc
        ld hl, work
        ld de, fatsz
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, work
        call u32_dec
fm_loop:
        ld hl, work
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        jr z, fm_second
        call put_lba
        ret nc
        ld hl, lba
        call u32_inc
        ld hl, work
        call u32_dec
        jr fm_loop

fm_second:
        ld hl, lba
        ld de, const32
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, lba
        ld de, fatsz
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, lba
        ld de, part_lba
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, lba
        call u32_inc
        ld hl, work
        ld de, fatsz
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, work
        call u32_dec
fm_loop2:
        ld hl, work
        ld a, (hl+)
        or (hl+)
        or (hl+)
        or (hl)
        jp z, fm_root
        call put_lba
        ret nc
        ld hl, lba
        call u32_inc
        ld hl, work
        call u32_dec
        jr fm_loop2

fm_root:
        call sec_zero
        ld hl, database
        call lba_load
        ld a, (vol_csize)
        ld (try_cs), a
fm_r:
        call put_lba
        ret nc
        ld hl, lba
        call u32_inc
        ld hl, try_cs
        dec (hl)
        jr nz, fm_r
        ld hl, rootclus
        ld de, const2
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        xor a
        ld (ls_fok), a
        ld (fsi_dirty), a
        ld a, 1
        ld (vol_ok), a
        scf
        ret

fm_fit:
        ld hl, totsec
        ld de, disksec
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld hl, totsec
        ld de, part_lba
        call u32_sub
        ret c
        jp geom_pick

fm_abs:
        ld hl, fatbase
        ld de, part_lba
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, database
        ld de, part_lba
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, rootlba
        ld de, part_lba
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ret

fm_vol:
        call lba_load
        ld hl, lba
        ld de, part_lba
        or a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        ld a, (de+)
        adc a, (hl)
        ld (hl+), a
        dec hl
        dec hl
        dec hl
        dec hl
        ret

fm_mbr:
        call sec_zero
        ld hl, secbuf+446
        xor a
        ld (hl+), a
        ld (hl+), 0xFE
        ld (hl+), 0xFF
        ld (hl+), 0xFF
        ld (hl+), 0x0C
        ld (hl+), 0xFE
        ld (hl+), 0xFF
        ld (hl), 0xFF
        ld hl, part_lba
        ld de, secbuf+454
        ld bc, 4
        ldir
        ld hl, totsec
        ld de, secbuf+458
        ld bc, 4
        ldir
        ld a, 0x55
        ld (secbuf+510), a
        ld a, 0xAA
        ld (secbuf+511), a
        ret

fm_2048:  defb 0, 8, 0, 0

; do_rm, do_cp, and do_mv follow ya_rm, ya_cp, and ya_mv in CPM-IDE
; common/yash.c. A directory is refused as a file. rm also refuses a
; read-only file, marks the name deleted, then frees the chain. cp copies
; the chain through secbuf and then replaces an existing file. mv renames
; in the same directory, or plants the old cluster in the new directory
; and deletes the old name without freeing the chain.
; A relative destination uses the directory saved before the source walk.
; * and ? in the source leaf match every file in that directory. . is the
; working directory and .. is the parent. A directory destination keeps
; each raw 11-byte source name. A pattern that matches nothing prints
; no file. The pattern stops at the first refused entry. Earlier
; entries stay done, and the refused name is printed before the line.
; cp refuses a read-only destination. Success prints nothing.
; Call. line holds the text. Return. Done, or a message.
; Clobber. AF, BC, DE, HL.

do_rm:
        xor a
        ld (gl_loop), a
        ld hl, line
        call next_tok
        jp nc, do_need
        ld (cp_src), hl
        call ensure_vol
        jp nc, fmt_nd
        call path_save
        ld hl, (cp_src)
        call cp_leafwild
        jr nc, rm_one
        xor a
        ld (gl_kind), a
        jp cp_many

rm_one:
        ld hl, (cp_src)
        call cp_open
        jp nc, cp_miss
rm_body:
        ld a, (dirent+11)
        and 0x11
        jp nz, cp_deny
        IF PRODUCT
        call claim_take
        jp nc, cp_deny
        ENDIF
        ld hl, file_clus
        call ent_clus
        ld a, 0xE5
        ld (dirent), a
        call dir_store
        jp nc, cp_disk
        ld hl, clus
        ld de, file_clus
        call dw_copy
        call clus_ge2m
        jp nc, cp_ok
        call free_chain
        jp cp_ok

do_cp:
        xor a
        ld (gl_loop), a
        ld (gl_mode), a
        ld hl, line
        call next_tok
        jp nc, do_need
        ld (cp_src), hl
        call next_tok
        jp nc, do_need
        ld (cp_dst), hl
        call ensure_vol
        jp nc, fmt_nd
        call path_save
        call cp_dstdir
        jp c, cp_todir
        or a
        ret nz
        ld hl, (cp_dst)
        call cp_leafwild
        jp c, cp_deny
        ld hl, (cp_src)
        call cp_leafwild
        jp c, cp_deny
cp_one:
        ld hl, (cp_src)
        call cp_open
        jp nc, cp_miss
cp_body:
        ld a, (dirent+11)
        and 0x10
        jp nz, cp_deny
        ld hl, file_clus
        call ent_clus
        ld hl, file_size
        ld de, dirent+28
        call dw_copy
        ld hl, fl_left
        ld de, file_size
        call dw_copy
        ld hl, mk_name
        ld de, name11
        ld b, 11
        call mk_namecp
        ld hl, mk_parent
        ld de, dir_clus
        call dw_copy
        call path_restore
        ld a, (gl_mode)
        or a
        jr z, cp_sv2
        ld hl, cwd_clus
        ld de, gl_dst
        call dw_copy
        call dir_use_cwd
        call cp_keep
        jr cp_held
cp_sv2:
        call path_save
        ld hl, (cp_dst)
        call cp_walk
        jp nc, cp_miss
        call cp_keep
cp_held:
        ld a, (gl_mode)
        or a
        jr z, cp_claim
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
cp_claim:
        IF PRODUCT
        call claim_take
        jp nc, cp_deny
        ENDIF
        call cp_idsame
        jp z, cp_ok
        ld hl, mk_dc
        call u32_zero
        ld a, (file_size)
        ld hl, file_size+1
        or (hl+)
        or (hl+)
        or (hl)
        jr z, cp_put
        call cp_chain
        jp nc, cp_drop

cp_put:
        call cp_putent
        jp nc, cp_drop
        jp cp_ok

do_mv:
        xor a
        ld (gl_loop), a
        ld (gl_mode), a
        ld hl, line
        call next_tok
        jp nc, do_need
        ld (cp_src), hl
        call next_tok
        jp nc, do_need
        ld (cp_dst), hl
        call ensure_vol
        jp nc, fmt_nd
        call path_save
        call cp_dstdir
        jp c, mv_todir
        or a
        ret nz
        ld hl, (cp_dst)
        call cp_leafwild
        jp c, cp_deny
        ld hl, (cp_src)
        call cp_leafwild
        jp c, cp_deny
mv_one:
        ld hl, (cp_src)
        call cp_open
        jp nc, cp_miss
mv_body:
        ld a, (dirent+11)
        and 0x10
        jp nz, cp_deny
        IF PRODUCT
        call claim_take
        jp nc, cp_deny
        ENDIF
        ld a, (dirent+11)
        ld (mk_letter), a
        ld hl, file_clus
        call ent_clus
        ld hl, fl_left
        ld de, dirent+28
        call dw_copy
        ld hl, mk_name
        ld de, name11
        ld b, 11
        call mk_namecp
        ld hl, mk_parent
        ld de, dir_clus
        call dw_copy
        call path_restore
        ld a, (gl_mode)
        or a
        jr z, mv_sv2
        ld hl, cwd_clus
        ld de, gl_dst
        call dw_copy
        call dir_use_cwd
        call cp_keep
        jr mv_held
mv_sv2:
        call path_save
        ld hl, (cp_dst)
        call cp_walk
        jp nc, cp_miss
        call cp_keep
mv_held:
        ld a, (gl_mode)
        or a
        jr z, mv_claim
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
mv_claim:
        IF PRODUCT
        call claim_take
        jp nc, cp_deny
        ENDIF
        call cp_idsame
        jp z, cp_ok
        call dir_find
        jr nc, mv_new
        ld a, (dirent+11)
        and 0x10
        jp nz, cp_deny
        jp mv_exist

mv_new:
        call cp_parsame
        jp nz, mv_xdir
        ld hl, dir_clus
        ld de, mk_parent
        call dw_copy
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
        call dir_find
        jp nc, cp_disk
        ld a, (gl_mode)
        or a
        jr nz, mv_store
        call cp_leafdst
        jp nc, cp_disk
mv_store:
        ld hl, dirent
        ld de, name11
        ld b, 11
        call mk_namecp
        call dir_store
        jp nc, cp_disk
        jp cp_ok

mv_xdir:
        ld hl, dir_clus
        ld de, mk_dotpar
        call dw_copy
        ld a, (gl_mode)
        or a
        jr z, mvx_leaf
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
        jr mvx_slot
mvx_leaf:
        call cp_leafdst
        jp nc, cp_disk
mvx_slot:
        call mv_slot
        jp nc, cp_disk
        ld hl, dir_clus
        ld de, mk_parent
        call dw_copy
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
        call dir_find
        jp nc, cp_disk
        ld a, 0xE5
        ld (dirent), a
        call dir_store
        jp nc, cp_disk
        jp cp_ok

; cp_todir. Destination is a directory. One file keeps its name.
; A wildcard source copies every matching file into that directory.
cp_todir:
        ld a, 1
        ld (gl_mode), a
        ld (gl_kind), a
        ld hl, (cp_src)
        call cp_leafwild
        jp nc, cp_one
        jp cp_many

; mv_todir. Same landing rule as cp_todir. The chain is not copied.
mv_todir:
        ld a, 1
        ld (gl_mode), a
        ld a, 2
        ld (gl_kind), a
        ld hl, (cp_src)
        call cp_leafwild
        jp nc, mv_one
        jp cp_many

; cp_many. The source leaf is a pattern. gl_kind is 0 rm, 1 cp, 2 mv.
; The destination for cp and mv is the directory in gl_dst.
; Each match runs the single-file body. gl_loop makes success return
; to wscan so the scan can resume. A refusal clears gl_loop after the
; name is printed, and wscan returns to the command loop. A directory
; is skipped. . and .. are directories. The pattern stops at the first
; refused entry. Earlier entries stay done. Call. Path saved. Return.
; Through cp_ok or an error line. Clobber. AF, BC, DE, HL.
cp_many:
        ld a, 1
        ld (gl_loop), a
        ld hl, (cp_src)
        call cp_srcdir
        jp nc, cp_miss
        ld hl, gl_src
        ld de, cwd_clus
        call dw_copy
        xor a
        ld (gl_any), a
        ld hl, 0
        ld (gl_i), hl

wscan:
        ld hl, dir_clus
        ld de, gl_src
        call dw_copy
        ld hl, gl_pat
        ld de, name11
        ld bc, 11
        ldir
        ; 4096 entries is the end of the directory, not a card failure.
        ld hl, (gl_i)
        ld a, h
        cp 16
        jp nc, wx_done
        ld (dir_i), hl
        call dir_load
        jp nc, wx_io
        ld a, (dirent)
        or a
        jp z, wx_done
        cp 0xE5
        jp z, wx_nx
        ld a, (dirent+11)
        and 0x0F
        cp 0x0F
        jp z, wx_nx
        ld a, (dirent+11)
        and 0x08
        jp nz, wx_nx
        ld a, (dirent+11)
        and 0x10
        jp nz, wx_nx
        call yls_match
        jp nz, wx_nx
        ld hl, (dir_i)
        inc hl
        ld (gl_i), hl
        ld hl, mk_name
        ld de, dirent
        ld b, 11
        call mk_namecp
        ld a, 1
        ld (gl_any), a
        call wx_file
        ; A refusal clears gl_loop. put_str returns here either way.
        ld a, (gl_loop)
        or a
        ret z
        jp wscan

wx_nx:
        ld hl, (dir_i)
        inc hl
        ld (gl_i), hl
        ld a, h
        cp 16
        jp c, wscan

wx_done:
        xor a
        ld (gl_loop), a
        ld a, (gl_any)
        or a
        jp z, cp_miss
        jp cp_ok

wx_io:
        xor a
        ld (gl_loop), a
        jp cp_disk

; wx_file. Open the staged name and run the kind. Success returns
; to wscan with gl_loop still set. An error prints the name, clears
; gl_loop, and returns so wscan leaves the walk.
wx_file:
        ld hl, dir_clus
        ld de, gl_src
        call dw_copy
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
        call dir_find
        jp nc, cp_miss
        ld a, (gl_kind)
        or a
        jp z, rm_body
        dec a
        jp z, cp_body
        jp mv_body

; cp_dstdir. Carry when the destination token is a directory.
; . and .. qualify. A wildcard leaf does not. The cluster is gl_dst.
; The working directory is restored. Call. Path saved, cp_dst set.
; Return. Carry set, or clear with A = 0 when it is not a directory
; and A = 1 when the path-full line is already printed.
; Clobber. AF, BC, DE, HL.
cp_dstdir:
        ld hl, (cp_dst)
        call cp_leafwild
        jr c, cdd_no
        ld hl, (cp_dst)
        call path_go
        jr nc, cdd_bad
        ld hl, gl_dst
        ld de, cwd_clus
        call dw_copy
        call path_restore
        scf
        ret

cdd_bad:
        push af
        call path_restore
        pop af
        or a
        ret

cdd_no:
        xor a
        ret

; cp_leafwild. Carry when the leaf contains * or ?.
; Call. HL at the token. Return. HL unchanged.
; Clobber. AF, DE.
cp_leafwild:
        push hl
        ld de, hl
clw_s:
        ld a, (hl+)
        or a
        jr z, clw_at
        cp ' '
        jr z, clw_at
        cp '/'
        jr nz, clw_s
        ld de, hl
        jr clw_s

clw_at:
        ld a, (de)
        or a
        jr z, clw_no
        cp ' '
        jr z, clw_no
        cp '*'
        jr z, clw_y
        cp '?'
        jr z, clw_y
        inc de
        jr clw_at

clw_y:
        pop hl
        scf
        ret

clw_no:
        pop hl
        or a
        ret

; cp_srcdir. Enter the parent of the source leaf and pack the pattern.
; Call. HL at the token. Return. Carry set, gl_pat holds the pattern,
; and the working directory is the parent. Carry clear as cp_open.
; Clobber. AF, BC, DE, HL.
cp_srcdir:
        call cp_split
        ret nc
        ex de, hl
        call wild_pack
        jr nc, csr_bad
        ld hl, name11
        ld de, gl_pat
        ld bc, 11
        ldir
        call dir_use_cwd
        scf
        ret

csr_bad:
        xor a
        ret

; cp_open. Open the leaf of the token at HL. The working directory
; becomes the parent. Call. HL at the token. Return. Carry set with
; dirent staged. Carry clear, A = 0 when missing, A = 1 when the
; path-full line is already printed.
; Clobber. AF, BC, DE, HL.
cp_open:
        call cp_walk
        ret nc
        call dir_find
        ret c
        xor a
        ret

; cp_walk. Walk every component except the leaf and pack the leaf.
; A token with no slash uses the working directory.
; Call. HL at the token. Return. Carry set, name11 packed, dir_clus
; is the parent. Carry clear as cp_open.
; Clobber. AF, BC, DE, HL.
cp_walk:
        call cp_split
        ret nc
        ex de, hl
        call name_pack
        jr nc, cw_miss
        call dir_use_cwd
        scf
        ret

cw_miss:
        xor a
        ret

; cp_split. Walk every component except the leaf.
; Call. HL at the token. Return. Carry set and HL at the leaf. The
; working directory is the parent. Carry clear as cp_open.
; Clobber. AF, BC, DE, HL.
cp_split:
        ld (cp_tok), hl
        xor a
        ld (cp_sl), a
        ld de, hl
cs_sc:
        ld a, (hl)
        or a
        jr z, cs_dn
        cp ' '
        jr z, cs_dn
        cp '/'
        jr nz, cs_nx
        ld (cp_at), hl
        ld a, 1
        ld (cp_sl), a
cs_nx:
        inc hl
        jr cs_sc

cs_dn:
        ld a, (cp_sl)
        or a
        jr z, cs_cwd
        ld hl, (cp_at)
        or a
        sbc hl, de
        jr z, cs_root
        add hl, de
        ld (hl), 0
        push hl
        ld hl, (cp_tok)
        call path_go
        pop hl
        ld (hl), '/'
        jr nc, cs_bad
        inc hl
        scf
        ret

cs_root:
        call pg_root
        ld hl, (cp_at)
        inc hl
        scf
        ret

cs_cwd:
        ld hl, (cp_tok)
        scf
        ret

cs_bad:
        or a
        ret nz
        xor a
        ret

; cp_keep. Remember the destination directory.
; The leaf stays in the command line and is packed again after the
; card walk, which reuses name11.
; Call. cp_walk succeeded. Return. mk_dotpar staged.
; Clobber. AF, DE, HL.
cp_keep:
        ld hl, mk_dotpar
        ld de, dir_clus
        jp dw_copy

; cp_leaf. Pack the leaf of the token at HL into name11.
; A slash selects the last component. (hl+) has passed that slash,
; so DE takes HL and name_pack reads the leaf. Call. HL at the token.
; Return. Carry set on a legal name. Clobber. AF, DE, HL.
cp_leaf:
        ld de, hl
cfl_s:
        ld a, (hl+)
        or a
        jr z, cfl_d
        cp ' '
        jr z, cfl_d
        cp '/'
        jr nz, cfl_s
        ld de, hl
        jr cfl_s

cfl_d:
        jp name_pack

; cp_leafdst. Pack the destination token into name11.
; Call. cp_dst staged. Return. Carry set on a legal name.
; Clobber. AF, BC, DE, HL.
cp_leafdst:
        ld hl, (cp_dst)
        jr cp_leaf

; cp_parsame. Compare the source directory with the destination directory.
; Call. Both staged. Return. Z when they are the same cluster.
; Clobber. AF.
cp_parsame:
        ld hl, mk_parent
        ld de, mk_dotpar
        jp u32_cmp

; cp_idsame. Z when the source and the destination are the same name
; in the same directory. That pair is a no-op.
; Call. Names and directories staged. Return. Z when identical.
; Clobber. AF, BC, DE, HL.
cp_idsame:
        call cp_parsame
        ret nz
        ld hl, mk_name
        ld de, name11
        ld b, 11
cpi_l:
        ld a, (de)
        cp (hl)
        ret nz
        inc hl
        inc de
        djnz cpi_l
        xor a
        ret

; cp_chain. Copy file_size bytes from file_clus into a new chain.
; One sector moves through secbuf. clus_lba does not use secbuf, so the
; destination sector is addressed after the source read. fat_get runs
; after the write. A remaining size of 512 bytes ends the copy.
; The copy does not allocate a cluster past the file size.
; Call. Source staged. Return. Carry set, mk_dc is the
; first cluster. Carry clear and A = 0 on a card failure.
; Clobber. AF, BC, DE, HL.
cp_chain:
        call cp_hint
        call alloc_clus
        jp nc, cp_cfl
        ld hl, mk_dc
        ld de, clus
        call dw_copy
        ld hl, mk_save
        ld de, clus
        call dw_copy
        xor a
        ld (file_sec), a
cp_sec:
        ld hl, clus
        ld de, file_clus
        call dw_copy
        call clus_lba
        jp nc, cp_cfl
        call cp_addsec
        call sd_read
        jp nc, cp_cfl
        ld hl, clus
        ld de, mk_save
        call dw_copy
        call clus_lba
        jp nc, cp_cfl
        call cp_addsec
        call sd_write
        jp nc, cp_cfl
        ld a, (file_size+3)
        or a
        jr nz, cp_sub
        ld a, (file_size+2)
        or a
        jr nz, cp_sub
        ld a, (file_size+1)
        cp 2
        jp c, cp_fin
        jr nz, cp_sub
        ld a, (file_size)
        or a
        jp z, cp_fin

cp_sub:
        ld hl, file_size
        ld de, cp_512
        call u32_sub
        ld hl, vol_csize
        ld a, (file_sec)
        inc a
        ld (file_sec), a
        cp (hl)
        jp c, cp_sec
        xor a
        ld (file_sec), a
        ld hl, clus
        ld de, file_clus
        call dw_copy
        call fat_get
        jp nc, cp_cfl
        call fat_cont
        jp nc, cp_cfl
        ld hl, file_clus
        ld de, fatent
        call dw_copy
        call cp_hint
        call alloc_clus
        jp nc, cp_cfl
        ld hl, mk_clu
        ld de, clus
        call dw_copy
        ld hl, clus
        ld de, mk_save
        call dw_copy
        ld hl, fatent
        ld de, mk_clu
        call dw_copy
        call fat_put
        jr c, cp_linked
        ld hl, clus
        ld de, mk_clu
        call dw_copy
        call free_chain
        jp cp_cfl

cp_linked:
        ld hl, mk_save
        ld de, mk_clu
        call dw_copy
        jp cp_sec

cp_fin:
        scf
        ret

cp_cfl:
        xor a
        ret

; cp_addsec. Add file_sec to lba. Call. lba is the cluster base.
; Return. lba advanced. Clobber. AF, BC, HL.
cp_addsec:
        ld a, (file_sec)
        or a
        ret z
        ld b, a
cpa_l:
        ld hl, lba
        call u32_inc
        djnz cpa_l
        ret

; cp_hint. A zero allocation hint starts at cluster 3.
; Call. Shell. Return. Hint staged. Clobber. AF, HL.
cp_hint:
        ld hl, clus_next
        ld a, (hl)
        or a
        ret nz
        inc hl
        or (hl)
        ret nz
        ld (hl-), 0
        ld (hl), 3
        ret

; cp_putent. Point the destination name at mk_dc. An existing file
; keeps its name, takes the new chain, and then loses the old chain.
; A directory or a read-only file is refused after the copy, and the
; new chain is freed by the caller. gl_mode already staged the raw
; source name in mk_name. Call. name11 holds the destination name when
; gl_mode is clear. Return. Carry set when the entry is stored. Carry
; clear, A = 1 when the destination is refused, A = 0 when the card
; refuses. Clobber. AF, BC, DE, HL.
cp_putent:
        ld hl, dir_clus
        ld de, mk_dotpar
        call dw_copy
        ld a, (gl_mode)
        or a
        jr z, cpp_leaf
        ld hl, name11
        ld de, mk_name
        ld b, 11
        call mk_namecp
        jr cpp_find
cpp_leaf:
        call cp_leafdst
        ret nc
cpp_find:
        call dir_find
        jr nc, cp_slot
        ld a, (dirent+11)
        and 0x10
        jr z, cp_repl
        ld a, 1
        or a
        ret

; AM_RDO. A read-only destination is refused. A = 1 and carry clear,
; which cp_drop prints as denied after it frees the new chain.
cp_repl:
        ld a, (dirent+11)
        and 0x01
        ret nz
        ld hl, mk_clu
        call ent_clus
        call cp_fill
        call dir_store
        jr nc, cp_pio
        ld hl, clus
        ld de, mk_clu
        call dw_copy
        call clus_ge2m
        jr nc, cp_pyes
        call free_chain
cp_pyes:
        scf
        ret

cp_slot:
        ld hl, 0
        ld (dir_i), hl
cps_l:
        call dir_load
        jr nc, cp_pio
        ld a, (dirent)
        or a
        jr z, cps_hit
        cp 0xE5
        jr z, cps_hit
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, h
        cp 16
        jr c, cps_l

cp_pio:
        xor a
        ret

cps_hit:
        ld hl, dirent
        ld de, name11
        ld b, 11
        call mk_namecp
        xor a
        ld b, 21
cps_z:
        ld (hl+), a
        djnz cps_z
        call cp_fill
        call dir_store
        ret c
        xor a
        ret

; cp_fill. Store archive, mk_dc, and the original size in dirent.
; Call. dirent holds the entry. Return. Fields stored.
; Clobber. AF, DE, HL.
cp_fill:
        ld a, 0x20
        ld (dirent+11), a
        ld a, (mk_dc)
        ld (dirent+26), a
        ld a, (mk_dc+1)
        ld (dirent+27), a
        ld a, (mk_dc+2)
        ld (dirent+20), a
        ld a, (mk_dc+3)
        ld (dirent+21), a
        ld hl, dirent+28
        ld de, fl_left
        jp dw_copy

; mv_slot. Create the destination entry with the source attribute,
; cluster, and size. The chain is not copied. Call. name11 packed,
; dir_clus is the destination directory. Return. Carry set when stored.
; Carry clear and A = 0 when the card refuses.
; Clobber. AF, BC, DE, HL.
mv_slot:
        ld hl, 0
        ld (dir_i), hl
mvs_l:
        call dir_load
        jr nc, mvs_io
        ld a, (dirent)
        or a
        jr z, mvs_hit
        cp 0xE5
        jr z, mvs_hit
        ld hl, (dir_i)
        inc hl
        ld (dir_i), hl
        ld a, h
        cp 16
        jr c, mvs_l

mvs_io:
        xor a
        ret

mvs_hit:
        ld hl, dirent
        ld de, name11
        ld b, 11
        call mk_namecp
        xor a
        ld b, 21
mvs_z:
        ld (hl+), a
        djnz mvs_z
        ld a, (mk_letter)
        ld (dirent+11), a
        ld a, (file_clus)
        ld (dirent+26), a
        ld a, (file_clus+1)
        ld (dirent+27), a
        ld a, (file_clus+2)
        ld (dirent+20), a
        ld a, (file_clus+3)
        ld (dirent+21), a
        ld hl, dirent+28
        ld de, fl_left
        call dw_copy
        call dir_store
        ret c
        xor a
        ret

; cp_drop. Free a chain that cp built and then refused.
; A = 1 prints denied. A = 0 prints no disk.
; Call. mk_dc is the chain, or zero. Return. Printed.
; Clobber. AF, BC, DE, HL.
cp_drop:
        push af
        ld hl, clus
        ld de, mk_dc
        call dw_copy
        call clus_ge2m
        jr nc, cpd_a
        call free_chain
cpd_a:
        pop af
        or a
        jr nz, cp_deny
        jp cp_disk

; gl_say. Print the pattern name when a scan is in progress.
; Call. mk_name staged. Return. Printed, or skipped when gl_loop is
; clear. Clobber. AF, BC, DE, HL.
gl_say:
        ld a, (gl_loop)
        or a
        ret z
        ld hl, mk_name
        call pw_name
        ld a, 10
        jp sh_putc

cp_miss:
        IF PRODUCT
        call claim_all_drop
        ENDIF
        or a
        jr nz, cp_ok
        call gl_say
        call path_restore
        xor a
        ld (gl_loop), a
        ld hl, s_nofile
        jp put_str

cp_deny:
        IF PRODUCT
        call claim_all_drop
        ENDIF
        call gl_say
        call path_restore
        xor a
        ld (gl_loop), a
        ld hl, s_denied
        jp put_str

mv_exist:
        IF PRODUCT
        call claim_all_drop
        ENDIF
        call gl_say
        call path_restore
        xor a
        ld (gl_loop), a
        ld hl, s_exists
        jp put_str

cp_disk:
        IF PRODUCT
        call claim_all_drop
        ENDIF
        call gl_say
        call path_restore
        xor a
        ld (gl_loop), a
        ld hl, s_nodisk
        jp put_str

cp_ok:
        IF PRODUCT
        call claim_all_drop
        ENDIF
        ld a, (gl_loop)
        or a
        ret nz
        jp path_restore

; dw_copy. Copy four bytes. HL is the destination. DE is the source.
; Both advance. BC stays. Call. Pointers staged. Return. Copied.
; Clobber. AF, DE, HL.
dw_copy:
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ld a, (de+)
        ld (hl+), a
        ret

cp_512: defb 0, 2, 0, 0

        IF !PRODUCT
        SECTION code_common
        ORG 0xF000
        ENDIF

; C = BBR, HL = dest in that bank, DE = source, copy_n = count.
; Restores BBR 0. A count of 0 copies nothing. LDIR would copy 65536.
; Counts of DMA_MIN and above use DMA0 cycle steal.
; copy_to_bank. Copy into a bank. HL is the destination. DE is the source.
; Call. C holds the BBR. copy_n holds the count. Return. BBR is 0.
; Clobber. AF, BC, DE, HL.
copy_to_bank:
        IF PRODUCT
        di
        ld a, BBR_SHELL
        ld (dma_src_bbr), a
        ld a, c
        ld (dma_dst_bbr), a
        ld (dma_dst), hl
        ld (dma_src), de
        push hl
        ld hl, (copy_n)
        ld (dma_len), hl
        pop hl
        call dma_span
        ei
        ret
        ELSE
        di
        xor a
        out0 (BBR), a
        call dma_to
        ei
        ret
        ENDIF

; C = BBR, HL = source in that bank, DE = dest, copy_n = count.
; copy_from_bank. Copy out of a bank. HL is the source. DE is the destination.
; A count of 0 copies nothing. Counts of DMA_MIN and above use DMA0.
; Call. C holds the BBR. copy_n holds the count. Return. BBR is 0.
; Clobber. AF, BC, DE, HL.
copy_from_bank:
        IF PRODUCT
        di
        ld a, c
        ld (dma_src_bbr), a
        ld a, BBR_SHELL
        ld (dma_dst_bbr), a
        ld (dma_src), hl
        ld (dma_dst), de
        push hl
        ld hl, (copy_n)
        ld (dma_len), hl
        pop hl
        call dma_span
        ei
        ret
        ELSE
        di
        xor a
        out0 (BBR), a
        call dma_from
        ei
        ret
        ENDIF

; ldir_window. LDIR while the bank in A is mapped.
; The shell body would vanish on that BBR write, so this stays in common.
; Call. A holds the BBR. HL is the source. DE is the destination.
; BC is the count. Return. BBR is 0. Interrupts stay disabled.
; Clobber. AF, BC, DE, HL.
ldir_window:
        IF PRODUCT
        ld (dma_src_bbr), a
        ld (dma_dst_bbr), a
        ld (dma_src), hl
        ld (dma_dst), de
        ld (dma_len), bc
        jp dma_span
        ELSE
        out0 (BBR), a
        ldir
        xor a
        out0 (BBR), a
        ret
        ENDIF

; C = BBR, HL = address in that bank. Does not return.
; bank_go. Enter a bank. Assumes the bank holds the template; a cold bank
; or a cold page refuses. Call. C holds the BBR. Return. Never on entry;
; returns here on guest break.
; The product client enters through FN_CLIENT.
        IF !PRODUCT
bank_go:
        di
        call led_bank
        out0 (BBR), c
        ld sp, (0x0035)
        ld a, STAT0_RIE
        out0 (STAT0), a
        out0 (STAT1), a
        ei
        jp (hl)
        ENDIF

; Copy the ROM CCP into the selected bank and enter it.
; ccp_warm. CCP warm entry. Enters the ROM CCP in cpm_bank.
; A zero cpm_bbr means bank 7. Reloads on JP 0, on BDOS function 0,
; and on TPA return. Drive rows and locks stay.
; A client return keeps the logged user and drive, and the I/O byte.
; The shell and a bank step enter on drive A, user 0, with I/O byte 0.
; A zero cpm_bbr is bank 7 or the reset stub. That path does not read
; address 3. Call. cpm_bbr set. Return. On CCP exit.
; The product path creates the kernel client. Bank 1 is client 0.
ccp_warm:
        IF PRODUCT
        jp ccp_client
        ENDIF
        IF PRODUCT
; ccp_client. Start one kernel client. cpm_bank is 1 through 7.
; Client 0 is bank 1. A client that is already running takes this
; port, and the shell waits with no port. A new client takes this
; port too when the shell owns one, so a mount enters the client.
; A shell with no port leaves the new client detached and says so.
; A refused bind prints busy.
; Call. cpm_bank set. Return. Started, attached, or after busy.
ccp_client:
        ld a, (cpm_bank)
        or a
        jp z, do_b0
        dec a
        ld e, a
        ld b, 0
        ld c, FN_CLIENT
        call syscall
        cp 0xFF
        jp z, ccp_attach
        ; A new client takes this port when the shell owns one.
        ld a, (cpm_bank)
        dec a
        ld e, a
        ld d, 0
        push de
        call sh_owned
        pop de
        jp nz, ccp_detached
        jp ccp_attach
ccp_busy:
        ld hl, s_clbusy
        jp put_str
s_clbusy:
        defm "busy", 10, 0
ccp_detached:
        ld hl, s_clnoport
        jp put_str
s_clnoport:
        defm "client no port", 10, 0

go_rm:
        jp do_rm

go_cp:
        jp do_cp

go_mv:
        jp do_mv

go_disk:
        jp do_disk

go_cd:
        jp do_cd

go_pwd:
        jp do_pwd

go_ls:
        jp do_ls

go_cpm:
        jp do_cpm

go_format:
        jp do_format

go_mkcpm:
        jp do_mkcpm

go_xget:
        jp do_xget

s_shellp:
        defm "shell", 0
        ELSE
        di
        ld sp, STACK_TOP
        xor a
        ld (cw_log), a
        in0 a, (BBR)
        ld hl, cpm_bbr
        cp (hl)
        jr nz, cw_arm
        or a
        jr z, cw_arm
        ld a, (bd_user)
        and 0x0F
        add a, a
        add a, a
        add a, a
        add a, a
        ld c, a
        ld a, (bd_drive)
        and 0x0F
        or c
        ld (cw_log), a
        ld a, (3)
        ld (cw_io), a
        jr cw_set

cw_arm:
        call io_arm
cw_set:
        ld a, (cpm_bbr)
        or a
        jr nz, cw_bbr
        ld a, 0x80
        ld (cpm_bbr), a
        ld a, 7
        ld (cpm_bank), a
cw_bbr:
        call cpm_load
        call ccp_patch
        call cpm_page0
        xor a
        ld hl, rx_q
        ld (hl+), a
        ld (hl+), a
        ld (hl+), a
        ld (hl), a
        ld a, (cpm_bank)
        ld e, a
        ld d, 0
        ld hl, bank_lock
        add hl, de
        ld (hl), 1
        ld a, (cpm_bank)
        ld (bank_run), a
        call led_bank
        ld a, (cpm_bbr)
        out0 (BBR), a
        ld a, STAT0_RIE
        out0 (STAT0), a
        out0 (STAT1), a
        ei
        ld a, (cw_log)
        ld c, a
        jp 0xE000
        ENDIF

; The product shell does not map a guest bank. These copies stay standalone.
        IF !PRODUCT
; bd_gate. Common entry for a guest disk call. Copies the FCB while
; the bank is mapped, runs bd_rom in ROM, then copies the result back.
; Function 18 keeps the FCB from function 17. The search cursor is
; bd_di. Call. C is the function, DE the parameter. Return. A and L
; hold the result. H and B hold the high byte. Functions 24, 27, and
; 31 use that high byte.
; Clobber. AF, BC, DE, HL.
bd_gate:
        di
        xor a
        ld (bd_dmacopy), a
        ld a, c
        ld (bd_fn), a
        ld (bd_param), de
        ld a, (bd_drive)
        ld (bd_drv_c), a
        ld a, (bd_user)
        ld (bd_usr_c), a
        ld hl, (bd_dmaa)
        ld (bd_dma_c), hl
        ld a, (bd_fn)
        call bdg_fc
        jr nc, bdg_grab
        ld (bd_fptr), de
        ld hl, de
        ld de, bd_fcb
        ld bc, 36
        ldir
; bdg_grab. Write record. Copies the guest DMA into bd_rec.
bdg_grab:
        ld a, (bd_fn)
        cp 21
        jr z, bdg_din
        cp 34
        jr nz, bdg_go

; bdg_din. DMA in. 128 bytes from the guest buffer.
; The guest stack is in the client bank. BBR 0 would push into flash.
bdg_din:
        scf
        call bdg_move
bdg_go:
        ld (bd_sp), sp
        ld sp, STACK_TOP
        xor a
        out0 (BBR), a
        ei
        call bd_rom
        di
        ld a, (cpm_bbr)
        out0 (BBR), a
        ld sp, (bd_sp)
        ld a, (bd_fn)
        call bdg_fc
        jr nc, bdg_dma
        ld hl, bd_fcb
        ld de, (bd_fptr)
        ld bc, 36
        ldir
bdg_dma:
        ld a, (bd_dmacopy)
        or a
        jr z, bdg_ret
        call bdg_move
bdg_ret:
        ld a, (bd_ret_h)
        ld h, a
        ld b, a
        ld a, (bd_ret)
        ld l, a
        ei
        ret

; C when the function's DE is an FCB. A is the function number.
; bdg_fc. FCB gate. Functions that pass a file control block.
; Call. A holds the function. Return. Carry set when DE is an FCB.
; Clobber. F.
bdg_fc:
        cp 15
        jr c, bdg_no
        cp 18
        jr z, bdg_no
        cp 24
        jr z, bdg_no
        cp 27
        jr z, bdg_no
        cp 31
        jr z, bdg_no
        cp 33
        jr c, bdg_yes
        cp 36
        jr c, bdg_yes

; bdg_no. No FCB. Returns carry clear.
bdg_no:
        or a
        ret

; bdg_yes. FCB call. Returns carry set.
bdg_yes:
        scf
        ret

; bdg_move. Move 128 bytes between the guest DMA buffer and bd_rec.
; Call. Carry set copies from the guest. Carry clear copies to the guest.
; The guest stack stays in the client bank, so the copy runs on STACK_TOP.
; Return. Client BBR restored. Interrupts disabled.
; Clobber. AF, BC, DE, HL.
bdg_move:
        ld hl, (bd_dma_c)
        ld de, bd_rec
        jr c, bm_in
        ex de, hl
bm_in:
        ld (bd_msp), sp
        ld sp, STACK_TOP
        in0 a, (BBR)
        push af
        xor a
        out0 (BBR), a
        pop af
        push af
        ld bc, 128
        or a
        call dma_run
        pop af
        out0 (BBR), a
        ld sp, (bd_msp)
        ret

; cpm_load. Load the ROM CCP into the selected bank.
; Copies 0xE000 up to CPM_PATH. The directory record stays.
; One pass moves at most 512 bytes, the size of secbuf.
; Call. Shell. cpm_bbr set. Return. Image staged.
; Clobber. AF, BC, DE, HL.
cpm_load:
        ld hl, 0xE000
cl_lp:
        ex de, hl
        ld hl, CPM_PATH
        or a
        sbc hl, de
        ret c
        ret z
        ld bc, 512
        or a
        sbc hl, bc
        jr nc, cl_have
        add hl, bc
        ld bc, hl
cl_have:
        ex de, hl
        push hl
        ld (copy_n), bc
        ld de, secbuf
        xor a
        ld c, a
        call copy_from_bank
        pop hl
        push hl
        ld de, secbuf
        ld a, (cpm_bbr)
        ld c, a
        call copy_to_bank
        pop hl
        ld bc, (copy_n)
        add hl, bc
        jr cl_lp

; ccp_patch. Point the guest CCP return at ccp_warm.
; The DRI image has JP CMMND1 at CCP_RET, after CALL 0100.
; A program can overwrite that CCP, so the return reloads.
; The patch runs after every load, for the bank in cpm_bbr.
; A byte that is not JP is left alone. Call. Bank 0 mapped.
; Return. Patched or skipped. Clobber. AF, DE, HL.
defc CCP_RET = 0xE75A
ccp_patch:
        di
        ld a, (cpm_bbr)
        out0 (BBR), a
        ld hl, CCP_RET
        ld a, (hl)
        cp 0xC3
        jr nz, cp_dn
        inc hl
        ld de, ccp_warm
        ld (hl+), e
        ld (hl), d
cp_dn:
        xor a
        out0 (BBR), a
        ei
        ret

; cpm_page0. Plant the CCP page zero in the selected bank.
; 0x0000 is JP bios_wboot. 0x0003 is the I/O byte. 0x0005 is JP bdos.
; The word at 0x0035 is 0xF000. NMI is not handled.
; Call. cpm_bbr set. Return. Page zero planted.
; Clobber. AF, BC, DE, HL.
cpm_page0:
        ld hl, secbuf
        ld de, secbuf+1
        ld bc, 255
        ld (hl), 0
        ldir
        ld hl, secbuf
        ld (hl+), 0xC3
        ld de, bios_wboot
        ld (hl+), e
        ld (hl), d
        ld hl, secbuf+5
        ld (hl+), 0xC3
        ld de, bdos
        ld (hl+), e
        ld (hl), d
        ld hl, 0xF000
        ld (secbuf+0x35), hl
        ld a, (cw_io)
        ld (secbuf+3), a
        ld hl, 0
        ld de, secbuf
        ld bc, 256
        ld (copy_n), bc
        ld a, (cpm_bbr)
        ld c, a
        jp copy_to_bank
        ENDIF

; bdos_unready. Guest BDOS trap. CALL 5 in a guest returns 0xFF at once;
; there is no BDOS and no CCP in this image. Call. Guest CALL 5.
; Return. A holds 0xFF. Clobber. AF.
        IF !PRODUCT
bdos_unready:
        ld a, 0xFF
        ret

; mon_break. Shell return. exit, a guest break, or a rotation onto
; the shell lands here, then prints 'Returned' and returns to the
; prompt loop. Call. Break event. Return. To mon_prompt.
mon_break:
        di
        xor a
        out0 (STAT0), a
        out0 (STAT1), a
        out0 (BBR), a
        ld sp, STACK_TOP
        xor a
        ld (bank_run), a
        ld hl, lck_tab
        ld de, lck_tab+1
        ld bc, LCK_N*24-1
        ld (hl), 0
        ldir
        ld hl, s_back
        call put_str
        jp mon_prompt
        ENDIF

; led_hold. Shell lamp. Steady on. Bit 2 clear is on (active low).
; Call. Shell bank mapped. Return. Lamp on. Clobber. AF.
led_hold:
        xor a
        ld (led_mode), a
        IF PRODUCT
        ld (led_mode_c), a
        ENDIF
        ld (led_idle), a
        ld (led_depth), a
        ld (led_image), a
        out (LED_PORT), a
        ret

; led_bank. Guest lamp. Steady off until the console returns to the shell.
; Call. Shell bank mapped. Return. Lamp off. Clobber. AF.
led_bank:
        xor a
        ld (led_depth), a
        ld (led_idle), a
        ld a, LED_BANK
        ld (led_mode), a
        IF PRODUCT
        ld (led_mode_c), a
        ENDIF
        ld a, LED_BIT
        ld (led_image), a
        out (LED_PORT), a
        ret

; prt0_isr. Shell tick. Counts the tick and drives the orange LED.
; HOLD forces the lamp on. BANK forces it off. SLOW toggles every 32
; ticks. FAST toggles every 8 ticks. Call. Hardware interrupt.
; Return. reti. Clobber. AF, HL.
        IF PRODUCT
sh_prt_tick:
        ELSE
prt0_isr:
        ENDIF
        push af
        push hl
        in0 a, (TCR)
        in0 a, (TMDR0L)
        ld hl, tick_count
        inc (hl)
        jr nz, tick_led
        inc hl
        inc (hl)
tick_led:
        call led_apply
; prt_out. Tick exit. Common ISR return.
prt_out:
        pop hl
        pop af
        ei
        reti

; led_apply. Drive port 0x0E bit 2 from led_mode. HOLD forces the lamp
; on. BANK forces it off. SLOW toggles every 32 ticks. FAST toggles
; every 8 ticks. Call. Shell bank mapped. Return. Port updated.
; Clobber. AF, HL.
led_apply:
led_svc:
        ld a, (led_mode)
        or a
        jr z, led_on
        dec a
        jr z, led_off
        ld hl, led_div
        inc (hl)
        ld a, (led_mode)
        cp LED_FAST
        ld a, (hl)
        jr z, led_fast
        and 31
        jr led_edge

led_fast:
        and 7
led_edge:
        ret nz
        ld a, (led_image)
        xor LED_BIT
        jr led_store

led_on:
        xor a
        jr led_store

led_off:
        ld a, LED_BIT
led_store:
        ld (led_image), a
        out (LED_PORT), a
        ret

; asci0_isr. One received byte. A rotation key steps the warm ring.
; Any other byte goes to the shell router. Call. Hardware interrupt.
; Return. reti.
        IF PRODUCT
sh_asci0:
        ELSE
asci0_isr:
        ENDIF
        push af
        in0 a, (STAT0)
        and STAT0_RDRF
        jr z, as_out
        in0 a, (RDR0)
        push bc
        ld c, 0
        jr as_feed

; asci1_isr. Second port. Same path as ASCI0.
        IF PRODUCT
sh_asci1:
        ELSE
asci1_isr:
        ENDIF
        push af
        in0 a, (STAT1)
        and STAT0_RDRF
        jr z, as_out
        in0 a, (RDR1)
        push bc
        ld c, 1
as_feed:
        push de
        push hl
        call io_feed
        pop hl
        pop de
        pop bc
; as_out. Console ISR exit. Common return.
as_out:
        pop af
        ei
        reti

; bank_eat. A holds a console byte. A rotation key steps the ring.
; The product shell leaves those keys in the line.
        IF !PRODUCT
; Carry is set when that key stayed. Carry is clear for any other byte.
; A move does not return. Call. Byte in A. Return. As above.
bank_eat:
        cp 0x1B
        jr z, be_key
        cp 0x1D
        jr z, be_key
        or a
        ret

be_key:
        call bank_key
        scf
        ret

; bank_key. Step from a console key. The caller may be on a guest stack.
; The walk runs on the shell stack with bank 0 mapped. A stay restores
; the bank and the stack. A move does not return.
; Call. A holds 0x1B or 0x1D. Return. Only when the ring stays.
; Clobber. None on a stay.
bank_key:
        di
        push hl
        push de
        push bc
        ld c, a
        in0 a, (BBR)
        ld b, a
        ld hl, sp+0
        ld sp, STACK_TOP
        xor a
        out0 (BBR), a
        ld a, c
        jp bank_walk
        ENDIF

        IF !PRODUCT
; Stage bank 7 is BBR 0x80. This shell runs from flash, so home is 0.
        defc STAGE_BBR = 0x80
        defc FL_HOME_BBR = 0x00
        INCLUDE "flash.asm"
tick_count:     defw 0
        ENDIF
        IF PRODUCT
fl_left:        defs 4
fl_n:           defw 0
fl_step:        defb 0
bh_tmp:         defs 2
        ENDIF
tick_arm:       defw 0
tick_lim:       defw 0
tick_now:       defw 0
copy_n:         defs 4
arg_bank:       defb 0
arg_bank2:      defb 0
arg_bbr:        defb 0
arg_bbr2:       defb 0
arg_org:        defw 0
; one_byte. FSInfo store mode for fsi_commit. 0 writes ls_free. 1 writes $FFFFFFFF.
one_byte:       defb 0
bank_lock:      defs 8
bank_run:       defb 0
line:           defs 80
        IF PRODUCT
; hist_buf. Eight command lines for Ctrl-P and Ctrl-N. 8 * 80 is 640
; bytes in the shell bank, below the pack ceiling. The yash file does
; not carry it: its common window has no room and no budget was taken.
hist_buf:       defs 8 * 80
hist_next:      defb 0
hist_n:         defb 0
hist_pos:       defb 0
        ENDIF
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
vol_nfats:      defb 0
fatbase:        defs 4
rootlba:        defs 4
led_mode:       defb 0
led_idle:       defb 0
led_image:      defb 0
led_div:        defb 0
led_depth:      defb 0
file_miss:      defb 0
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
; xm_mode. 0 polls with C. 1 means a block has started. CRC only.
        IF PRODUCT
; con_raw. 1 while xget is reading a file byte. Those bytes are data.
con_raw:        defb 0
; con_back. 1 when this port has just returned to the shell.
con_back:       defb 0
; con_pfx. One byte per ASCI port. 1 means Ctrl-\ was the last byte
; seen on that port and the next byte may be Ctrl-[ or Ctrl-].
; port_turn owns it. A move, a bind, or con_raw clears the pair.
con_pfx:        defs 2, 0
        ENDIF
xm_mode:        defb 0
pd_nz:          defb 0
dec_num:        defs 6
rx_q:           defs 4
rx_port:        defb 0
io_tty:         defb 0xFF
io_crt:         defb 0xFF
cw_io:          defb 0
rx_turn:        defb 0
rx_buf:         defs 16
cwd_clus:       defs 4
cwd_depth:      defb 0
cwd_path:       defs 88
cpm_have:       defs 8
; cpm_root. One directory snapshot per bank. Slot 0 is unused.
; Banks 1-7. Each slot is CPM_PATH_N bytes. The client page does
; not keep this copy.
        IF PRODUCT
cpm_root:       defs 8*89
        ENDIF
ls_any:         defb 0
ls_fok:         defb 0
fsi_dirty:      defb 0
ls_free:        defs 4
dir_clus:       defs 4
rootclus:       defs 4
dir_sec:        defw 0
dir_hop:        defb 0
cpm_bank:       defb 0
cpm_bbr:        defb 0
cw_log:         defb 0
dvp_alt:        defb 0
drv_tab:        defs 512
lck_tab:        defs LCK_N*24
bd_fn:          defb 0
bd_ret:         defb 0
bd_ret_h:       defb 0
bd_dmacopy:     defb 0
bd_param:       defw 0
bd_fptr:        defw 0
bd_dma_c:       defw 0
bd_drv_c:       defb 0
bd_usr_c:       defb 0
bd_res:         defb 0
bd_sp:          defw 0
bd_msp:         defw 0
bd_di:          defw 0
bd_xn:          defw 0
bd_fcb:         defs 36
bd_rec:         defs 128
bd_off:         defs 4
bd_tmp:         defs 4
bd_skip:        defs 4
bd_bpc:         defw 0
bd_bpc4:        defs 4
bd_left:        defb 0
bd_sector:      defb 0
bd_boff:        defw 0
bd_dst:         defw 0
bd_n:           defb 0
bd_hop:         defb 0

PUBLIC _cpm_bios_canary
_cpm_bios_canary: defw 0
part_lba:       defs 4
disksec:        defs 4
; cp tokens. The shell runs from flash, so these writes stay in common RAM.
; On the product the shell bank is RAM and the same bytes stick there.
cp_tok:         defw 0
cp_at:          defw 0
cp_src:         defw 0
cp_dst:         defw 0
cp_sl:          defb 0
; gl_pat survives one file operation. name11, dir_i, and xm_pkt do not.
; gl_src and gl_dst are directory clusters. gl_i is the next directory
; index. gl_kind is 0 rm, 1 cp, or 2 mv. gl_mode is 1 when the
; destination keeps the raw source name. gl_loop is 1 while a pattern
; scan should continue. A refusal clears it after the name is printed.
; gl_any is 1 after one file matched.
gl_pat:         defs 11
gl_src:         defs 4
gl_dst:         defs 4
gl_i:           defw 0
gl_kind:        defb 0
gl_mode:        defb 0
gl_loop:        defb 0
gl_any:         defb 0

        IF !PRODUCT
spur_isr:
        ei
        reti

defc STACK_LIMIT = STACK_TOP - STACK_BYTES
IF $ > STACK_LIMIT
        ERROR "common RAM overlaps the stack"
ENDIF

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
        defw asci1_isr

        SECTION code_boot

mon_done:
        di
        halt

; fl_reset. Clear CBR, then jump to the stub. start reads common from
; flash only when CBR is 0. This label stays in sector 0. Do not move it.
; Call. From common RAM, after the chip is back in read mode. Return. Never.
fl_reset:
        xor a
        out0 (CBR), a
        out0 (BBR), a
        jp 0

        INCLUDE "ccpimage.asm"
        ELSE
; mon_done. halt command. Stops the CPU.
mon_done:
        di
        halt

; fl_reset. The product burner is the boot ROM entry. flash.asm still
; names this label. Call. Programming done. Return. Never.
fl_reset:
        jp flash_enter

; io_feed. The kernel ASCI service owns the console.
; This shell reads with FN_CONIN. Call. Unused. Return. Immediate.
io_feed:
        ret

shell_end:
        ENDIF
