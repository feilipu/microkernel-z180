; tests/consoles/bank-switch/image/tasks.asm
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
;
; Frozen proof fixture for consoles-bank-switch.
; Three-bank proof tasks. Enter at the task entries; see proof.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Three CP/M banks. Bank 1 and bank 2 share A:. Each has its own C:.
; Bank 3 wedges, and the console relogs it without touching the others.

task_a:
        ld a, 32
        ld (a_left), a
ta_ch:
        ld a, (a_left)
        or a
        jr z, ta_disk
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
        jr ta_ch

ta_disk:
        ld c, 13
        call bdos_call
        or a
        jp nz, fail_a
        ld de, 0x0080
        ld c, 26
        call bdos_call
        ld hl, name_share
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_a
        call fill_11
        xor a
        ld (fcb_work + 32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_a
        ld a, 1
        ld (share_ready), a
        ld hl, deny_ok
        ld a, 1
        call wait_ge
        ; fcb_work is the FCB that wrote the record. Rebuilding it
        ; here would close an empty directory entry over the file.
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_a
        ld hl, name_share
        call set_fcb
        ld a, 3
        ld (fcb_work), a
        ld c, 17
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp nz, fail_m
        ld a, 1
        ld (miss_ok), a
        ld a, 5
        out (PORT_MARK), a
        ld hl, c_ok
        ld a, 1
        call wait_ge
        ld hl, name_hello
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_h
        xor a
        ld (fcb_work + 32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_h
        call ck_hello
        jp nz, fail_h
        ld a, 1
        ld (hello2_ok), a
        ld hl, name_share
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        xor a
        ld (fcb_work + 32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_s
        ld a, (0x0080)
        cp 0x11
        jp nz, fail_s
        ld a, 1
        ld (share2_ok), a
        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_flush
        call puts
        ld a, (flush_n)
        call putdec8
        ld a, 10
        call putc
        ld hl, s_pass
        call puts
        ld a, 1
        out (PORT_STOP), a
        jp proof_done

task_b:
        ld b, 8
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
        ld hl, share_ready
        ld a, 1
        call wait_ge
        ld c, 13
        call bdos_call
        or a
        jp nz, fail_b
        ld de, 0x0080
        ld c, 26
        call bdos_call
        ld hl, name_share
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_b
        xor a
        ld (fcb_work + 32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_b
        ld a, (0x0080)
        cp 0x11
        jp nz, fail_b
        ld a, 1
        ld (read_ok), a
        ld hl, name_share
        call set_fcb
        call fill_11
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp z, fail_d
        ld a, 1
        ld (deny_ok), a
        ld hl, name_other
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_o
        call fill_22
        xor a
        ld (fcb_work + 32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_o
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_o
        ld a, 1
        ld (other_ok), a
        ld hl, name_share
        call set_fcb
        ld a, 3
        ld (fcb_work), a
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_p
        call fill_33
        ld a, 3
        ld (fcb_work), a
        xor a
        ld (fcb_work + 32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_p
        ld a, 3
        ld (fcb_work), a
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_p
        ld a, 1
        ld (priv_ok), a
tb_idle:
        call yield
        jr tb_idle

; First life destroys page zero and the drive byte, then spins.
; Relog plants page zero, zeroes the BDOS block, and enters again.
task_c:
        ld a, (c_life)
        or a
        jr nz, tc_live
        xor a
        ld (0x0005), a
        ld a, 0xFF
        ld (bdos_drive), a
        ld a, 1
        ld (c_wedged), a
        ld (c_life), a
; The page-zero smash stays in place. Yielding keeps the bank
; runnable without burning the rest of the tick, so the other banks
; and the later relog still get the machine.
tc_spin:
        call yield
        jr tc_spin

tc_live:
        ld a, (0x0005)
        cp 0xC3
        jp nz, fail_z
        ld a, (bdos_drive)
        or a
        jp nz, fail_z
        ld c, 13
        call bdos_call
        or a
        jp nz, fail_c
        ld de, 0x0080
        ld c, 26
        call bdos_call
        ld hl, name_hello
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_c
        xor a
        ld (fcb_work + 32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_c
        call ck_hello
        jp nz, fail_c
        ld a, 1
        ld (c_ok), a
tc_idle:
        call yield
        jr tc_idle

bdos_call:
        call 0x0005
        ret

yield:
        ld c, FN_YIELD
        call syscall
        ret

; HL = flag. A = minimum. Yield until the flag reaches it.
wait_ge:
        ld b, a
wg_lp:
        ld a, (hl)
        cp b
        ret nc
        push hl
        push bc
        call yield
        pop bc
        pop hl
        jr wg_lp

set_fcb:
        push hl
        ld hl, fcb_work
        ld b, 36
sf_z:
        xor a
        ld (hl), a
        inc hl
        djnz sf_z
        pop hl
        ld de, fcb_work + 1
        ld bc, 11
        ldir
        ret

fill_11:
        ld a, 0x11
        jr rec_fill

fill_22:
        ld a, 0x22
        jr rec_fill

fill_33:
        ld a, 0x33
rec_fill:
        ld hl, 0x0080
        ld b, 128
fr_lp:
        ld (hl), a
        inc hl
        djnz fr_lp
        ret

ck_hello:
        ld hl, 0x0080
        ld b, 64
        ld c, 0x5A
ck_lp:
        ld a, (hl)
        cp c
        ret nz
        inc c
        inc hl
        djnz ck_lp
        xor a
        ret

; A = value 0..255. Three digits, leading zeros included.
putdec8:
        ld b, 100
        call pd_dig
        ld b, 10
        call pd_dig
        ld b, 1
pd_dig:
        ld c, '0'
pd_lp:
        cp b
        jr c, pd_out
        sub b
        inc c
        jr pd_lp

pd_out:
        push af
        ld a, c
        call putc
        pop af
        ret

fail_a:
        ld e, 'A'
        jp nu_fail

fail_b:
        ld e, 'B'
        jp nu_fail

fail_c:
        ld e, 'C'
        jp nu_fail

fail_h:
        ld e, 'H'
        jp nu_fail

fail_s:
        ld e, 'S'
        jp nu_fail

fail_d:
        ld e, 'D'
        jp nu_fail

fail_o:
        ld e, 'O'
        jp nu_fail

fail_p:
        ld e, 'P'
        jp nu_fail

fail_m:
        ld e, 'M'
        jp nu_fail

fail_z:
        ld e, 'Z'
        jp nu_fail

name_share:     defm "SHARE   TXT"
name_other:     defm "OTHER   TXT"
name_hello:     defm "HELLO   TXT"

fcb_work:       defs 36, 0
a_left:         defb 0

s_fail:         defm "FAIL "
                defb 0
s_flush:        defm "F="
                defb 0
s_pass:         defm "PASS"
                defb 10, 0

; FN_COM is not used in this image. The nucleus still names the copier.
spawn_image:
        ld a, 0xFF
        ret

com_image:
com_end:
