; Three user tasks, one copy in every bank. Shared flags are in common.
; Each task's FCB and DMA buffer live in its own bank.

task_a:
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
pair_wait_b:
        ld a, (pair_b_ok)
        or a
        jr nz, pair_b_ready
        call yield
        jr pair_wait_b
pair_b_ready:
        ld a, 1
        ld (pair_ok), a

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
trap_wait:
        ld a, (trap_ok)
        or a
        jr nz, trap_done
        call yield
        jr trap_wait
trap_done:
        ld a, 1
        ld (com_mode), a
        ld (com_go), a
        ld a, 6
        out (PORT_PHASE), a
com_wait_b:
        ld a, (com_dead)
        or a
        jr nz, com_launch
        call yield
        jr com_wait_b
com_launch:
        ld c, FN_COM
        call syscall
com_wait_x:
        ld a, (com_exits)
        cp 3
        jr z, com_done
        call yield
        jr com_wait_x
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
b_count_body:
        ld a, (a_phase)
        cp 4
        jr nc, b_dir
        ld hl, b_count
        call inc_word
        call yield
        jr b_count_lp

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
b_hang:
        ld a, (com_go)
        or a
        jr z, b_hang_y
        jp 0
b_hang_y:
        call yield
        jr b_hang

task_c:
        ld a, (trap_go)
        or a
        jr z, task_c_spin
        ld a, 0x80
        out0 (ITC), a
        jp 0
task_c_spin:
        ld hl, c_count
        call inc_word
        call yield
        jr task_c

fail_p:
        ld e, 'P'
        jp nu_fail
fail_l:
        ld e, 'L'
        jp nu_fail
fail_r:
        ld e, 'R'
        jp nu_fail
fail_h:
        ld e, 'H'
        jp nu_fail
fail_k:
        ld e, 'K'
        jp nu_fail
fail_y:
        ld e, 'Y'
        jp nu_fail
fail_d:
        ld e, 'D'
        jp nu_fail
fail_b:
        ld e, 'B'
        jp nu_fail
fail_i:
        ld e, 'I'
        jp nu_fail
fail_j:
        ld e, 'J'
        jp nu_fail
fail_z:
        ld e, 'Z'
        jp nu_fail
fail_o:
        ld e, 'O'
        jp nu_fail
fail_t:
        ld e, 'T'
        jp nu_fail
fail_u:
        ld e, 'U'
        jp nu_fail

; RST, BIOS, and NMI. TRAP is task C: ticks cannot raise the pin.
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
        call 0x0066
        ld a, (nmi_hits)
        or a
        jp z, fail_z
        ld a, 1
        ld (page_ok), a
        ret

call_hl:
        jp (hl)

bdos_call:
        call 0x0005
        ret

yield:
        ld c, FN_YIELD
        call syscall
        ret

; HL = flag byte, A = minimum value. Returns when the flag is >= A.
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

; HL = word address. Increments it with interrupts off.
inc_word:
        di
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc de
        ld (hl), d
        dec hl
        ld (hl), e
        ; Both stores have retired. ei/ret is the return. The host
        ; samples one instruction early, so the publishing store stays
        ; before EI: a strike on that store would tear the word.
        ; PORT_HOLD here would drop a real poll on a tick flood.
        ei
        ret

; HL = word address. DE = value.
load_word:
        di
        ld e, (hl)
        inc hl
        ld d, (hl)
        ; Both bytes were read under DI, so the word is not torn.
        ; ei/ret is the return. The second load stays before EI because
        ; the host can strike the instruction after EI.
        ei
        ret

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
sd_lp:
        cp 0xFF
        ret z
        ld (dir_idx), a
        ld hl, name_hello
        call cmp_ent
        jr nz, sd_ob
        ld a, 1
        ld (dir_hello), a
sd_ob:
        ld a, (dir_idx)
        ld hl, name_onlyb
        call cmp_ent
        jr nz, sd_ct
        ld a, 1
        ld (dir_onlyb), a
sd_ct:
        ld hl, (dir_n)
        inc hl
        ld (dir_n), hl
        call yield
        ld c, 18
        ld de, 0
        call bdos_call
        jr sd_lp

drain_rx:
        call const
        or a
        ret z
        ld c, 6
        ld e, 0xFF
        ld d, 0
        call bdos_call
        jr drain_rx

set_fcb:
        push hl
        ld hl, fcb_work
        ld b, 36
        xor a
sf_z:
        ld (hl), a
        inc hl
        djnz sf_z
        pop hl
        ld de, fcb_work+1
        ld bc, 11
        ldir
        ret

set_wild:
        ld hl, fcb_work
        ld b, 36
        xor a
sw_z:
        ld (hl), a
        inc hl
        djnz sw_z
        ld hl, fcb_work+1
        ld b, 11
        ld a, '?'
sw_q:
        ld (hl), a
        inc hl
        djnz sw_q
        ret

; A = directory index 0..3. HL = 11-byte name. The record's first
; byte is the user number, so the name starts at byte 1. Z on a match.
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
ce_lp:
        ld a, (de)
        cp (hl)
        ret nz
        inc de
        inc hl
        djnz ce_lp
        xor a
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
        ld a, (0x00C0)
        or a
        ret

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
fill_dma:
        ld hl, (bdos_dma)
        ld b, 128
fd_lp:
        ld (hl), a
        inc hl
        djnz fd_lp
        ret

; A = expected byte. Z when all 128 DMA bytes match.
ck_rec:
        ld hl, (bdos_dma)
        ld b, 128
        ld c, a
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

cmp_saved:
        ld hl, 0x0080
        ld de, saved_rec
        ld b, 128
cs_lp:
        ld a, (de)
        cp (hl)
        ret nz
        inc hl
        inc de
        djnz cs_lp
        xor a
        ret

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
        ld hl, s_com
        call puts
        ld a, (com_ok)
        call putdec8
        ld a, 10
        call putc
        ld hl, s_pass
        jp puts

puthex16:
        ld a, d
        call puthex8
        ld a, e
puthex8:
        push af
        rrca
        rrca
        rrca
        rrca
        call puthex_nib
        pop af
puthex_nib:
        and 0x0F
        add a, '0'
        cp '0'+10
        jp c, putc
        add a, 7
        jp putc

putdec8:
        push hl
        ld l, a
        ld h, 0
        call putdec
        pop hl
        ret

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

putdec_dig:
        ld a, '0'-1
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
putdec_em:
        ld c, 1
        jp putc

fcb_work:       defs 36, 0
saved_rec:      defs 128, 0

name_hello:     defb 'H','E','L','L','O',' ',' ',' ','T','X','T'
name_onlyb:     defb 'O','N','L','Y','B',' ',' ',' ','T','X','T'
name_copy:      defb 'C','O','P','Y',' ',' ',' ',' ','T','X','T'
name_temp:      defb 'T','E','M','P',' ',' ',' ',' ','T','X','T'
name_temp2:     defb 'T','E','M','P','2',' ',' ',' ','T','X','T'
name_grow:      defb 'G','R','O','W',' ',' ',' ',' ','T','X','T'
name_side:      defb 'S','I','D','E',' ',' ',' ',' ','T','X','T'
name_gap:       defb 'G','A','P',' ',' ',' ',' ',' ','T','X','T'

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
s_com:          defm " COM="
                defb 0
s_pass:         defb 'P','A','S','S',10,0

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
