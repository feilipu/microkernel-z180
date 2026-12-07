; src/kernel/flashstream.asm
;
; Copyright (c) December 2026 Phillip Stevens (feilipu)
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
; Product flash programmer. The shell reads the file 512 bytes at a time
; into its disk buffer and calls fl_prog_buf. Each 4 KB sector is erased
; first. This code lives in common RAM because a BBR write unmaps the
; shell bank, including the shell stack. The private stack below is the
; one those calls use. Sector 0 and every address at or above 0x80000
; are refused. DCNTL is internal port 0x32, relocated by ICR 0xC0.

defc FL_DCNTL           = 0xF2

; fl_boot. Cold reset from the flash image. The status line can still
; sit in a Tx ring. Reset disables the ISR that writes those bytes.
; Call. Programming done, shell bank. Return. Never.
PUBLIC fl_boot
fl_boot:
        ei
fb_wait:
        ld a, (asci0TxCount)
        or a
        jr nz, fb_wait
        ld a, (asci1TxCount)
        or a
        jr nz, fb_wait
        di
        xor a
        out0 (BBR), a
        jp 0

; fl_hold. Copy fl_addr to fl_keep. Call. Return. Copied.
PUBLIC fl_hold
fl_hold:
        ld hl, fl_addr
        ld de, fl_keep
        ld bc, 4
        ldir
        ret

; fl_back. Copy fl_keep to fl_addr. Call. Return. Restored.
PUBLIC fl_back
fl_back:
        ld hl, fl_keep
        ld de, fl_addr
        ld bc, 4
        ldir
        ret

; A = BBR, HL = logical address. Clobber. AF, C, HL.
fl_bbr:
        ld a, (fl_addr+1)
        and 0x0F
        ld h, a
        ld a, (fl_addr)
        ld l, a
        ld a, (fl_addr+1)
        and 0xF0
        rrca
        rrca
        rrca
        rrca
        ld c, a
        ld a, (fl_addr+2)
        and 0x0F
        rlca
        rlca
        rlca
        rlca
        or c
        ret

fl_map:
        call fl_bbr
        out0 (BBR), a
        ret

fl_unmap:
        ld a, BBR_SHELL
        out0 (BBR), a
        ret

fl_slow:
        in0 a, (FL_DCNTL)
        ld (fl_dcntl), a
        or 0xC0
        out0 (FL_DCNTL), a
        ret

fl_fast:
        ld a, (fl_dcntl)
        out0 (FL_DCNTL), a
        ret

; Write A at absolute HL. High bytes of the address are 0.
fl_cmd:
        ld (fl_data), a
        ld (fl_addr), hl
        xor a
        ld (fl_addr+2), a
        ld (fl_addr+3), a
        call fl_map
        ld a, (fl_data)
        ld (hl), a
        jp fl_unmap

; AA, 55, then A as the action at 0x5555.
fl_unlock:
        push af
        ld hl, 0x5555
        ld a, 0xAA
        call fl_cmd
        ld hl, 0x2AAA
        ld a, 0x55
        call fl_cmd
        pop af
        ld hl, 0x5555
        jp fl_cmd

; C when fl_addr is a chip sector at or above 0x1000 and below 0x80000.
fl_safe:
        ld a, (fl_addr+3)
        or a
        jr nz, fsa_no
        ld a, (fl_addr+2)
        cp 0x08
        jr nc, fsa_no
        or a
        jr nz, fsa_yes
        ld a, (fl_addr+1)
        and 0xF0
        jr z, fsa_no

fsa_yes:
        scf
        ret

fsa_no:
        xor a
        ld (fl_match), a
        ret

; Poll the mapped address in HL. C when two equal pairs match.
fl_poll:
        ld (fl_log), hl
        xor a
        ld (fl_match), a
        ld h, a
        ld l, a
        ld (fl_timo), hl
        ld a, 0x04
        ld (fl_timo+2), a
        ld hl, (fl_log)
        ld a, (hl)
        ld c, a
fpl_lp:
        ld hl, (fl_log)
        ld a, (hl)
        cp c
        ld c, a
        jr nz, fpl_mis
        ld a, (fl_match)
        inc a
        ld (fl_match), a
        cp 2
        jr z, fpl_ok
        jr fpl_dec

fpl_mis:
        xor a
        ld (fl_match), a
fpl_dec:
        ld hl, fl_timo
        ld a, (hl)
        sub 1
        ld (hl+), a
        ld a, (hl)
        sbc a, 0
        ld (hl+), a
        ld a, (hl)
        sbc a, 0
        ld (hl), a
        jp nc, fpl_lp
        ld a, 0xFF
        ld (fl_match), a
        ld hl, 0x5555
        ld a, 0xF0
        call fl_cmd
        or a
        ret

fpl_ok:
        scf
        ret

; Erase the 4096-byte sector at fl_addr. C on completion. Caller is
; already on the private stack.
fl_erase:
        call fl_safe
        ret nc
        di
        call fl_hold
        call fl_slow
        ld a, 0x80
        call fl_unlock
        ld hl, 0x5555
        ld a, 0xAA
        call fl_cmd
        ld hl, 0x2AAA
        ld a, 0x55
        call fl_cmd
        call fl_back
        call fl_map
        ld a, 0x30
        ld (hl), a
        call fl_poll
        jr fl_done

; Program fl_data at fl_addr. C when the byte reads back.
fl_prog:
        call fl_safe
        ret nc
        ld a, (fl_data)
        ld (fl_byte), a
        di
        call fl_hold
        call fl_slow
        ld a, 0xA0
        call fl_unlock
        ld a, (fl_byte)
        ld (fl_data), a
        call fl_back
        call fl_map
        ld a, (fl_data)
        ld (hl), a
        call fl_poll
        jr nc, fl_done
        ld hl, (fl_log)
        ld a, (hl)
        ld hl, fl_data
        cp (hl)
        jr nz, fpr_bad
        scf
        jr fl_done

fpr_bad:
        xor a
        ld (fl_match), a
fl_done:
        push af
        call fl_unmap
        call fl_fast
        pop af
        ret

; fl_erase_sec. Erase the sector at fl_addr. Call. Shell stack, shell
; bank. Return. Carry set, shell bank, interrupts on.
PUBLIC fl_erase_sec
fl_erase_sec:
        ld (fl_sps), sp
        ld sp, fl_top
        call fl_erase
        ld sp, (fl_sps)
        ei
        ret

; fl_prog_buf. Program fl_n bytes from HL. An erased 0xFF byte is left
; erased. fl_addr and fl_wrote advance by fl_n. Call. Shell stack and
; shell bank, HL at the chunk. Return. Carry set on a verified program.
PUBLIC fl_prog_buf
fl_prog_buf:
        ld (fl_ptr), hl
        ld (fl_sps), sp
        ld sp, fl_top
        call fpb_go
        ld sp, (fl_sps)
        ei
        ret

fpb_go:
        ld hl, (fl_ptr)
        ld de, (fl_n)
fpb_l:
        ld a, d
        or e
        jr z, fpb_ok
        ld a, (hl)
        inc hl
        dec de
        cp 0xFF
        jr z, fpb_adv
        ld (fl_data), a
        push hl
        push de
        call fl_prog
        pop de
        pop hl
        jr nc, fpb_no
fpb_adv:
        call fpb_step
        jr fpb_l

fpb_ok:
        scf
        ret

fpb_no:
        or a
        ret

; One file byte accepted. fl_left is already consumed by the pull.
; HL is the next buffer byte and DE is the count still to walk.
fpb_step:
        push hl
        ld hl, fl_addr
        call fpb_inc
        ld hl, fl_wrote
        call fpb_inc
        pop hl
        ret

fpb_inc:
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        ret

; fl_read. One array byte at fl_addr into A and fl_data. Call. Shell
; stack. Return. Shell bank, interrupts on.
PUBLIC fl_read
fl_read:
        ld (fl_sps), sp
        ld sp, fl_top
        di
        call fl_map
        ld a, (hl)
        ld (fl_data), a
        call fl_unmap
        ld sp, (fl_sps)
        ei
        ret

; fl_id. C when the id is 0xBFB7. Call. Shell stack. Return. Shell bank.
PUBLIC fl_id
fl_id:
        ld (fl_sps), sp
        ld sp, fl_top
        call fi_go
        ld sp, (fl_sps)
        ret

fi_go:
        di
        call fl_slow
        ld a, 0x90
        call fl_unlock
        xor a
        ld (fl_addr), a
        ld (fl_addr+1), a
        ld (fl_addr+2), a
        ld (fl_addr+3), a
        call fl_map
        ld a, (hl)
        ld (fl_idm), a
        inc hl
        ld a, (hl)
        ld (fl_idd), a
        call fl_unmap
        ld hl, 0x5555
        ld a, 0xF0
        call fl_cmd
        call fl_fast
        ei
        ld a, (fl_idm)
        cp 0xBF
        jr nz, fi_no
        ld a, (fl_idd)
        cp 0xB7
        jr nz, fi_no
        scf
        ret

fi_no:
        or a
        ret

PUBLIC fl_addr
PUBLIC fl_wrote
PUBLIC fl_diff
PUBLIC fl_data
PUBLIC fl_ptr
PUBLIC fl_i
PUBLIC fl_span
PUBLIC fl_idm
PUBLIC fl_idd

fl_addr:        defs 4
fl_keep:        defs 4
fl_wrote:       defs 4
fl_span:        defw 0
fl_i:           defw 0
fl_ptr:         defw 0
fl_log:         defw 0
fl_timo:        defs 3
fl_sps:         defw 0
fl_data:        defb 0
fl_byte:        defb 0
fl_idm:         defb 0
fl_idd:         defb 0
fl_dcntl:       defb 0
fl_match:       defb 0
fl_diff:        defb 0
fl_stack:       defs 48
fl_top:
