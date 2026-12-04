; tests/consoles/roam/image/tasks.asm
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
; Roam proof tasks. Bank 1 prints As, bank 2 prints Bs, the shell bank
; takes start commands, and started guests print Gs. Enter at the task
; entries; proof runs from proof_main.

; task_a. Bank 1 counter printer. Emits 64 As, counting each on PORT_AS,
; then parks. The console may leave mid-count; the slot keeps the bytes
; and the flush replays them on reattach. Call. Framed once at boot.
; Return. Never returns; parks after the run.
task_a:

        ld a, 64
        ld (a_left), a
ta_ch:

        ld a, (a_left)
        or a
        jr z, ta_park
        dec a
        ld (a_left), a
        ld e, 'A'
        ld c, 2
        call bdos_call
        ld hl, a_sent
        inc (hl)
        ld a, (hl)
        out (PORT_AS), a
        call yield
        jp ta_ch
; ta_park. Parked hang. Yields forever; the bank stays runnable.
ta_park:

        call yield
        jp ta_park

; task_b. Bank 2 counter printer. Emits 16 Bs, counting each on PORT_BS,
; then parks. Call. Framed once at boot. Return. Never returns.
task_b:

        ld b, 16
tb_lp:

        push bc
        ld e, 'B'
        ld c, 2
        call bdos_call
        ld hl, b_sent
        inc (hl)
        ld a, (hl)
        out (PORT_BS), a
        call yield
        pop bc
        djnz tb_lp
; tb_park. Parked hang. Yields forever while detached or attached.
tb_park:

        call yield
        jp tb_park

; task_c. Parked bank. Holds an installed bank with no console traffic
; so the shell and started banks have somewhere to roam from. Call.
; Framed once at boot. Return. Never returns; yields forever.
task_c:

        call yield
        jp task_c

; task_shell. Roam shell on the shell bank. Prints a prompt, starts
; one guest on the first free bank, reports the bank, and parks. There
; is no line editor here: the start-via-shell path is the attach plus
; FN_START, and line editing is proved by the COM proof. Call. Framed
; once at boot. Return. Never returns; parks after the start.
task_shell:

        ld hl, s_prompt
        call puts_line
        ld e, 0xFF
        ld c, FN_START
        call syscall
        cp 0xFF
        jr z, sh_full
        add a, '0'
        ld (sh_bank), a
        ld hl, s_started
        call puts_line
        ld a, (sh_bank)
        ld e, a
        ld c, 2
        call bdos_call
        ld e, 10
        ld c, 2
        call bdos_call
; sh_park. Parked shell. Yields forever; the port roams on.
sh_park:

        call yield
        jr sh_park
; sh_full. No free bank. Prints FULL and parks. Call. Start refused.
; Return. Reported.
sh_full:

        ld hl, s_full
        call puts_line
; sh_fullpark. Parked on full. Yields forever.
sh_fullpark:

        call yield
        jr sh_fullpark

; guest_task. Started guest. Prints 32 Gs so an attach shows a live
; instance, then reports PASS and stops the machine. Call. Framed on
; demand by FN_START. Return. Never; ends at proof_done.
guest_task:

        ld a, (g_sent)
        cp 32
        jr nc, guest_done
        ld e, 'G'
        ld c, 2
        call bdos_call
        ld hl, g_sent
        inc (hl)
        call yield
        jr guest_task
; guest_done. Guest report. Prints PASS and stops the machine.
guest_done:

        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_frep
        call puts
        ld a, (flush_host)
        call putdec3
        ld a, 10
        call putc
        xor a
        out (PORT_BANNER), a
        ld hl, s_gpass
        call puts_line
        ld a, 1
        out (PORT_STOP), a
        jp proof_done
; putdec3. Print A (0-255) as three decimal digits to the banner.
; Call. A holds the value. Return. Printed. Clobber. AF, BC, DE, HL.
putdec3:

        ld b, 0
        ld c, 100
        call putdec_d
        ld c, 10
        call putdec_d
        add a, '0'
        jp putc
; putdec_d. One decimal digit. C holds the place. Call. A/C staged.
putdec_d:

        ld b, '0' - 1
pd_lp:
        inc b
        sub c
        jr nc, pd_lp
        add a, c
        push af
        ld a, b
        call putc
        pop af
        ret

; bdos_call. BDOS call. Calls CALL 5 with C/E/DE staged. Call. C holds
; the function. Return. HL/A hold the status. Clobber. AF, BC, DE, HL.
bdos_call:

        call 0x0005
        ret

; yield. Yield the CPU. Issues FN_YIELD and returns on resume.
; Call. Any task. Return. Resumed. Clobber. AF, BC.
yield:

        ld c, FN_YIELD
        call syscall
        ret

; fail_a. Task A failed. Stops with 'A'.
fail_a:
        ld e, 'A'
        jp nu_fail
; fail_b. Task B failed. Stops with 'B'.
fail_b:
        ld e, 'B'
        jp nu_fail
; fail_s. Shell failed. Stops with 'S'.
fail_s:
        ld e, 'S'
        jp nu_fail
; fail_g. Guest failed. Stops with 'G'.
fail_g:
        ld e, 'G'
        jp nu_fail

; puts_line. Print HL string. Call. HL holds zero-terminated string.
puts_line:
        ld a, (hl)
        or a
        ret z
        push hl
        ld e, a
        ld c, 2
        call bdos_call
        pop hl
        inc hl
        jp puts_line

; FN_START is issued with E set. The spare E slot keeps the syscall
; argument shape while the handler reads E from svc_arg.
cmd_start:      defm "start", 0
cmd_done:       defm "done", 0

s_prompt:       defm "ROAM> ", 0
s_started:      defm "START ", 0
s_full:         defm "FULL", 10, 0
s_gpass:        defm "PASS", 10, 0
s_frep:         defm "F=", 0
s_fail:         defm "FAIL ", 0

a_left:         defb 0
sh_bank:        defb 0
sh_line:        defb 16, 0
                defs 16, 0

; FN_COM is not used in this image. The nucleus still names the copier.
spawn_image:
        ld a, 0xFF
        ret

com_image:
com_end:
