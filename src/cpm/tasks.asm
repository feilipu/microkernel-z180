; src/cpm/tasks.asm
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
; task_a. Proof task A (bank 0x90, console ASCI0). Drives the console,
; drive-letter, search, file, grow, pair, and COM phases, then reports.
; Three user tasks run one copy in every bank; shared flags live in
; common and each task's FCB and DMA buffer live in its own bank.
; Call. The monitor creates this task. Return. Never returns; ends via com_done.
task_a:
        ; The monitor bound ASCI0 to this task, then blocked. Taking the
        ; monitor readies it. It runs and then returns here.
        ld c, FN_SHELL
        call syscall
        or a
        jp nz, fail_p
        ; A task can write IL. The resume path puts 0xE0 back before
        ; the enable, so the next tick still vectors at the common table.
        di
        xor a
        out0 (IL), a
        ld c, FN_YIELD
        call syscall
        ld c, 32
        ld e, 2
        ld d, 0
        call bdos_call
        ld c, 26
        ld de, 0x0080
        call bdos_call
        ld a, 1
        ld (a_phase), a
        ld a, 1
        ld hl, b_phase
        call wait_ge
        ld c, 32
        ld e, 0xFF
        ld d, 0
        call bdos_call
        cp 2
        jp nz, fail_p
        ld hl, (bdos_dma)
        ld a, h
        or a
        jp nz, fail_p
        ld a, l
        cp 0x80
        jp nz, fail_p
        ld c, 32
        ld e, 0
        ld d, 0
        call bdos_call
        ld a, 2
        ld (a_phase), a

        ld c, 13
        ld de, 0
        call bdos_call
        or a
        jp nz, fail_l
        ld a, b
        or a
        jp nz, fail_l
        ld c, 24
        ld de, 0
        call bdos_call
        and 1
        jp z, fail_l
        call set_wild
        ld c, 17
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp z, fail_r
        ld hl, name_hello
        call cmp_ent
        jp nz, fail_r
        ld a, 3
        ld (a_phase), a
        ld a, 3
        ld hl, b_phase
        call wait_ge
        ld c, 18
        ld de, 0
        call bdos_call
        cp 0xFF
        jp z, fail_r
        ld hl, name_onlyb
        call cmp_ent
        jp z, fail_r
        ld a, 1
        ld (srch_ok), a

        ld hl, name_hello
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_h
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_h
        call ck_hello
        jp nz, fail_h
        ld hl, 0x0080
        ld de, saved_rec
        ld bc, 128
        ldir
        ld c, 35
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_h
        ld a, (fcb_work+33)
        ld (hello_rc), a
        cp 1
        jp nz, fail_h
        ld a, (fcb_work+34)
        or a
        jp nz, fail_h
        ld a, (fcb_work+35)
        or a
        jp nz, fail_h
        ld a, 1
        ld (hello_ok), a

        ld hl, name_copy
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_k
        xor a
        ld (fcb_work+32), a
        call reload_rec
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_k
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_k
        ld hl, name_copy
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_k
        xor a
        ld (fcb_work+33), a
        ld (fcb_work+34), a
        ld (fcb_work+35), a
        call reload_rec
        ld c, 34
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_k
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_k
        ld hl, name_copy
        call set_fcb
        ld c, 35
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_k
        ld a, (fcb_work+33)
        ld (copy_rc), a
        cp 1
        jp nz, fail_k
        ld a, (fcb_work+34)
        or a
        jp nz, fail_k
        ld a, (fcb_work+35)
        or a
        jp nz, fail_k
        ld hl, name_copy
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_k
        xor a
        ld (fcb_work+33), a
        ld (fcb_work+34), a
        ld (fcb_work+35), a
        ld c, 33
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_k
        call cmp_saved
        jp nz, fail_k
        ld a, 1
        ld (copy_ok), a
        ld (cs_ok), a
        call prove_grow

        ; Overlap one open from each console. The disk thread pauses
        ; after accepting this call so task B can queue its own open.
        ld a, 1
        ld (pair_hold), a
        ld (pair_go), a
        ld hl, name_hello
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_h
        ld a, (pair_seen)
        or a
        jp z, fail_h

; pair_wait_b. Wait for task B's pair phase. Spins on pair_b_ok through
; yield. Call. Pair phase. Return. B ready.
pair_wait_b:
        ld a, (pair_b_ok)
        or a
        jr nz, pair_b_ready
        call yield
        jr pair_wait_b

; pair_b_ready. Task B ready. Records pair_ok. Call. B ready.
; Return. Recorded.
pair_b_ready:
        ld a, 1
        ld (pair_ok), a

; Share phase. Bank A holds SHARE.TXT on the shared A: while bank B
; reads it and is refused a write. Readers share; a second writer
; denies. The held claim closes before the TEMP work below. Call.
; Task A after pair_ok. Return. SHARE held, read, denied, and closed.
; Clobber. AF, BC, DE, HL.
        ld a, 8
        out (PORT_MARK), a
        ld de, 0x0080
        ld c, 26
        call bdos_call
        ld a, 9
        out (PORT_MARK), a
        ld hl, name_share
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        ld a, 10
        out (PORT_MARK), a
        ld a, 0x11
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_s
        ld a, 11
        out (PORT_MARK), a
        ld a, SH_RDY
        call set_sh
        ld a, SH_DENY
        call wait_sh
; fcb_work is the FCB that wrote the record. Close it as is:
; rebuilding it here would close an empty entry over the file.
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        ld a, 12
        out (PORT_MARK), a
        ld a, 1
        ld (share_ok), a
        ld a, SH_BDONE
        call wait_sh
; Bank A's C: is cluster 9. Bank B filed SHARE on its own C:.
; A search of this bank's C: must miss, proving the maps differ.
        ld c, 14
        ld e, 2
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_s
        ld hl, name_share
        call set_fcb
        ld c, 17
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp nz, fail_s
        ld c, 14
        ld e, 0
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_s
        ld a, 14
        out (PORT_MARK), a
        ld a, 1
        ld (miss_ok), a

        ld hl, name_temp
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_y
        ld hl, name_temp2
        ld de, fcb_work+17
        ld bc, 11
        ldir
        ld c, 23
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_y
        ld hl, name_temp
        call set_fcb
        ld c, 17
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp nz, fail_y
        ld hl, name_temp2
        call set_fcb
        ld c, 17
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp z, fail_y
; Nine more renames alternate TEMP2 and TEMP3. Each must move the one
; claim, not leak a slot: a leak exhausts OW_N before the last rename.
        xor a
        ld (ren_phase), a
        ld b, 9
ren_lp:
        push bc
        ld a, (ren_phase)
        or a
        jr nz, ren_back
        ld hl, name_temp2
        call set_fcb
        ld hl, name_temp3
        ld de, fcb_work+17
        ld bc, 11
        ldir
        ld a, 1
        jr ren_do

ren_back:
        ld hl, name_temp3
        call set_fcb
        ld hl, name_temp2
        ld de, fcb_work+17
        ld bc, 11
        ldir
        xor a
ren_do:
        ld (ren_phase), a
        ld c, 23
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_y
        pop bc
        djnz ren_lp
; The odd count leaves TEMP3. Erase it to release the moved claim.
        ld hl, name_temp3
        call set_fcb
        ld c, 19
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_y

        ld hl, b_count
        call load_word
        ld (b_snap), de
        call scan_dir
        ld a, (dir_hello)
        cp 1
        jp nz, fail_d
        ld a, (dir_onlyb)
        ld (a_oth), a
        or a
        jp nz, fail_d
        ld hl, (dir_n)
        ld (a_n), hl
        ld a, h
        or a
        jp nz, fail_d
        ld a, l
        cp 40
        jp c, fail_d
        ld hl, b_count
        call load_word
        ld hl, (b_snap)
        or a
        sbc hl, de
        jp z, fail_j
        ld a, 1
        ld (bd_ok), a
        ld a, 4
        ld (a_phase), a
        xor a
        out (PORT_PHASE), a
        ld a, 4
        ld hl, b_phase
        call wait_ge
        call drain_rx
        ld hl, c_count
        call load_word
        ld (c_snap), de
        ld a, (wait_mask)
        or 1
        ld (wait_mask), a
        out (PORT_WAIT), a
        ld c, 1
        ld de, 0
        call bdos_call
        cp 'A'
        jp nz, fail_i
        ld a, 5
        ld hl, b_phase
        call wait_ge
        ld hl, c_count
        call load_word
        ld hl, (c_snap)
        or a
        sbc hl, de
        jp z, fail_j
        ld a, 1
        ld (cd_ok), a
        call srca_prove
        call map16_prove
        di
        call task_canary_addr
        ld (hl), 0
        ld a, 1
        ld (canary_expect), a
        call task_canary_check
        ei
        ld a, (ovf_ok)
        or a
        jp z, fail_h
        call page_prove
        ld a, 1
        ld (trap_go), a
; trap_wait. Wait for the TRAP proof flag. Spins on trap_ok through yield.
trap_wait:
        ld a, (trap_ok)
        or a
        jr nz, trap_done
        call yield
        jr trap_wait

; trap_done. TRAP proved. Proves the kill path reaped task C's write
; claim, then arms COM mode and moves to the COM wait.
trap_done:

; Task C made KILL.TXT and left the claim open before its TRAP kill.
; Wait for the file, then erase it: erase is refused while another bank
; holds the name, so success proves FN_KILL reaped the dead bank.
        xor a
        ld (kill_try_n), a
kill_try:
        ld hl, name_kill
        call set_fcb
        ld c, 19
        ld de, fcb_work
        call bdos_call
        inc a
        jr nz, kill_ok
        ld hl, kill_try_n
        inc (hl)
        ld a, (hl)
        cp 64
        jp z, fail_y
        call yield
        jr kill_try

kill_ok:
        ld a, 1
        ld (kill_reaped), a
        ld a, 1
        ld (com_mode), a
        ld (com_go), a
        ld a, 6
        out (PORT_PHASE), a
; com_wait_b. Wait for the COM exit. Spins on com_dead through yield.
com_wait_b:
        ld a, (com_dead)
        or a
        jr nz, com_launch
        call yield
        jr com_wait_b

; com_launch. Launch both COM images. Issues FN_COM once.
com_launch:
        ld c, FN_COM
        call syscall
; com_wait_x. Wait for both COM exits. Spins until com_exits reaches 3.
com_wait_x:
        ld a, (com_exits)
        cp 3
        jr z, com_done
        call yield
        jr com_wait_x

; com_done. COM proved. Checks both COM results and stacks, then reports
; the banner and stops the proof. Call. Both COMs exited. Return. Never;
; ends at proof_done.
com_done:
        ld a, (com_b_ok)
        or a
        jp z, fail_z
        ld a, (com_c_ok)
        or a
        jp z, fail_z
        ld a, (com_b_stk)
        cp BBR_B
        jp nz, fail_z
        ld a, (com_c_stk)
        cp BBR_C
        jp nz, fail_z
        ld a, 1
        ld (com_ok), a
        xor a
        ld (com_mode), a
        call report
        ld a, 1
        out (PORT_STOP), a
        jp proof_done

; task_b. Proof task B (bank 0xA0, console ASCI1). Drives the second
; console, the pair overlap, the TRAP kill path, and the COM launch.
; Call. The monitor creates this task. Return. Never returns.
task_b:
        ld a, 1
        ld hl, a_phase
        call wait_ge
        ld c, 32
        ld e, 5
        ld d, 0
        call bdos_call
        ld c, 26
        ld de, 0x0180
        call bdos_call
        ld a, 1
        ld (b_phase), a
        ld a, 2
        ld hl, a_phase
        call wait_ge
        ld c, 32
        ld e, 0xFF
        ld d, 0
        call bdos_call
        cp 5
        jp nz, fail_p
        ld hl, (bdos_dma)
        ld a, h
        cp 0x01
        jp nz, fail_p
        ld a, l
        cp 0x80
        jp nz, fail_p
        ld a, 3
        ld hl, a_phase
        call wait_ge
        ld c, 32
        ld e, 0
        ld d, 0
        call bdos_call
        ld c, 14
        ld e, 1
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_b
        ld hl, name_onlyb
        call set_fcb
        ld c, 17
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp z, fail_r
        ld c, 18
        ld de, 0
        call bdos_call
        cp 0xFF
        jp nz, fail_r
        ld a, 3
        ld (b_phase), a
; b_count_lp. Task B counter loop. Runs the pair half once pair_go is
; set, then the share half once it is staged, then counts to b_snap.
; Call. The monitor creates this task. Return. Never; parks in b_hang.
; Clobber. AF, BC, DE, HL.
b_count_lp:
        ld a, (pair_go)
        or a
        jr z, b_count_body
        ld a, (pair_b_ok)
        or a
        jr nz, b_count_body
        ld hl, name_onlyb
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_b
        ld a, 1
        ld (pair_b_ok), a
        ld a, SH_RDY
        call wait_sh
        call share_prove_b
        jr b_count_lp

; b_count_body. Counter body. One count per pass; snapshot at the mark.
b_count_body:
        ld a, (a_phase)
        cp 4
        jr nc, b_dir
        ld hl, b_count
        call inc_word
        call yield
        jr b_count_lp

; b_dir. Task B directory phase. Exercises the B: letter and search.
b_dir:
        ld c, 14
        ld e, 1
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_b
        ld c, 26
        ld de, 0x0180
        call bdos_call
        call scan_dir
        ld a, (dir_onlyb)
        cp 1
        jp nz, fail_b
        ld a, (dir_hello)
        or a
        jp nz, fail_b
        ld a, 1
        ld (bonly_ok), a
        ld a, 4
        ld (b_phase), a
        ld a, (wait_mask)
        or 2
        ld (wait_mask), a
        out (PORT_WAIT), a
        ld c, 1
        ld de, 0
        call bdos_call
        cp 'B'
        jp nz, fail_i
        ld a, 5
        ld (b_phase), a
; b_hang. Parked hang. Yields forever once the phase is recorded.
b_hang:
        ld a, (com_go)
        or a
        jr z, b_hang_y
        jp 0

; b_hang_y. Parked yield. One yield per pass; never exits.
b_hang_y:
        call yield
        jr b_hang

; Share bit masks for sh_bits in the nucleus. Set once, never cleared.
defc SH_RDY            = 0x01
defc SH_DENY           = 0x02
defc SH_READ           = 0x04
defc SH_OTHR           = 0x08
defc SH_PRIV           = 0x10
defc SH_SRCB           = 0x20
defc SH_BDONE          = 0x40
defc SH_USEL           = 0x80

; share_prove_b. Bank B half of the share phase. Selects the shared A:,
; reads the held file, takes the refused write, files OTHER on the
; shared A:, files SHARE on the private C:, reads the host marker on B:,
; proves P: is unmounted, and selects B: back. Call. share_ready set.
; Return. sh_bits progress set. Clobber. AF, BC, DE, HL.
share_prove_b:
        ld c, 14
        ld e, 0
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_s
        ld hl, name_share
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        xor a
        ld (fcb_work+32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_s
        ld a, 0x11
        call ck_rec
        jp nz, fail_s
        ld a, SH_READ
        call set_sh
        ld a, 20
        out (PORT_MARK), a
; Bank A holds SHARE.TXT on the shared A:. A rename by this bank must
; be refused, not take the name out from under the holder.
        ld hl, name_share
        call set_fcb
        ld hl, name_share2
        ld de, fcb_work+17
        ld bc, 11
        ldir
        ld c, 23
        ld de, fcb_work
        call bdos_call
        cp 0xFF
        jp nz, fail_s
        ld hl, name_share
        call set_fcb
        ld a, 0x22
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp z, fail_s
        ld a, SH_DENY
        call set_sh
        ld a, 21
        out (PORT_MARK), a
        ld hl, name_other
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        ld a, 0x22
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_s
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        ld a, SH_OTHR
        call set_sh
        ld a, 22
        out (PORT_MARK), a
        ld c, 14
        ld e, 2
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_s
        ld hl, name_share
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        ld a, 0x33
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_s
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        ld a, SH_PRIV
        call set_sh
        ld a, 23
        out (PORT_MARK), a
        ld c, 14
        ld e, 1
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_s
        ld hl, name_srcb
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_s
        xor a
        ld (fcb_work+32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_s
        ld a, 0x42
        call ck_rec
        jp nz, fail_s
        ld a, SH_SRCB
        call set_sh
        ld a, 24
        out (PORT_MARK), a
; Bank B's row leaves P: unmounted. The select itself is refused.
        ld c, 14
        ld e, 15
        ld d, 0
        call bdos_call
        cp 0xFF
        jp nz, fail_s
        ld a, SH_USEL
        call set_sh
        ld c, 14
        ld e, 1
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_s
        ld a, SH_BDONE
        call set_sh
        ld a, 25
        out (PORT_MARK), a
        ret

; A = mask. Set those sh_bits bits. The read-modify-write runs under
; DI so a tick cannot lose the other task's bit; callers run enabled.
; Call. A holds the mask. Return. Bits set. Clobber. AF, HL.
set_sh:
        push af
        push hl
        di
        ld hl, sh_bits
        or (hl)
        ld (hl), a
        pop hl
        pop af
        ei
        ret

; A = mask. Wait until an sh_bits bit in the mask is set. Yields
; meanwhile. Call. A holds the mask. Return. Bit set. Clobber. AF, BC.
wait_sh:
        ld c, a
ws_lp:
        ld a, (sh_bits)
        and c
        ret nz
        push bc
        call yield
        pop bc
        jr ws_lp

; A = mask. Print 1 when an sh_bits bit in the mask is set, else 0.
; Call. A holds the mask. Return. Printed. Clobber. AF, BC, DE.
put_sh:
        ld c, a
        ld a, (sh_bits)
        and c
        ld a, 1
        jr nz, ps_go
        xor a
ps_go:
        jp putdec8

; task_c. Proof task C (bank 0xB0). Spins a counter; on trap_go raises
; the TRAP bit in ITC and warm-boots through JP 0 to prove the trap path.
; Call. The monitor creates this task. Return. Never returns.
task_c:
        ld a, (trap_go)
        or a
        jr z, task_c_spin
; Make KILL.TXT on the shared A: and leave the write claim open. The
; FN_KILL below must reap it, or task A's erase is refused.
        ld c, 14
        ld e, 0
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_y
        ld hl, name_kill
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_y
        ld a, 0x80
        out0 (ITC), a
        jp 0

; task_c_spin. Counter spin. Increments c_count and yields until trap_go.
task_c_spin:
        ld hl, c_count
        call inc_word
        call yield
        jr task_c

; fail_p. Phase P failed (DMA/user-number checks). Stops with 'P'.
fail_p:
        ld e, 'P'

        jp nu_fail

; fail_l. Phase L failed (drive letters / mount). Stops with 'L'.
fail_l:
        ld e, 'L'

        jp nu_fail

; fail_r. Phase R failed (search/read). Stops with 'R'.
fail_r:
        ld e, 'R'

        jp nu_fail

; fail_h. Phase H failed (HELLO open/read). Stops with 'H'.
fail_h:
        ld e, 'H'

        jp nu_fail

; fail_k. Phase K failed. Stops with 'K'.
fail_k:
        ld e, 'K'

        jp nu_fail

; fail_y. Phase Y failed. Stops with 'Y'.
fail_y:
        ld e, 'Y'

        jp nu_fail

; fail_d. Phase D failed. Stops with 'D'.
fail_d:
        ld e, 'D'

        jp nu_fail

; fail_b. Phase B failed. Stops with 'B'.
fail_b:
        ld e, 'B'

        jp nu_fail

; fail_i. Phase I failed. Stops with 'I'.
fail_i:
        ld e, 'I'

        jp nu_fail

; fail_j. Phase J failed. Stops with 'J'.
fail_j:
        ld e, 'J'

        jp nu_fail

; fail_z. Phase Z failed. Stops with 'Z'.
fail_z:
        ld e, 'Z'

        jp nu_fail

; fail_o. Phase O failed. Stops with 'O'.
fail_o:
        ld e, 'O'

        jp nu_fail

; fail_t. Phase T failed. Stops with 'T'.
fail_t:
        ld e, 'T'

        jp nu_fail

; fail_u. Phase U failed. Stops with 'U'.
fail_u:
        ld e, 'U'

        jp nu_fail

; fail_s. Phase S failed (shared-file lock steps). Stops with 'S'.
fail_s:
        ld e, 'S'

        jp nu_fail

; fail_v. Phase V failed (host marker or letter walk). Stops with 'V'.
fail_v:
        ld e, 'V'

        jp nu_fail

; srca_prove. Prove the host marker. Opens the SRC_A file the launch
; tool packed from the arbitrary host subdirectory and checks that its
; record is the staged fill. Call. Task A after the console phases.
; Return. srca_ok set. Clobber. AF, BC, DE, HL.
srca_prove:
        ld hl, name_srca
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_v
        xor a
        ld (fcb_work+32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_v
        ld a, 0x41
        call ck_rec
        jp nz, fail_v
        ld a, 30
        out (PORT_MARK), a
        ld a, 1
        ld (srca_ok), a
        ret

; map16_prove. Prove all sixteen letters. Selects each drive 0 through
; 15, makes USETST.TXT, writes one record, closes, reopens, reads it
; back, and counts the letter. Bank A's row mounts every letter, and
; the drive is A: again on return. Call. Task A after the console
; phases. Return. map16_n counts 16. Clobber. AF, BC, DE, HL.
map16_prove:
        xor a
        ld (map16_n), a
        ld (map_drv), a
mp_lp:
        ld c, 14
        ld a, (map_drv)
        ld e, a
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_v
        ld hl, name_usetst
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_v
        ld a, 0x5A
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_v
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_v
        ld hl, name_usetst
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_v
        xor a
        ld (fcb_work+32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_v
        ld a, 0x5A
        call ck_rec
        jp nz, fail_v
        ld hl, map16_n
        inc (hl)
        ld a, (map_drv)
        inc a
        ld (map_drv), a
        cp 16
        jp c, mp_lp
        ld c, 14
        ld e, 0
        ld d, 0
        call bdos_call
        or a
        jp nz, fail_v
        ld a, 31
        out (PORT_MARK), a
        ret

; page_prove. Prove page zero. Fires all seven RST slots, reads back the
; wboot vector, and calls the BIOS CONST/CONIN/CONOUT entries.
; NMI is not handled. Address 0x0066 stays inside the default FCB.
; RST and BIOS are proved here. TRAP is task C because ticks
; cannot raise the pin.
; Call. Page planted. Return. page_ok set. Clobber. AF, BC, DE, HL.
page_prove:
        rst $08
        rst $10
        rst $18
        rst $20
        rst $28
        rst $30
        rst $38
        ld a, (rst_hits)
        cp 7
        jp nz, fail_z
        ld hl, (1)
        ld de, bios_wboot
        or a
        sbc hl, de
        jp nz, fail_z
        ld hl, (1)
        ld de, 3
        add hl, de
        call call_hl
        ld c, 'P'
        ld hl, (1)
        ld de, 9
        add hl, de
        call call_hl
        ld hl, (1)
        ld de, 36
        add hl, de
        call call_hl
        cp 1
        jp nz, fail_z
        ld a, 1
        ld (page_ok), a
        ret

; call_hl. Indirect call. Jumps to the address in HL. Call. HL set.
; Return. To the caller of the target.
call_hl:
        jp (hl)

; bdos_call. BDOS call. Calls CALL 5 with C/E/DE staged. Call. C holds
; the function. Return. HL/A hold the status. Clobber. AF, BC, DE, HL.
bdos_call:
        call 0x0005
        ret

; shell_bind. Frame the monitor and insert it ready. The product
; binds ASCI0 to the shell and leaves ASCI1 clear. The proof leaves
; both ports clear until client_new. cpm does not bind a port.
; Call. System bank mapped, IFF off, frame helpers live. Return. Inserted.
; Clobber. AF, BC, DE, HL, IX, IY.
shell_bind:
        ld hl, shell_task
        ld (frame_pc), hl
        IF PRODUCT
        ld c, BBR_SHELL
        ELSE
        ld c, BBR_SPARE
        ENDIF
        ld hl, CCP_ORG
        ld de, TCB_SHELL
        call build_frame
        ld a, PRIO_SHELL
        ld (TCB_SHELL + TCB_PRIO), a
        ld a, STATE_READY
        ld (TCB_SHELL + TCB_STATE), a
        ld hl, 0
        ld (PORT_TASK0), hl
        ld (PORT_TASK1), hl
        ld (SHELL_FROM), hl
        IF PRODUCT
        ld hl, TCB_SHELL
        ld (PORT_TASK0), hl
        call port_cache_zap
        ENDIF
        xor a
        ld (SHELL_RAN), a
        ld iy, READY3
        ld ix, TCB_SHELL_ITEM
        ld de, TCB_SHELL
        call insert_end
        ret

        IF PRODUCT
; port_cache_zap. Forget every cached port. A binding word just changed.
; Call. Shell bank mapped. Return. Cache is miss bytes. HL, BC, AF kept.
port_cache_zap:
        push af
        push bc
        push hl
        ld hl, port_cache
        ld b, 8
        ld a, 0xFF
pcz_lp:
        ld (hl), a
        inc hl
        djnz pcz_lp
        pop hl
        pop bc
        pop af
        ret

; cbp_scan. Fill the cache byte for the task bank in C. The caller is
; common and has the shell mapped. The return address is the only stack
; use, so this routine does not push. A bank below 0x80 is unbound and
; is not stored. Call. C holds the task BBR. Return. B is 0, 1, or 0xFF.
; Clobber. AF, DE, HL.
cbp_scan:
        ld a, c
        cp 0x80
        jr c, cbs_low
        ld de, (pxCurrentTCB)
        ld hl, (PORT_TASK0)
        or a
        sbc hl, de
        ld b, 0
        jr z, cbs_put
        ld hl, (PORT_TASK1)
        or a
        sbc hl, de
        ld b, 1
        jr z, cbs_put
        ld b, 0xFF
        ld a, 2
        jr cbs_idx
cbs_low:
        ld b, 0xFF
        ret
cbs_put:
        ld a, b
cbs_idx:
        ld d, a
        ld a, c
        rlca
        rlca
        rlca
        rlca
        and 0x0F
        sub 8
        ld hl, port_cache
        add a, l
        ld l, a
        ld (hl), d
        ret
        ENDIF

; shell_svc. Shell syscall fan-out. Lives in the system bank so the
; common area stays inside its ceiling. Call. svc_slot holds FN_.
; Return. Never returns.
shell_svc:
        ld a, (svc_slot)
        cp FN_CLIENT
        jp z, sys_client
        cp FN_SHELL
        jp z, sys_shell
        cp FN_RELEASE
        jp z, sys_release
        IF PRODUCT
        cp FN_LOOK
        jp z, sys_look
        cp FN_CLEAR
        jp z, sys_clear
        cp FN_BIND
        jp z, sys_bind
        cp FN_PWAIT
        jp z, sys_pwait
        ENDIF
        jp refuse_a

; sys_client. Create one client task. The monitor is the only caller.
; E is 0, 1, or 2. A second create of the same bank resumes with
; A = 0xFF. Call. System bank mapped. Return. A = 0.
sys_client:
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jp nz, refuse_a
        ld a, (svc_arg)
        IF PRODUCT
        cp CLIENT_N
        jp nc, refuse_a
        ld e, a
        ld d, 0
        ld hl, cl_pc_tab
        add hl, de
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        ld (frame_pc), hl
        ld hl, cl_bbr_tab
        add hl, de
        ld c, (hl)
        ld hl, cl_tcb_tab
        add hl, de
        add hl, de
        ld a, (hl)
        inc hl
        ld d, (hl)
        ld e, a
        jr client_new
        ELSE
        or a
        jr z, client_a
        cp 1
        jr z, client_b
        cp 2
        jp nz, refuse_a
        ld hl, task_c
        ld (frame_pc), hl
        ld c, BBR_C
        ld de, TCB_C
        jr client_new

client_a:
        ld hl, task_a
        ld (frame_pc), hl
        ld c, BBR_A
        ld de, TCB_A
        jr client_new

client_b:
        ld hl, task_b
        ld (frame_pc), hl
        ld c, BBR_B
        ld de, TCB_B
        ENDIF

client_new:
        IF PRODUCT
        push de
        call client_held
        pop de
        jp nz, client_busy
        ENDIF
        ld hl, TCB_ITEM + ITEM_LIST
        add hl, de
        ld a, (hl)
        inc hl
        or (hl)
        IF PRODUCT
        jp nz, client_busy
        ELSE
        jp nz, refuse_a
        ENDIF
        di
        IF PRODUCT
        ; A bank that is replaced starts with no held output. A segment
        ; left by the previous client in this slot is released.
        push bc
        push de
        push de
        pop hl
        call pt_slot
        call cout_drop
        call con_pfx_clear
        pop de
        pop bc
        ENDIF
        IF PRODUCT
        push bc
        ld a, c
        call reap_forget
        call client_load
        pop bc
        ENDIF
        IF PRODUCT
        ; A client TPA has no kernel canary. The flag is set and cleared
        ; inside the di client_new already holds, so no tick can see it.
        ld a, 1
        ld (frame_no_canary), a
        ENDIF
        ld hl, CCP_ORG
        call build_frame
        IF PRODUCT
        xor a
        ld (frame_no_canary), a
        ENDIF
        ld hl, (frame_tcb)
        ld de, TCB_PRIO
        add hl, de
        ld (hl), PRIO_USER
        inc hl
        ld (hl), STATE_READY
        IF !PRODUCT
        ld a, (frame_bbr)
        cp BBR_A
        jr nz, client_port_b
        ld hl, (frame_tcb)
        ld (PORT_TASK0), hl
        jr client_link

client_port_b:
        cp BBR_B
        jr nz, client_link
        ld hl, (frame_tcb)
        ld (PORT_TASK1), hl
        ENDIF
client_link:
        ld iy, READY1
        ld hl, (frame_tcb)
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        ld de, (frame_tcb)
        call insert_end
        IF PRODUCT
        call client_mark
        ENDIF
        xor a
        jp return_a

; sys_shell. Take the shell. The caller must be the task bound to a
; serial port. That caller blocks. The shell is readied at priority 3.
; Call. System bank mapped, dispatch enabled. Return. A = 0xFF if refused.
sys_shell:
        ld hl, (pxCurrentTCB)
        ld de, (PORT_TASK0)
        or a
        sbc hl, de
        jr z, shell_grant
        ld hl, (pxCurrentTCB)
        ld de, (PORT_TASK1)
        or a
        sbc hl, de
        jr z, shell_grant
        ld a, 0xFF
        jp return_a

; shell_grant. Connected task. A second take while one is current
; resumes with A = 0xFF and leaves the first taker blocked.
shell_grant:
        ld hl, (SHELL_FROM)
        ld a, h
        or l
        jr z, shell_take
        ld a, 0xFF
        jp return_a

shell_take:
        ld hl, (pxCurrentTCB)
        ld (SHELL_FROM), hl
        xor a
        call set_result
        call mark_blocked
        ld hl, TCB_SHELL
        call wake_ready
        jp nu_decision

; sys_release. Shell returns the machine to the task that took it.
; Call. System bank mapped. Return. Never returns.
sys_release:
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jp nz, refuse_a
        IF PRODUCT
        ld a, 1
        ld (SHELL_WAIT), a
        ENDIF
        ld a, 1
        ld (SHELL_RAN), a
        call mark_blocked
        ld hl, (SHELL_FROM)
        ld a, h
        or l
        jp z, nu_decision
        push hl
        ld hl, 0
        ld (SHELL_FROM), hl
        pop hl
        call wake_ready
        jp nu_decision

; shell_task. Monitor task in the spare bank. Highest task priority.
; Hardware interrupts stay above it. Boot inserts this task ready.
; The product body reads the console through FN_CONIN on the port
; FN_BIND gave this task. A blocked monitor lets the disk server and
; the client banks run. cpm returns to the prompt. rmb clears a client.
; The proof body creates the three proof clients and then blocks on
; FN_RELEASE.
; Call. Framed at boot and inserted. Return. Never returns.
        IF PRODUCT

; shell_load. Copy the shell into the shell bank. Call. BBR is 0.
; Return. Copied. Clobber. AF, HL.
shell_load:
        xor a
        ld (dma_src_bbr), a
        ld a, BBR_SHELL
        ld (dma_dst_bbr), a
        ld hl, shell_task
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, shell_end - shell_task
        ld (dma_len), hl
        jp dma_span

; shell_task. The product monitor is the yash command loop.
; That entry is shell_task in src/monitor/monitor.asm.

; sh_client_a. Packer range. The task PC is _cpm_ccp_head.
; Nothing starts the bytes between these two labels.
sh_client_a:
        ret

sh_client_end:


; client_load. Copy the CCP and the BDOS stub into bank C.
; The linked image holds both from the CCP head through the byte
; below common. Page zero is planted after the copy.
; The task PC is the CCP warm entry, not the print client.
; The page-zero stores run in plant_page0, which is common. This
; routine stays in the bank window, so it must not map bank C and
; then keep fetching.
; Call. C holds the destination BBR. DE holds the TCB for the
; frame built by the caller. BBR is 0. Return. Copied. DE kept.
; Clobber. AF, HL.
client_load:
        ld a, c
        ld (dma_dst_bbr), a
        xor a
        ld (dma_src_bbr), a
        ld hl, _cpm_ccp_head
        ld (dma_src), hl
        ld (dma_dst), hl
        ld hl, CA1_ORIGIN - _cpm_ccp_head
        ld (dma_len), hl
        call dma_span
        push de
        ld a, c
        call plant_page0
        pop de
        ret

; client_exit. CCP left through __Exit. CBR is common RAM, BBR is 0,
; and SP is the kernel stack. Map the shell bank, reap this client,
; and wake the shell. The TCB and the have-bytes live in that bank.
; Call. JP from __Exit. Interrupts off. Return. Never.
client_exit:
        IF PRODUCT
        ld a, BBR_SHELL
        out0 (BBR), a
        ENDIF
        ld a, 1
        ld (in_kernel), a
        ; The exiting task may have been holding output for a port that
        ; never came back. Release its slot and segment.
        ld hl, (pxCurrentTCB)
        call pt_slot
        call cout_drop
        call con_pfx_clear
        ld hl, (pxCurrentTCB)
        inc hl
        inc hl
        ld a, (hl)
        call reap_add
        call kill_clear_have
        ld hl, (pxCurrentTCB)
        call port_clear_hl
        ld hl, (pxCurrentTCB)
        push hl
        pop ix
        call detach_chains
        call mark_blocked
        ei
        ld a, (SHELL_WAIT)
        or a
        jr z, cx_block
        xor a
        ld (SHELL_WAIT), a
        ld hl, TCB_SHELL
        call wake_ready
cx_block:
        call mark_blocked
        jp nu_decision

cl_pc_tab:
        defw _cpm_ccp_head
        defw _cpm_ccp_head
        defw _cpm_ccp_head
        defw _cpm_ccp_head
        defw _cpm_ccp_head
        defw _cpm_ccp_head
        defw _cpm_ccp_head

        IF PRODUCT
cl_bbr_tab:
        defb BBR_CL0
        defb BBR_CL1
        defb BBR_CL2
        defb BBR_CL3
        defb BBR_CL4
        defb BBR_CL5
        defb BBR_CL6
        ENDIF

cl_tcb_tab:
        defw TCB_A
        defw TCB_B
        defw TCB_C
        defw TCB_D
        defw TCB_E
        defw TCB_F
        defw TCB_G

; client_held. Read the have byte for svc_arg. Call. svc_arg is
; 0 through 6. Return. NZ when that client exists. Clobber. AF, DE, HL.
client_held:
        ld hl, CLIENT_HAVE
        ld a, (svc_arg)
        ld e, a
        ld d, 0
        add hl, de
        ld a, (hl)
        or a
        ret

; client_mark. Record that svc_arg now exists. Call. svc_arg is
; 0 through 6. Return. Marked. Clobber. AF, DE, HL.
client_mark:
        ld hl, CLIENT_HAVE
        ld a, (svc_arg)
        ld e, a
        ld d, 0
        add hl, de
        ld (hl), 1
        ret

; client_busy. A second create of a live client. Call. None.
; Return. Never. Resumes the monitor with A = 0xFF.
client_busy:
        ld a, 0xFF
        jp return_a

; client_tcb. TCB address for client svc_arg. Call. svc_arg is
; 0 through 6. Return. HL holds that TCB. Clobber. AF, DE, HL.
client_tcb:
        ld a, (svc_arg)
        ld hl, cl_tcb_tab
        ld e, a
        ld d, 0
        add hl, de
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        ret

; look_tcb. TCB address for FN_LOOK. Call. svc_arg is 0 through 9.
; Return. HL holds that TCB. Clobber. AF, DE, HL.
look_tcb:
        ld a, (svc_arg)
        ld hl, look_tab
        ld e, a
        ld d, 0
        add hl, de
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        ret

look_tab:
        defw TCB_DISK
        defw TCB_A
        defw TCB_B
        defw TCB_C
        defw TCB_D
        defw TCB_E
        defw TCB_F
        defw TCB_G
        defw TCB_IDLE
        defw TCB_SHELL

; sys_look. Report one task state. The monitor is the only caller.
; Call. System bank mapped. Return. A holds the state, or 0xFF.
sys_look:
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jp nz, refuse_a
        ld a, (svc_arg)
        cp 10
        jp nc, look_none
        or a
        jr z, look_live
        cp 8
        jr nc, look_live
        dec a
        ld e, a
        ld d, 0
        ld hl, CLIENT_HAVE
        add hl, de
        ld a, (hl)
        or a
        jr z, look_none
look_live:
        call look_tcb
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        jp return_a
look_none:
        ld a, 0xFF
        jp return_a

; kill_clear_have. Drop the have-byte of the task being killed.
; Walks the client TCB table. A shell or disk kill matches nothing.
; The product also clears that bank's warm lock. The drive row stays.
; Bank 1 is lock slot 1. Call. pxCurrentTCB set. Product has the
; shell bank mapped. Interrupts off. Return. That byte is clear,
; or no client matched. Clobber. AF, BC, DE, HL.
kill_clear_have:
        ld hl, (pxCurrentTCB)
        ld de, cl_tcb_tab
        ld b, CLIENT_N
kch_lp:
        ld a, (de)
        cp l
        jr nz, kch_next
        inc de
        ld a, (de)
        dec de
        cp h
        jr z, kch_hit
kch_next:
        inc de
        inc de
        djnz kch_lp
        ret
kch_hit:
        ld a, CLIENT_N
        sub b
        ld hl, CLIENT_HAVE
        ld e, a
        ld d, 0
        add hl, de
        ld (hl), 0
        IF PRODUCT
        inc a
        ld e, a
        ld hl, bank_lock
        add hl, de
        ld (hl), 0
        ENDIF
        ret

; sys_clear. Unlink one client and forget it. The monitor is the
; only caller. mark_blocked is not used. It follows pxCurrentTCB,
; and the caller here is the monitor. Call. System bank mapped.
; Return. A = 0, or A = 0xFF when the client was not created.
sys_clear:
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jp nz, refuse_a
        ld a, (svc_arg)
        cp CLIENT_N
        jp nc, clear_none
        call client_held
        jr z, clear_none
        ld hl, CLIENT_HAVE
        ld a, (svc_arg)
        ld e, a
        ld d, 0
        add hl, de
        ld (hl), 0
        ; A cleared bank keeps no held output and no pool segment.
        ld a, (svc_arg)
        inc a
        call cout_drop
        call con_pfx_clear
        call client_tcb
        push hl
        ld de, TCB_BBR
        add hl, de
        ld a, (hl)
        di
        call reap_add
        pop hl
        call port_clear_hl
        push hl
        pop ix
        push hl
        call detach_chains
        pop hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_BLOCKED
        ld de, TCB_ITEM - TCB_STATE
        add hl, de
        push hl
        pop ix
        ld a, (ix+ITEM_LIST)
        or (ix+ITEM_LIST+1)
        jr z, clear_done
        call list_remove
clear_done:
        ei
        xor a
        jp return_a
clear_none:
        ld a, 0xFF
        jp return_a

; sys_only_shell. Continue only when the caller is the monitor.
; Call. None. Return. To the caller, or not at all. Clobber. AF, DE, HL.
sys_only_shell:
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        ret z
        jp refuse_a

; port_clear_hl. Remove HL from either port binding.
; A freed port returns to the shell when the shell holds neither
; port. Clearing the shell does not put it back.
; Call. HL holds the TCB. Shell bank mapped. Return. HL kept.
; Clobber. AF, BC, DE.
port_clear_hl:
        ld b, 0
        push hl
        ld de, (PORT_TASK0)
        or a
        sbc hl, de
        pop hl
        jr nz, pch_1
        push hl
        ld de, 0
        ld (PORT_TASK0), de
        xor a
        ld (con_rdr), a
        pop hl
        set 0, b

pch_1:
        push hl
        ld de, (PORT_TASK1)
        or a
        sbc hl, de
        pop hl
        jr nz, pch_back
        ld de, 0
        ld (PORT_TASK1), de
        xor a
        ld (con_rdr + 1), a
        set 1, b

; pch_back. Hand a freed port to a shell that has none.
pch_back:
        ld a, b
        or a
        ret z
        IF PRODUCT
        call port_cache_zap
        ENDIF
        push hl
        ld de, TCB_SHELL
        or a
        sbc hl, de
        pop hl
        ret z
        ld de, (PORT_TASK0)
        push hl
        ld hl, TCB_SHELL
        or a
        sbc hl, de
        pop hl
        ret z
        ld de, (PORT_TASK1)
        push hl
        ld hl, TCB_SHELL
        or a
        sbc hl, de
        pop hl
        ret z
        bit 0, b
        jr z, pch_p1
        ld de, TCB_SHELL
        ld (PORT_TASK0), de
        jr pch_wake

pch_p1:
        bit 1, b
        ret z
        ld de, TCB_SHELL
        ld (PORT_TASK1), de

pch_wake:
        ld a, 1
        ld (con_back), a
        call led_hold
        push hl
        ld hl, TCB_SHELL
        call port_wake_new
        pop hl
        ret

; conin_gate. Product FN_CONIN. A caller that owns svc_port reads it.
; The shell with no port parks, so a client can run. A client with
; no port returns 0 and stays ready. The BIOS yields and tries again.
; Call. Shell bank mapped. Return. Never.
conin_gate:
        call port_owned
        jp z, sys_conin
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jp z, gate_block
        xor a
        jp return_a

; conout_gate. Product FN_CONOUT. A caller that owns svc_port queues
; the byte. Any other caller stores it and stays ready. Compute and
; disk work continue with no serial port attached. Call. Shell bank
; mapped. Return. Never.
conout_gate:
        call port_owned
        jp z, sys_conout
        call cout_save
        xor a
        jp return_a

; cout_save. Hold one output byte for the current task. A task with a
; port never comes here. A task with no port takes one of two
; 128-byte segments on its first byte and keeps it until the bytes
; are sent. A full segment, or both segments in use, drops the new
; byte. The shell is slot 0. Clients are slots 1 to 7.
; Why this shape: 16 bytes per bank was 128 bytes of slot for six
; banks that never print while detached, and 16 bytes is less than
; one redraw. One shared 256-byte pool costs three bytes of bookkeeping
; per bank and no per-bank buffer. One detached task can hold a full
; redraw. Two can each hold half. A third is dropped on purpose: it
; costs nothing and the replay is a best effort. The byte is sent
; once; a port that leaves again mid-flush does not replay what was
; already sent.
; Call. Shell bank mapped. svc_arg holds the byte.
; Return. Stored or dropped. Clobber. AF, BC, DE, HL.
cout_save:
        ld hl, (pxCurrentTCB)
        call pt_slot
        cp 8
        ret nc
        ld e, a
        ld d, 0
        push de
        ld hl, cout_n
        add hl, de
        ld a, (hl)
        cp 128
        jr nc, cs_full
        ld c, a                 ; write index in this segment
        ld hl, cout_seg
        add hl, de
        ld a, (hl)
        or a
        jr nz, cs_seg
        ld a, (cout_alloc)
        and 1
        jr z, cs_a0
        ld a, (cout_alloc)
        and 2
        jr nz, cs_full          ; both segments are held
        ld a, 2
        jr cs_take
cs_a0:
        ld a, 1
cs_take:
        ld (hl), a
        ld b, a
        ld a, (cout_alloc)
        or b
        ld (cout_alloc), a
        ld a, b
cs_seg:
        dec a                   ; segment 1 or 2 -> base 0 or 128
        add a, a
        add a, a
        add a, a
        add a, a
        add a, a
        add a, a
        add a, a
        add a, c
        ld e, a
        ld d, 0
        ld hl, cout_buf
        add hl, de
        ld a, (svc_arg)
        ld (hl), a
        pop de
        ld hl, cout_n
        add hl, de
        inc (hl)
        ret
cs_full:
        pop de
        ret

; cout_flush. Send the bytes held for the TCB in HL on the port that
; now names it. A full transmitter leaves the rest stored. The
; segment is released only when every byte has gone out.
; Call. HL holds the new owner. Shell bank mapped. Return. HL kept.
; Clobber. AF, BC, DE, HL, IX.
cout_flush:
        push hl
        call pt_slot
        pop hl
        cp 8
        ret nc
        ld c, a
        push hl
        ld de, (PORT_TASK0)
        or a
        sbc hl, de
        pop hl
        ld b, 0
        jr z, cf_go
        push hl
        ld de, (PORT_TASK1)
        or a
        sbc hl, de
        pop hl
        ret nz
        ld b, 1
cf_go:
        ld e, c
        ld d, 0
        ld hl, cout_n
        add hl, de
        ld a, (hl)
        or a
        ret z                   ; nothing held
        push hl
        pop ix                  ; IX = cout_n + slot
cf_byte:
        ld a, (ix + 0)
        ld e, a                 ; held count
        ld a, (ix + 8)          ; cout_at + slot
        cp e
        jr nc, cf_done
        ld c, a                 ; read index
        ld a, (ix + 16)         ; cout_seg + slot, 1 or 2
        or a
        jr z, cf_wipe           ; no segment: the count cannot be valid
        dec a
        ld hl, cout_buf
        jr z, cf_base
        ld hl, cout_buf + 128
cf_base:
        ld e, c
        ld d, 0
        add hl, de
        ld a, (hl)
        ld l, a
        ld a, b
        or a
        jr nz, cf_p1
        call asm_asci0_putc
        jr cf_did
cf_p1:
        call asm_asci1_putc
cf_did:
        ld a, l
        or a
        jr nz, cf_done          ; refused: keep the rest stored
        inc (ix + 8)
        jr cf_byte
cf_done:
        ld a, (ix + 0)
        ld e, a
        ld a, (ix + 8)
        cp e
        ret c                   ; not all sent: keep the segment
        ld (ix + 0), 0
        ld (ix + 8), 0
        ld a, (ix + 16)
        or a
        ret z
        dec a
        jr z, cf_rel0
        ld a, (cout_alloc)
        and 0xFD
        jr cf_rel
cf_rel0:
        ld a, (cout_alloc)
        and 0xFE
cf_rel:
        ld (cout_alloc), a
        ld (ix + 16), 0
        ret

; cf_wipe. A count with no segment. Forget it.
cf_wipe:
        ld (ix + 0), 0
        ld (ix + 8), 0
        ret

; cout_drop. Free a ring slot and its held-output segment. A client that
; is cleared or exits must not leave a segment allocated.
; Call. A holds the slot 0 to 7. Shell bank mapped. Return. Slot clear.
; Clobber. AF, DE, HL.
cout_drop:
        cp 8
        ret nc
        ld e, a
        ld d, 0
        ld hl, cout_n
        add hl, de
        ld (hl), 0
        ld hl, cout_at
        add hl, de
        ld (hl), 0
        ld hl, cout_seg
        add hl, de
        ld a, (hl)
        ld (hl), 0
        or a
        ret z
        dec a
        jr z, cd_bit0
        ld a, (cout_alloc)
        and 0xFD
        ld (cout_alloc), a
        ret
cd_bit0:
        ld a, (cout_alloc)
        and 0xFE
        ld (cout_alloc), a
        ret

gate_block:
        call mark_blocked
        jp nu_decision

; port_owned. Z when the current task owns svc_port.
; A non-zero port is ASCI1, the same test sys_conin uses.
; Call. Shell bank mapped. Return. Z when owned. Clobber. AF, DE, HL.
port_owned:
        ld a, (svc_port)
        or a
        jr nz, po_1
        ld hl, (PORT_TASK0)
        jr po_cmp

po_1:
        ld hl, (PORT_TASK1)

po_cmp:
        ld de, (pxCurrentTCB)
        or a
        sbc hl, de
        ret

; sys_bind. Attach one ASCI port to the shell or to a live client.
; The shell may be left with no port. The shell steps a port with
; Ctrl-[ and Ctrl-]; a client uses the Ctrl-\ prefix. A task keeps
; one port: the other word is cleared when it names the same TCB.
; A blocked task that gains the port and is not already on a console
; chain is made ready.
; Call. Shell bank mapped. Return. A is 0, or 0xFF.
sys_bind:
        call sys_only_shell
        ld a, (svc_port)
        cp 2
        jp nc, bind_bad
        ld a, (svc_arg)
        cp 0xFF
        jr z, bind_shell
        cp CLIENT_N
        jp nc, bind_bad
        call client_held
        jp z, bind_bad
        call client_tcb
        jr bind_set

bind_shell:
        ld hl, TCB_SHELL

bind_set:
        ld a, (svc_port)
        or a
        jr nz, bind_old1
        ld de, (PORT_TASK0)
        jr bind_old

bind_old1:
        ld de, (PORT_TASK1)

bind_old:
        ld a, d
        or e
        jr z, bind_store
        push hl
        or a
        sbc hl, de
        pop hl
        jr z, bind_store
        push hl
        push de
        pop hl
        call port_wake_old
        pop hl

bind_store:
        call con_pfx_clear
        ld a, (svc_port)
        or a
        jr nz, bind_st1
        ld (PORT_TASK0), hl
        jr bind_one

bind_st1:
        ld (PORT_TASK1), hl

bind_one:
        push hl
        ld a, (svc_port)
        or a
        jr z, bind_clr1
        ld de, (PORT_TASK0)
        or a
        sbc hl, de
        jr nz, bind_ok
        ld hl, 0
        ld (PORT_TASK0), hl
        jr bind_lost

bind_clr1:
        ld de, (PORT_TASK1)
        or a
        sbc hl, de
        jr nz, bind_ok
        ld hl, 0
        ld (PORT_TASK1), hl

bind_lost:
        pop hl
        push hl
        call port_wake_old
        pop hl
        jr bind_woke

bind_ok:
        pop hl

bind_woke:
        call port_wake_new
        IF PRODUCT
        call port_cache_zap
        ENDIF
        xor a
        jp return_a

bind_bad:
        ld a, 0xFF
        jp return_a

; port_turn. Console check for the byte in A on the port in conin_port.
; A client owner receives every byte, so ESC (0x1B) and GS (0x1D) are
; application data there. The shell owner keeps the single-key port
; step: 0x1B down the ring, 0x1D up. Slot 0 is the shell. Slots 1 to 7
; are the clients, and only a started client counts.
; From either owner Ctrl-\ (0x1C) is a prefix. Ctrl-\ Ctrl-[ steps
; down and Ctrl-\ Ctrl-] steps up. A lone prefix is consumed. A byte
; after the prefix that is neither key is delivered as data, so an
; application that receives 0x1C still gets the next byte.
; Two raw paths skip the prefix and deliver the byte unchanged: the
; shell's xget (con_raw) and a pending BIOS READER or BDOS 3 call
; (con_rdr, one byte per port).
; A move rebinds this port. The mover is not given the key.
; Call. A holds the byte. Shell bank mapped. conin_port is 0 or 1.
; Return. Carry clear: A is delivered, HL is kept (wake_port uses HL
; as the chain link for wq_pop). Carry set, Z: consumed, this port
; stayed. Carry set, NZ: consumed, this port moved.
; Clobber. On a consumed key, AF, BC, DE, HL. A delivered byte keeps A.
port_turn:
        push af
        push hl
        ld a, (con_raw)
        or a
        jr nz, pt_raw
        ld a, (conin_port)
        ld e, a
        ld d, 0
        ld hl, con_rdr
        add hl, de
        ld a, (hl)
        or a
        jr z, pt_normal
        ld (hl), 0              ; the reader's raw flag is spent
pt_raw:
        ; xget file data or a reader byte: a stale prefix must not eat it.
        xor a
        ld (con_pfx), a
        ld (con_pfx + 1), a
        pop hl
        pop af
        or a
        ret

pt_normal:
        pop hl
        pop af
        ld b, a                 ; B keeps the byte: a call must not lose it
        push hl                 ; HL is a live chain link on the delivery path
        ld a, (conin_port)
        ld e, a
        ld d, 0
        ld hl, con_pfx
        add hl, de
        ld a, (hl)
        or a
        jr z, pt_nop
        ld (hl), 0              ; the prefix is spent
        ld a, b
        cp 0x1B
        jr z, pt_hit_down
        cp 0x1D
        jr z, pt_hit_up
        pop hl
        or a                    ; neither key: deliver this byte
        ret

pt_nop:
        ld a, b
        cp 0x1C
        jr z, pt_pfx
        call pt_is_shell
        jr nz, pt_pass
        ld a, b
        cp 0x1B
        jr z, pt_hit_down
        cp 0x1D
        jr z, pt_hit_up

pt_pass:
        pop hl
        ld a, b
        or a
        ret

pt_hit_down:
        pop hl
        jr pt_down

pt_hit_up:
        pop hl
        jr pt_up

; pt_pfx. Take Ctrl-\ as the port-step prefix for this port. The next
; byte decides: Ctrl-[ moves down, Ctrl-] moves up. Anything else is
; data. A lone prefix waits, and the read continues on the next byte.
pt_pfx:
        pop hl
        ld a, (conin_port)
        ld e, a
        ld d, 0
        ld hl, con_pfx
        add hl, de
        ld (hl), 1
        xor a
        scf
        ret

pt_down:
        ld e, 0
        jr pt_dir

pt_up:
        ld e, 1

pt_dir:
        push de
        call pt_owner
        call pt_slot
        pop de
        cp 0xFF
        jr z, pt_stay
        ld d, a
        ld c, a
        ld b, 8

pt_loop:
        ld a, e
        or a
        jr z, pt_dec
        inc d
        ld a, d
        cp 8
        jr c, pt_try
        ld d, 0
        jr pt_try

pt_dec:
        ld a, d
        or a
        jr nz, pt_d1
        ld d, 7
        jr pt_try

pt_d1:
        dec d

pt_try:
        ld a, d
        cp c
        jr z, pt_stay
        or a
        jr z, pt_go
        call pt_live
        jr nz, pt_go
        djnz pt_loop

pt_stay:
        xor a
        scf
        ret

pt_go:
        call con_pfx_clear
        push de
        ld a, (conin_port)
        ld e, a
        ld d, 0
        ld hl, con_rdr
        add hl, de
        ld (hl), 0              ; this port's reader flag moves with it
        pop de
        ld a, d
        call pt_tcb
        push hl
        call pt_owner
        pop de
        push hl
        or a
        sbc hl, de
        pop hl
        jr z, pt_stay
        push de
        push hl
        ld a, (conin_port)
        or a
        jr nz, ptb_st1
        ld (PORT_TASK0), de
        jr ptb_cmp

ptb_st1:
        ld (PORT_TASK1), de

ptb_cmp:
        ld a, (conin_port)
        or a
        jr nz, ptb_c0
        ld hl, (PORT_TASK1)
        jr ptb_eq

ptb_c0:
        ld hl, (PORT_TASK0)

ptb_eq:
        or a
        sbc hl, de
        jr nz, ptb_old
        ld hl, 0
        ld a, (conin_port)
        or a
        jr nz, ptb_z0
        ld (PORT_TASK1), hl
        jr ptb_olost

ptb_z0:
        ld (PORT_TASK0), hl

ptb_olost:
        push de
        pop hl
        call port_wake_old

ptb_old:
        pop hl
        ld a, h
        or l
        jr z, ptb_new
        call port_wake_old

ptb_new:
        pop hl
        push hl
        call port_wake_new
        pop hl
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jr z, pt_lamp_sh
        call led_bank
        jr pt_move

pt_lamp_sh:
        ld a, 1
        ld (con_back), a
        call led_hold

pt_move:
        IF PRODUCT
        call port_cache_zap
        ENDIF
        ld a, 1
        scf
        ret

; pt_owner. TCB bound to conin_port. Call. Shell bank mapped.
; Return. HL holds that TCB, or 0. Clobber. AF, HL.
pt_owner:
        ld a, (conin_port)
        or a
        jr nz, pto_1
        ld hl, (PORT_TASK0)
        ret

pto_1:
        ld hl, (PORT_TASK1)
        ret

; pt_is_shell. Z when the TCB bound to conin_port is the shell.
; A client owner gets the single-key step bytes as data. Call. Shell
; bank mapped. Return. Z for the shell, NZ for a client or no owner.
; Clobber. AF, DE, HL. BC kept.
pt_is_shell:
        call pt_owner
        ld de, TCB_SHELL
        or a
        sbc hl, de
        ret

; con_pfx_clear. Drop both Ctrl-\ prefixes. A create, clear, exit, or
; bind changes which task would see the next byte. The raw reader flag
; is per port and is cleared by pt_go or port_clear_hl, so a move on
; one port does not strip a reader waiting on the other.
; Call. Shell bank mapped. Return. Cleared. Clobber. AF.
con_pfx_clear:
        xor a
        ld (con_pfx), a
        ld (con_pfx + 1), a
        ret

; pt_slot. Ring slot for the TCB in HL. Call. HL holds the TCB.
; Return. A is 0 for the shell, 1 to 7 for a client, or 0xFF.
; Clobber. AF, DE, HL.
pt_slot:
        push bc
        push hl
        ld de, TCB_SHELL
        or a
        sbc hl, de
        pop hl
        jr nz, pts_scan
        pop bc
        xor a
        ret

pts_scan:
        ld b, 1
        ld de, cl_tcb_tab

pts_lp:
        ld a, (de)
        cp l
        jr nz, pts_nx
        inc de
        ld a, (de)
        dec de
        cp h
        jr z, pts_hit

pts_nx:
        inc de
        inc de
        inc b
        ld a, b
        cp CLIENT_N+1
        jr c, pts_lp
        pop bc
        ld a, 0xFF
        ret

pts_hit:
        ld a, b
        pop bc
        ret

; pt_live. Started-client test. Slot A is 1 to 7.
; Call. A holds the slot. Return. NZ when CLIENT_HAVE is set.
; BC and DE kept. Clobber. AF, HL.
pt_live:
        push de
        push bc
        dec a
        ld e, a
        ld d, 0
        ld hl, CLIENT_HAVE
        add hl, de
        ld a, (hl)
        or a
        pop bc
        pop de
        ret

; pt_tcb. TCB for ring slot A. Call. A is 0 to 7.
; Return. HL holds that TCB. Clobber. AF, DE, HL.
pt_tcb:
        or a
        jr z, ptt_sh
        dec a
        ld hl, cl_tcb_tab
        ld e, a
        ld d, 0
        add hl, de
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        ret

ptt_sh:
        ld hl, TCB_SHELL
        ret

; port_give. Deliver A, or consume a turn key.
; A move blocks this task and wakes it with no port, so the
; console wait runs again. A stay waits for the next byte.
; Call. A holds the byte taken from the ring. Return. Never.
port_give:
        call port_turn
        jp nc, return_a
        jp z, conin_empty
        call mark_blocked
        ld hl, (pxCurrentTCB)
        call port_wake_old
        jp nu_decision

; port_wake_old. Wake a console waiter that lost its port.
; A disk waiter is left blocked. The task is unlinked from every console
; chain even when its state is not BLOCKED, so wake_port always makes
; progress. Only a BLOCKED task is woken. Call. HL holds the old owner.
; Return. Woken, unlinked, or left as it was.
; Clobber. AF, BC, DE, HL, IX.
port_wake_old:
        call port_is_disk
        ret z
        push hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        pop hl
        push af
        push hl
        pop ix
        di
        ld hl, cq0_head
        call dc_chain
        ld hl, cq1_head
        call dc_chain
        ld hl, wait_tx0
        call dc_chain
        ld hl, wait_tx1
        call dc_chain
        ei
        pop af
        cp STATE_BLOCKED
        ret nz
        push ix
        pop hl
        xor a
        call set_result
        push ix
        pop hl
        jp wake_ready

; port_is_disk. Z when HL is the disk waiter or a queued disk caller.
; Call. HL holds the TCB. Return. Z if so. HL kept. Clobber. AF, BC, DE.
port_is_disk:
        push hl
        ld de, (disk_waiter)
        or a
        sbc hl, de
        pop hl
        ret z
        push hl
        ld de, q_waiters
        ld b, Q_SLOTS

pid_lp:
        ld a, (de)
        cp l
        jr nz, pid_next
        inc de
        ld a, (de)
        dec de
        cp h
        jr z, pid_yes

pid_next:
        inc de
        inc de
        djnz pid_lp
        pop hl
        or 1
        ret

pid_yes:
        pop hl
        xor a
        ret

; port_wake_new. Ready a task that just gained a port.
; Stored console output goes out first. A disk waiter stays blocked.
; A task already on a console chain stays there for wake_consoles
; or wake_tx. Any other blocked task resumes with A = 0. FN_PWAIT
; ignores that byte and looks up the port again. A raw FN_CONIN that
; blocked in conin_gate returns that 0 once. Call. HL holds the new
; owner. Shell bank mapped. Return. Woken, or left as it was.
; Clobber. AF, BC, DE, HL, IX.
port_wake_new:
        push hl
        call cout_flush
        pop hl
        call port_is_disk
        ret z
        push hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        pop hl
        cp STATE_BLOCKED
        ret nz
        push hl
        pop ix
        di
        ld hl, cq0_head
        call wq_find_ix
        jr nz, pwn_stay
        ld hl, cq1_head
        call wq_find_ix
        jr nz, pwn_stay
        ld hl, wait_tx0
        call wq_find_ix
        jr nz, pwn_stay
        ld hl, wait_tx1
        call wq_find_ix
        jr nz, pwn_stay
        push ix
        pop hl
        xor a
        call set_result
        push ix
        pop hl
        call wake_ready
        ei
        ret

pwn_stay:
        ei
        ret

; sys_pwait. Block until the caller owns a port. A task that already
; owns one returns at once. Call. Shell bank mapped. Return. A is 0.
sys_pwait:
        ld hl, (pxCurrentTCB)
        ld de, (PORT_TASK0)
        or a
        sbc hl, de
        jr z, pw_have
        ld hl, (pxCurrentTCB)
        ld de, (PORT_TASK1)
        or a
        sbc hl, de
        jr z, pw_have
        call mark_blocked
        jp nu_decision

pw_have:
        xor a
        jp return_a

; cout_n. Bytes held for the shell and the seven clients. Slot 0 is the
; shell. Slots 1 to 7 are the clients.
; cout_at. Next byte to send in that slot's segment.
; cout_seg. 0 none, 1 cout_buf, 2 cout_buf+128.
; cout_alloc. Bit 0 and bit 1 name a segment in use.
; The pool is two 128-byte segments handed out on demand. See
; cout_save for the size reason and the drop rule.
cout_n:         defs 8, 0
cout_at:        defs 8, 0
cout_seg:       defs 8, 0
cout_alloc:     defb 0
cout_buf:       defs 256, 0

        ELSE
shell_task:
        ld c, FN_CLIENT
        ld e, 0
        call syscall
        ld c, FN_CLIENT
        ld e, 1
        call syscall
        ld c, FN_CLIENT
        ld e, 2
        call syscall
shell_wait:
        ld c, FN_RELEASE
        call syscall
        jr shell_wait
        ENDIF

; yield. Yield the CPU. Issues FN_YIELD and returns on resume.
; Call. Any task. Return. Resumed. Clobber. AF, BC.
yield:
        ld c, FN_YIELD
        call syscall
        ret

; wait_ge. Wait for a flag floor. Spins through yield until (HL) >= A.
; Call. HL holds the flag byte, A the minimum. Return. Flag reached.
; Clobber. AF, B.
wait_ge:
        ld b, a
; wg_lp. Flag poll. One check per pass; yields while below the floor.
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

; inc_word. 16-bit increment under DI. Increments the word at HL with
; interrupts off; ei/ret is the return so the publishing store stays before EI.
; Call. HL holds the word. Return. Incremented. Clobber. AF and IFF.
inc_word:
        di
        ld e, (hl+)
        ld d, (hl)
        inc de
        ld (hl-), d
        ld (hl), e
        ; Both stores have retired. ei/ret is the return. The host
        ; samples one instruction early, so the publishing store stays
        ; before EI: a strike on that store would tear the word.
        ; PORT_HOLD here would drop a real poll on a tick flood.
        ei
        ret

; load_word. 16-bit load under DI. Returns the word at HL in DE; both bytes
; are read with interrupts off so the word is not torn.
; Call. HL holds the word. Return. DE holds the value. Clobber. AF, DE, IFF.
load_word:
        di
        ld e, (hl+)
        ld d, (hl)
        ; Both bytes were read under DI, so the word is not torn.
        ; ei/ret is the return. The second load stays before EI because
        ; the host can strike the instruction after EI.
        ei
        ret

; scan_dir. Scan one directory cluster for a name. Call. DE names the
; cluster, HL the 11-byte name. Return. Z when found with DI holding the
; entry. Clobber. AF, BC, HL.
scan_dir:
        xor a
        ld (dir_hello), a
        ld (dir_onlyb), a
        ld hl, 0
        ld (dir_n), hl
        call set_wild
        ld c, 17
        ld de, fcb_work
        call bdos_call
; sd_lp. Directory sector loop. Walks the sectors of the cluster.
sd_lp:
        cp 0xFF
        ret z
        ld (dir_idx), a
        ld hl, name_hello
        call cmp_ent
        jr nz, sd_ob
        ld a, 1
        ld (dir_hello), a
; sd_ob. One-byte compare of the directory entry name.
sd_ob:
        ld a, (dir_idx)
        ld hl, name_onlyb
        call cmp_ent
        jr nz, sd_ct
        ld a, 1
        ld (dir_onlyb), a
; sd_ct. Entry counter. Counts entries in the sector.
sd_ct:
        ld hl, (dir_n)
        inc hl
        ld (dir_n), hl
        call yield
        ld c, 18
        ld de, 0
        call bdos_call
        jr sd_lp

; drain_rx. Drain the console ring. Discards bytes until the ring is empty.
; Call. Console idle expected. Return. Drained. Clobber. AF, HL.
drain_rx:
        call const
        or a
        ret z
        ld c, 6
        ld e, 0xFF
        ld d, 0
        call bdos_call
        jr drain_rx

; set_fcb. Stage an 11-byte name into fcb_work. Call. HL holds the name.
; Return. Staged. Clobber. AF, BC, DE, HL.
set_fcb:
        push hl
        ld hl, fcb_work
        ld b, 36
        xor a
; sf_z. Name terminator. Pads the FCB name with spaces.
sf_z:
        ld (hl+), a
        djnz sf_z
        pop hl
        ld de, fcb_work+1
        ld bc, 11
        ldir
        ret

; set_wild. Stage the wildcard search FCB. Question marks in all 11 bytes.
set_wild:
        ld hl, fcb_work
        ld b, 36
        xor a
; sw_z. Wildcard terminator. Pads with '?'.
sw_z:
        ld (hl+), a
        djnz sw_z
        ld hl, fcb_work+1
        ld b, 11
        ld a, '?'
; sw_q. Wildcard fill. Writes the '?' bytes.
sw_q:
        ld (hl+), a
        djnz sw_q
        ret

; A = directory index 0..3. HL = 11-byte name. The record's first
; byte is the user number, so the name starts at byte 1. Z on a match.
; cmp_ent. Compare a directory entry with the staged name. Call. DI names
; the entry, fcb_work the name. Return. Z on match. Clobber. AF, BC, HL.
cmp_ent:
        push hl
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, (bdos_dma)
        add hl, de
        inc hl
        pop de
        ld b, 11
; ce_lp. Name compare loop. Eleven bytes, space-padded.
ce_lp:
        ld a, (de)
        cp (hl)
        ret nz
        inc de
        inc hl
        djnz ce_lp
        xor a
        ret

; ck_hello. Check the HELLO record. Verifies the 0x5A+i pattern.
; Call. Record in bdos_rec. Return. Z on match. Clobber. AF, BC, HL.
ck_hello:
        ld hl, 0x0080
        ld b, 64
        ld c, 0x5A
; ck_lp. Record check loop. 128 bytes of 0x5A+i.
ck_lp:
        ld a, (hl)
        cp c
        ret nz
        inc c
        inc hl
        djnz ck_lp
        ld a, (0x00C0)
        or a
        ret

; reload_rec. Re-read the HELLO record from disk for the recheck.
reload_rec:
        ld hl, saved_rec
        ld de, 0x0080
        ld bc, 128
        ldir
        ret

; A grown write publishes the directory size before it returns.
; Function 35 reads that size, not the open cache. GROW's second
; record is past the first cluster's 128 bytes, so the directory must
; already say 2 records. SIDE is a different file: it drops the cache,
; and the next GROW write reloads the directory. A stale 128-byte size
; would make zero_gap erase the second record. GAP is closed at one
; record after three were stored, then a random write at record 2 has
; to zero the hole and publish 3 records.
; prove_grow. Prove record growth. A write past the old end shows the new
; record count before close; a second file's write leaves earlier records
; alone; a hole reads back as zeros. Call. Files staged. Return. GROW proved.
; Clobber. AF, BC, DE, HL.
prove_grow:
        ld hl, name_grow
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_o
        ld a, 0x11
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_o
        ld a, 0x22
        call fill_dma
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_o
        ld hl, name_grow
        call set_fcb
        ld c, 35
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_o
        ld a, 2
        call ck_nrec
        jp nz, fail_o

        ld hl, name_side
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_t
        ld a, 0x77
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_t
        ld hl, name_grow
        call set_fcb
        ld a, 2
        ld (fcb_work+32), a
        ld a, 0x66
        call fill_dma
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_t
        ld hl, name_grow
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_t
        xor a
        ld (fcb_work+32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_t
        ld a, 0x11
        call ck_rec
        jp nz, fail_t
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_t
        ld a, 0x22
        call ck_rec
        jp nz, fail_t
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_t
        ld a, 0x66
        call ck_rec
        jp nz, fail_t

        ld hl, name_gap
        call set_fcb
        ld c, 22
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_u
        ld a, 0x11
        call fill_dma
        xor a
        ld (fcb_work+32), a
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld c, 21
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld a, 1
        ld (fcb_work+15), a
        xor a
        ld (fcb_work+12), a
        ld (fcb_work+14), a
        ld c, 16
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_u
        ld hl, name_gap
        call set_fcb
        ld c, 35
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld a, 1
        call ck_nrec
        jp nz, fail_u
        ld hl, name_gap
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_u
        ld a, 2
        ld (fcb_work+33), a
        xor a
        ld (fcb_work+34), a
        ld (fcb_work+35), a
        ld a, 0x22
        call fill_dma
        ld c, 34
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld hl, name_gap
        call set_fcb
        ld c, 35
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld a, 3
        call ck_nrec
        jp nz, fail_u
        ld hl, name_gap
        call set_fcb
        ld c, 15
        ld de, fcb_work
        call bdos_call
        inc a
        jp z, fail_u
        xor a
        ld (fcb_work+32), a
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld a, 0x11
        call ck_rec
        jp nz, fail_u
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        xor a
        call ck_rec
        jp nz, fail_u
        ld c, 20
        ld de, fcb_work
        call bdos_call
        or a
        jp nz, fail_u
        ld a, 0x22
        call ck_rec
        jp nz, fail_u
        ld a, 1
        ld (grow_ok), a
        ret

; A = fill byte. 128 bytes at the current DMA.
; fill_dma. Fill the DMA record with a byte. Call. A holds the byte.
; Return. bdos_rec filled. Clobber. AF, BC, DE, HL.
fill_dma:
        ld hl, (bdos_dma)
        ld b, 128
; fd_lp. DMA fill loop. 128 bytes of A.
fd_lp:
        ld (hl+), a
        djnz fd_lp
        ret

; A = expected byte. Z when all 128 DMA bytes match.
; ck_rec. Check the DMA record against a byte. Call. A holds the byte.
; Return. Z on match. Clobber. AF, BC, HL.
ck_rec:
        ld hl, (bdos_dma)
        ld b, 128
        ld c, a
; ckr_lp. Record check loop. 128 bytes.
ckr_lp:
        ld a, (hl)
        cp c
        ret nz
        inc hl
        djnz ckr_lp
        xor a
        ret

; A = record count. Z when function 35 stored that count in r0 and
; r1 = r2 = 0.
; ck_nrec. Check a file record on disk. Call. A holds the record number.
; Return. Z on match with the saved expectation. Clobber. AF, BC, DE, HL.
ck_nrec:
        ld hl, fcb_work+33
        cp (hl)
        ret nz
        inc hl
        ld a, (hl)
        or a
        ret nz
        inc hl
        ld a, (hl)
        or a
        ret

; cmp_saved. Compare the disk record with saved_rec. Return. Z on match.
cmp_saved:
        ld hl, 0x0080
        ld de, saved_rec
        ld b, 128
; cs_lp. Saved-record compare loop. 128 bytes.
cs_lp:
        ld a, (de)
        cp (hl)
        ret nz
        inc hl
        inc de
        djnz cs_lp
        xor a
        ret

; report. Print the proof banner. Emits SPAWN/FIT/CAN/HELLO/OTH/N/COPY/
; GROW/S1/S2/CS/SRCH/BD/CD/BONLY/PAIR/OVF/PAGE/TRAP/COM and the counts,
; then PASS. Call. All phases done. Return. Banner printed.
; Clobber. AF, BC, DE, HL.
report:
        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_spawn
        call puts
        ld a, (spawn_over)
        call puthex8
        ld hl, s_fit
        call puts
        ld a, (spawn_fit)
        call puthex8
        ld hl, s_can
        call puts
        ld a, (canary_byte)
        call puthex8
        ld hl, s_hello
        call puts
        ld a, (hello_ok)
        call putdec8
        ld hl, s_oth
        call puts
        ld a, (a_oth)
        call putdec8
        ld hl, s_n
        call puts
        ld hl, (a_n)
        call putdec
        ld hl, s_copy
        call puts
        ld a, (copy_ok)
        call putdec8
        ld hl, s_grow
        call puts
        ld a, (grow_ok)
        call putdec8
        ld hl, s_s1
        call puts
        ld a, (hello_rc)
        ld d, 0
        ld e, a
        call puthex16
        ld hl, s_s2
        call puts
        ld a, (copy_rc)
        ld d, 0
        ld e, a
        call puthex16
        ld hl, s_cs
        call puts
        ld a, (cs_ok)
        call putdec8
        ld hl, s_srch
        call puts
        ld a, (srch_ok)
        call putdec8
        ld hl, s_bd
        call puts
        ld a, (bd_ok)
        call putdec8
        ld hl, s_cd
        call puts
        ld a, (cd_ok)
        call putdec8
        ld hl, s_bonly
        call puts
        ld a, (bonly_ok)
        call putdec8
        ld hl, s_pair
        call puts
        ld a, (pair_ok)
        call putdec8
        ld hl, s_ovf
        call puts
        ld a, (ovf_ok)
        call putdec8
        ld hl, s_page
        call puts
        ld a, (page_ok)
        call putdec8
        ld hl, s_trap
        call puts
        ld a, (trap_ok)
        call putdec8
        ld hl, s_kill
        call puts
        ld a, (kill_reaped)
        call putdec8
        ld hl, s_com
        call puts
        ld a, (com_ok)
        call putdec8
        ld hl, s_share
        call puts
        ld a, (share_ok)
        call putdec8
        ld hl, s_deny
        call puts
        ld a, SH_DENY
        call put_sh
        ld hl, s_read
        call puts
        ld a, SH_READ
        call put_sh
        ld hl, s_othr
        call puts
        ld a, SH_OTHR
        call put_sh
        ld hl, s_priv
        call puts
        ld a, SH_PRIV
        call put_sh
        ld hl, s_miss
        call puts
        ld a, (miss_ok)
        call putdec8
        ld hl, s_usel
        call puts
        ld a, SH_USEL
        call put_sh
        ld hl, s_srca
        call puts
        ld a, (srca_ok)
        call putdec8
        ld hl, s_srcb
        call puts
        ld a, SH_SRCB
        call put_sh
        ld hl, s_map16
        call puts
        ld a, (map16_n)
        call putdec8
        ld a, 10
        call putc
        ld hl, s_pass
        jp puts

; puts. Print a zero-terminated string to the host port. Linked for the
; proof stop path (nu_fail); the passing run never calls it. This copy
; is in the shell bank. A product client bank does not hold it, so
; nu_fail maps the shell bank before the call. Call. HL holds the string.
; Return. Z, HL past the terminator. Clobber. AF.
puts:
        ld a, (hl)
        or a
        ret z
        call putc
        inc hl
        jr puts

; putc. Host-port byte out. Writes TDR0 directly (polled, no driver).
; Call. A holds the byte. Return. Sent. Clobber. None.
putc:
        out (TDR0), a
        ret

; puthex16. Print HL as four hex digits. Call. HL holds the value.
; Return. Printed. Clobber. AF, BC, HL.
puthex16:
        ld a, d
        call puthex8
        ld a, e
; puthex8. Print A as two hex digits. Call. A holds the value.
; Return. Printed. Clobber. AF, BC.
puthex8:
        push af
        rrca
        rrca
        rrca
        rrca
        call puthex_nib
        pop af
; puthex_nib. Print the low nibble of A as one digit. Call. A set.
; Return. Printed. Clobber. AF.
puthex_nib:
        and 0x0F
        add a, '0'
        cp '0'+10
        jp c, putc
        add a, 7
        jp putc

; putdec8. Print A as decimal without leading zeros. Call. A holds 0-255.
; Return. Printed. Clobber. AF, BC, DE.
putdec8:
        push hl
        ld l, a
        ld h, 0
        call putdec
        pop hl
        ret

; putdec. Print HL as decimal without leading zeros; always emits the
; units digit. Quotient steps are one failing sbc hl,de per decimal place.
; Call. HL holds the value under 10000. Return. Printed.
; Clobber. AF, BC, DE, HL.
putdec:
        push bc
        ld c, 0
        ld de, 10000
        call putdec_dig
        ld de, 1000
        call putdec_dig
        ld de, 100
        call putdec_dig
        ld de, 10
        call putdec_dig
        ld a, l
        add a, '0'
        call putc
        pop bc
        ret

; putdec_dig. Emit one decimal digit plus '0'. Call. A holds 0-9.
; Return. Printed. Clobber. AF.
putdec_dig:
        ld a, '0'-1
; putdec_lp. Decimal place loop. Subtracts the place value to a quotient.
putdec_lp:
        inc a
        or a
        sbc hl, de
        jr nc, putdec_lp
        add hl, de
        cp '0'
        jr nz, putdec_em
        ld a, c
        or a
        ret z
        ld a, '0'
; putdec_em. Emit the units digit. Always prints, even when zero.
putdec_em:
        ld c, 1
        jp putc

fcb_work:       defs 36, 0
saved_rec:      defs 128, 0
; Bank-local progress. Each bank holds its own copy; cross-bank signals
; live packed in sh_bits in the nucleus. Call. Task-local.
; Return. Untouched by other banks.
miss_ok:        defb 0
srca_ok:        defb 0
share_ok:       defb 0
map16_n:        defb 0
map_drv:        defb 0
ren_phase:      defb 0
kill_try_n:     defb 0
kill_reaped:    defb 0

name_hello:     defb 'H','E','L','L','O',' ',' ',' ','T','X','T'
name_onlyb:     defb 'O','N','L','Y','B',' ',' ',' ','T','X','T'
name_copy:      defb 'C','O','P','Y',' ',' ',' ',' ','T','X','T'
name_temp:      defb 'T','E','M','P',' ',' ',' ',' ','T','X','T'
name_temp2:     defb 'T','E','M','P','2',' ',' ',' ','T','X','T'
name_temp3:     defb 'T','E','M','P','3',' ',' ',' ','T','X','T'
name_kill:      defb 'K','I','L','L',' ',' ',' ',' ','T','X','T'
name_grow:      defb 'G','R','O','W',' ',' ',' ',' ','T','X','T'
name_side:      defb 'S','I','D','E',' ',' ',' ',' ','T','X','T'
name_gap:       defb 'G','A','P',' ',' ',' ',' ',' ','T','X','T'
name_share:     defb 'S','H','A','R','E',' ',' ',' ','T','X','T'
name_share2:    defb 'S','H','A','R','E','2',' ',' ','T','X','T'
name_other:     defb 'O','T','H','E','R',' ',' ',' ','T','X','T'
name_usetst:    defb 'U','S','E','T','S','T',' ',' ','T','X','T'
name_srca:      defb 'S','R','C','_','A',' ',' ',' ','T','X','T'
name_srcb:      defb 'S','R','C','_','B',' ',' ',' ','T','X','T'

s_fail:         defm "FAIL "
                defb 0
s_spawn:        defm "SPAWN="
                defb 0
s_fit:          defm " FIT="
                defb 0
s_can:          defm " CAN="
                defb 0
s_hello:        defm " HELLO="
                defb 0
s_oth:          defm " OTH="
                defb 0
s_n:            defm " N="
                defb 0
s_copy:         defm " COPY="
                defb 0
s_grow:         defm " GROW="
                defb 0
s_s1:           defm " S1="
                defb 0
s_s2:           defm " S2="
                defb 0
s_cs:           defm " CS="
                defb 0
s_srch:         defm " SRCH="
                defb 0
s_bd:           defm " BD="
                defb 0
s_cd:           defm " CD="
                defb 0
s_bonly:        defm " BONLY="
                defb 0
s_pair:         defm " PAIR="
                defb 0
s_ovf:          defm " OVF="
                defb 0
s_page:         defm " PAGE="
                defb 0
s_trap:         defm " TRAP="
                defb 0
s_kill:         defm " KILL="
                defb 0
s_com:          defm " COM="
                defb 0
s_share:        defm " SHARE="
                defb 0
s_deny:         defm " DENY="
                defb 0
s_read:         defm " READ="
                defb 0
s_othr:         defm " OTHR="
                defb 0
s_priv:         defm " PRIV="
                defb 0
s_miss:         defm " MISS="
                defb 0
s_usel:         defm " USEL="
                defb 0
s_srca:         defm " SRCA="
                defb 0
s_srcb:         defm " SRCB="
                defb 0
s_map16:        defm " MAP16="
                defb 0
s_pass:         defb 'P','A','S','S',10,0

        IF !PRODUCT
; Hand-assembled COM. Spawn copies these bytes to 0x0100, so every
; address inside the image is 0x0100 plus the displacement from com_image.
defc COM_MSG         = 0x0100 + com_msg - com_image
defc COM_LINE        = 0x0100 + com_line - com_image

com_image:
        ld sp, CCP_ORG - 1
        ld a, (0x005C)
        or a
        jp nz, com_bad
        ld hl, CCP_ORG - 0x210
        in0 a, (BBR)
        ld (hl), a
        ld c, FN_YIELD
        call syscall
        in0 a, (BBR)
        ld b, a
        ld a, (hl)
        cp b
        jp nz, com_bad
        ld c, 10
        ld de, COM_LINE
        call 5
        ld a, (COM_LINE + 1)
        cp 1
        jp nz, com_bad
        ld a, (COM_LINE + 2)
        cp 'Z'
        jp nz, com_bad
        ld c, 9
        ld de, COM_MSG
        call 5
        ld hl, 1024
com_kb:
        push hl
        ld c, 2
        ld e, 'A'
        call 5
        pop hl
        dec hl
        ld a, h
        or l
        jr nz, com_kb
        ; The last byte can still be sitting in the TX ring. Leaving
        ; now kills the task before the ISR writes it to the port.
        in0 a, (BBR)
        cp BBR_B
        jr z, com_drain_b

com_drain_c:
        ld a, (asci0TxCount)
        or a
        jr nz, com_drain_c
        jr com_drained

com_drain_b:
        ld a, (asci1TxCount)
        or a
        jr nz, com_drain_b

com_drained:
        in0 a, (BBR)
        cp BBR_B
        jr z, com_mark_b
        ld (com_c_stk), a
        ld a, 1
        ld (com_c_ok), a
        jp 0

com_mark_b:
        ld (com_b_stk), a
        ld a, 1
        ld (com_b_ok), a
        jp 0

com_bad:
        ld e, 'Q'
        jp nu_fail

com_msg:
        defm "COM$"
com_line:
        defb 8, 0
        defs 8, 0
com_end:
        ENDIF
