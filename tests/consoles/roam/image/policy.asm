; tests/consoles/bank-switch/image/policy.asm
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
; Roam proof console policy. Console lead-in, attach, detach, relog,
; and drop-to-shell. Enter at the classifier via serve_port; commands
; apply in apply_pend. This image is the roam stage, not a frozen
; fixture.
;
; Console attach and one-bank relog. Runs in BANK_0.
;
; Ctrl-^ (0x1E) is the lead-in. The next byte is '1'..'7' (that bank's
; console), 'R' (relog the bank on this port), or 'S' (drop this port
; to the shell bank, which starts new instances). '8' and '9' are
; eaten. A second 0x1E is one literal lead-in for the guest. Anything
; else is the lead-in plus that byte. CCP editing uses 0x01..0x08, so
; those values are not the switch.
;
; Classify compacts only the bytes this serve added. A nested serve
; runs the driver and does not compact. The decision applies one
; queued command, then flushes a detached bank's saved output.

; Start one stopped bank as the stock guest. E names a bank index
; (4..6) or 0xFF for the first free one. The entry must be zero. The
; bank gets a fresh page and frame and joins the user list. Returns
; the bank number or 0xFF when the pick is taken or out of range.
; Call. Enabled dispatch. Return. A holds the bank or 0xFF.
; The explicit jumps are wide: the publish below pushed st_no out of
; short-jump range.
sys_start:
        ld a, (svc_arg)
        cp 0xFF
        jr z, st_auto
        cp 4
        jp c, st_no
        cp 7
        jp nc, st_no
        ld (sw_index), a
        call entry_of
        jp nz, st_no
        jr st_go

st_auto:
        ld a, 4
        ld (sw_index), a
st_aloop:
        ld a, (sw_index)
        cp 7
        jp nc, st_no
        call entry_of
        jr z, st_go
        ld hl, sw_index
        inc (hl)
        jr st_aloop

st_go:
        di
        call index_bbr
        call plant_page0
        ; plant_page0 leaves the guest bank mapped, and the bank's own
        ; copy of sw_index is still zero. Restore the system bank
        ; before reading any shared state.
        ld a, BBR_SYSTEM
        out0 (BBR), a
        call index_bbr
        ld c, a
        ld hl, guest_task
        ld (frame_pc), hl
        call tcb_of
        jr z, st_abort
        ld (st_tcb), hl
        ; Publish the guest entry so a later roam digit can attach.
        ; Without this the attach path sees a zero entry and drops
        ; the bank silently.
        ld a, (sw_index)
        add a, a
        ld e, a
        ld d, 0
        ld hl, entry_tab
        add hl, de
        ld de, guest_task
        ld (hl), e
        inc hl
        ld (hl), d
        ; A fresh TCB carries PRIO_IDLE. Stamp the user priority now;
        ; wake_ready requeues by this field, and the idle list would
        ; starve the guest.
        ld hl, (st_tcb)
        ld de, TCB_PRIO
        add hl, de
        ld (hl), PRIO_USER
        ld hl, CCP_ORG
        ld de, (st_tcb)
        call build_frame
        ld hl, (st_tcb)
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_READY
        inc hl
        xor a
        ld (hl), a
        ld a, PRIO_USER
        call list_for_prio
        ld hl, (st_tcb)
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        ld de, (st_tcb)
        call insert_end
        ld a, (sw_index)
        inc a
        jp return_a

st_abort:
        ld a, 0xFF
        jp return_a

st_no:
        ld a, 0xFF
        jp return_a

; A = port. 0 is ASCI0, 1 is ASCI1. The port stays on the stack so a
; nested serve can classify the other port.
serve_port:
        push af
        or a
        jr nz, sp_chk1
        ld a, (cl_depth0)
        or a
        jr nz, sp_inc0
        ld de, (asci0RxIn)
        ld (snap_in0), de
        ld a, (asci0RxCount)
        ld (snap_n0), a
sp_inc0:
        ld hl, cl_depth0
        inc (hl)
        call asm_asci0_interrupt
        jr sp_back

sp_chk1:
        ld a, (cl_depth1)
        or a
        jr nz, sp_inc1
        ld de, (asci1RxIn)
        ld (snap_in1), de
        ld a, (asci1RxCount)
        ld (snap_n1), a
sp_inc1:
        ld hl, cl_depth1
        inc (hl)
        call asm_asci1_interrupt
sp_back:
        di
        pop af
        ld (cl_port), a
        or a
        jr nz, sp_dec1
        ld hl, cl_depth0
        dec (hl)
        jp z, classify
        ret

sp_dec1:
        ld hl, cl_depth1
        dec (hl)
        jp z, classify
        ret

; Walk the new span. E is the read low byte. The page does not change.
; Kept bytes are stored at cl_dst, which also advances by its low byte.
; cl_fin consumes the span instead of rewinding it: the held lead-in
; stays in the hold state, and the count is recomputed from the two
; pointers so a stale count cannot wedge the ring full.
classify:
        xor a
        ld (cl_kept), a
        ld a, (cl_port)
        or a
        jr nz, cl_ld1
        ld de, (snap_in0)
        ld hl, (asci0RxIn)
        ld a, (snap_n0)
        jr cl_go

cl_ld1:
        ld de, (snap_in1)
        ld hl, (asci1RxIn)
        ld a, (snap_n1)
cl_go:
        ld (cl_base), a
        ld (cl_dst), de
cl_lp:
        ld a, e
        cp l
        jr z, cl_fin
        ld a, (de)
        ld (cl_byte), a
        call feed
        inc e
        jr cl_lp

cl_fin:
        push hl
        push de
        push bc
        ld a, (cl_port)
        or a
        jr nz, cf_1
        ld hl, (asci0RxIn)
        ld de, (asci0RxOut)
        or a
        sbc hl, de
        ld a, l
        ld (asci0RxCount), a
        or a
        jr nz, cf_done0
        xor a
        ld (asci0_rx_wake), a
cf_done0:
        pop bc
        pop de
        pop hl
        ret

cf_1:
        ld hl, (asci1RxIn)
        ld de, (asci1RxOut)
        or a
        sbc hl, de
        ld a, l
        ld (asci1RxCount), a
        or a
        jr nz, cf_done1
        xor a
        ld (asci1_rx_wake), a
cf_done1:
        pop bc
        pop de
        pop hl
        ret

; Consume a command, or keep the byte for the guest. Carry is unused.
feed:
        ld a, (cl_port)
        or a
        jr nz, fd_h1
        ld hl, sw_hold0
        jr fd_have

fd_h1:
        ld hl, sw_hold1
fd_have:
        ld a, (hl)
        or a
        jr nz, fd_second
        ld a, (cl_byte)
        cp SW_PREFIX
        jr nz, fd_keep
        ld (hl), 1
        ret

fd_keep:
        ld a, (cl_byte)
        jp emit_byte

fd_second:
        ld (hl), 0
        ld a, (cl_byte)
        cp SW_PREFIX
        jr z, fd_keep
        cp SW_RELOG
        jr z, fd_cmd
        cp SW_SHELL
        jr z, fd_cmd
        cp '1'
        jr c, fd_lit
        cp '8'
        jr c, fd_cmd
        cp '9' + 1
        jr c, fd_drop

fd_lit:
        ld a, SW_PREFIX
        call emit_byte
        ld a, (cl_byte)
        jp emit_byte

fd_drop:
        ret

fd_cmd:
        ld b, a
        ld a, (cl_port)
        ld c, a
        jp cmd_push

; A = byte to keep. A full ring drops it. The count stays <= 254,
; which is the driver's own full line.
emit_byte:
        push hl
        push de
        push bc
        ld c, a
        ld a, (cl_base)
        ld b, a
        ld a, (cl_kept)
        add a, b
        cp 254
        jr nc, em_full
        ld hl, (cl_dst)
        ld (hl), c
        inc l
        ld (cl_dst), hl
        ld hl, cl_kept
        inc (hl)
em_full:
        pop bc
        pop de
        pop hl
        ret

; Classify walks the new bytes with DE. This queue store must
; leave that cursor alone, or the next byte is read from page zero
; and the lead-in state machine loses the rest of the command.
cmd_push:
        ld a, (cmd_n)
        cp 4
        ret nc
        push de
        add a, a
        ld hl, cmd_q
        ld e, a
        ld d, 0
        add hl, de
        ld (hl), c
        inc hl
        ld (hl), b
        ld hl, cmd_n
        inc (hl)
        pop de
        ret

cmd_pop:
        ld a, (cmd_n)
        or a
        ret z
        ld hl, cmd_q
        ld a, (hl)
        ld (cmd_port), a
        inc hl
        ld a, (hl)
        ld (cmd_code), a
        ld hl, cmd_q + 2
        ld de, cmd_q
        ld bc, 6
        ldir
        ld hl, cmd_n
        dec (hl)
        ret

; One command per decision. The pop is under DI. The enable lands on
; the jump into the attach, so the queue slot is already free.
apply_pend:
        ld a, (cmd_n)
        or a
        ret z
        di
        call cmd_pop
apply_ei:
        ei
        jp apply_run

apply_run:
        ld a, (cmd_code)
        cp SW_RELOG
        jp z, apply_relog
        cp SW_SHELL
        jr z, apply_shell
        sub '1'
        ld (sw_index), a
        call entry_of
        ret z
        call index_bbr
        ld (sw_bbr), a
        ld a, (cmd_port)
        ld (sw_port), a
        jp attach_port

; 'S' drops this port on the shell bank. The shell is an ordinary
; bank, so attach runs the same path as a digit.
apply_shell:
        ld a, SHELL_IDX
        ld (sw_index), a
        call entry_of
        ret z
        call index_bbr
        ld (sw_bbr), a
        ld a, (cmd_port)
        ld (sw_port), a
        jp attach_port

; 'R' restarts the bank currently on this port.
apply_relog:
        ld a, (cmd_port)
        ld e, a
        ld d, 0
        ld hl, cons_attach
        add hl, de
        ld a, (hl)
        or a
        ret z
        ld (sw_bbr), a
        call bank_index
        ret nc
        ld (sw_index), a
        call entry_of
        ret z
        call tcb_of
        ld a, h
        or l
        ret z
        ld (relog_tcb), hl
        jp relog_now

; sw_port, sw_bbr, sw_index are set. The same bank on this port is a
; no-op. A bank already on the other port is detached first.
attach_port:
        ld a, (sw_port)
        ld e, a
        ld d, 0
        ld hl, cons_attach
        add hl, de
        ld a, (sw_bbr)
        cp (hl)
        ret z
        ld a, (sw_port)
        call detach_port
        ld a, (sw_index)
        ld e, a
        ld d, 0
        ld hl, bank_cons
        add hl, de
        ld a, (hl)
        cp 0xFF
        jr z, at_set
        call detach_port
at_set:
        ld a, (sw_port)
        ld e, a
        ld d, 0
        ld hl, cons_attach
        add hl, de
        ld a, (sw_bbr)
        ld (hl), a
        ld a, (sw_index)
        ld e, a
        ld d, 0
        ld hl, bank_cons
        add hl, de
        ld a, (sw_port)
        ld (hl), a
        ld a, (sw_index)
        inc a
        out (PORT_EVT), a
        jp flush_bank

; A = port. The bank that held it becomes detached. A CONIN waiter is
; parked so a later attach can arm it again. A cout-blocked flag is
; left alone: that byte still has to be sent.
detach_port:
        ld (det_port), a
        ld e, a
        ld d, 0
        ld hl, cons_attach
        add hl, de
        ld a, (hl)
        or a
        ret z
        ld (det_bbr), a
        xor a
        ld (hl), a
        ld a, (det_bbr)
        call bank_index
        ret nc
        ld (det_index), a
        ld e, a
        ld d, 0
        ld hl, bank_cons
        add hl, de
        ld (hl), 0xFF
        jp park_if_waiter

park_if_waiter:
        ld a, (det_port)
        or a
        jr nz, pk1
        ld a, (wait0)
        or a
        ret z
        xor a
        ld (wait0), a
        ld hl, (wait_tcb0)
        jr pk_chk

pk1:
        ld a, (wait1)
        or a
        ret z
        xor a
        ld (wait1), a
        ld hl, (wait_tcb1)
pk_chk:
        ld (det_tcb), hl
        inc hl
        inc hl
        ld a, (hl)
        ld hl, det_bbr
        cp (hl)
        ret nz
        ld a, (det_port)
        or a
        jr nz, pk_clr1
        xor a
        ld (wait0), a
        jr pk_flag

pk_clr1:
        xor a
        ld (wait1), a
pk_flag:
        ld a, (det_index)
        call out_ptr
        inc hl
        ld a, (hl)
        cp OUT_FLAG_COUT
        ret z
        ld (hl), OUT_FLAG_CONIN
        inc hl
        inc hl
        ld de, (det_tcb)
        ld (hl), e
        inc hl
        ld (hl), d
        ret

; Send the saved bytes, then the one cout that blocked, then re-arm a
; parked CONIN. flush_n counts only bank 1 (index 0), which is the
; bank the host switches away from.
flush_bank:
        ld a, (sw_index)
        call out_ptr
        ld (fl_ptr), hl
        ld a, (hl)
        ld (fl_n), a
        xor a
        ld (hl), a
        ld a, (fl_n)
        or a
        jr z, fl_flag
        ld b, a
        ld hl, (fl_ptr)
        ld de, OUT_DATA
        add hl, de
        ld (fl_data), hl
fl_lp:
        push bc
        ld hl, (fl_data)
        ld a, (hl)
        inc hl
        ld (fl_data), hl
        call flush_putc
        pop bc
        djnz fl_lp

fl_flag:
        ld hl, (fl_ptr)
        inc hl
        ld a, (hl)
        cp OUT_FLAG_COUT
        jr z, fl_cout
        cp OUT_FLAG_CONIN
        ret nz
        xor a
        ld (hl), a
        inc hl
        inc hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, (sw_port)
        or a
        jr nz, fl_arm1
        ld (wait_tcb0), de
        ld a, 1
        ld (wait0), a
        ld a, (asci0RxCount)
        or a
        ret z
        ld a, 1
        ld (asci0_rx_wake), a
        ret

fl_arm1:
        ld (wait_tcb1), de
        ld a, 1
        ld (wait1), a
        ld a, (asci1RxCount)
        or a
        ret z
        ld a, 1
        ld (asci1_rx_wake), a
        ret

fl_cout:
        xor a
        ld (hl), a
        inc hl
        ld a, (hl)
        inc hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        push de
        call flush_putc
        pop hl
        xor a
        call set_result
        jp wake_ready

flush_putc:
        ld (fl_byte), a
fp_go:
        ld a, (fl_byte)
        ld l, a
        ld a, (sw_port)
        or a
        jr nz, fp_p1
        call asm_asci0_putc
        ld a, l
        or a
        jr z, fp_cnt
        ld a, 0xE0
        out0 (IL), a
flush_ei:
        ei
        jp fp_go

fp_p1:
        call asm_asci1_putc
        ld a, l
        or a
        jr z, fp_cnt
        ld a, 0xE0
        out0 (IL), a
flush_ei1:
        ei
        jp fp_go

fp_cnt:
        ld a, (sw_index)
        or a
        ret nz
        ld hl, flush_n
        inc (hl)
        ld a, (hl)
        ld (flush_host), a
        ret

; The console is gone. Sixteen bytes stay in the bank slot. The next
; one blocks in that slot until flush sends it and wakes the task.
cout_detached:
        call cur_index
        jp nc, fail_svc
        call out_ptr
        ld a, (hl)
        cp OUT_ROOM
        jr nc, cd_block
        push hl
        ld c, a
        inc a
        ld (hl), a
        ld a, c
        add a, OUT_DATA
        ld e, a
        ld d, 0
        pop hl
        add hl, de
        ld a, (svc_arg)
        ld (hl), a
        xor a
        jp return_a

cd_block:
        inc hl
        ld a, (hl)
        cp OUT_FLAG_COUT
        jp z, fail_svc
        ld (hl), OUT_FLAG_COUT
        inc hl
        ld a, (svc_arg)
        ld (hl), a
        inc hl
        ld de, (pxCurrentTCB)
        ld (hl), e
        inc hl
        ld (hl), d
        call mark_blocked
        jp nu_decision

; Park a CONIN that blocked after the console moved. The waiter is
; not armed, so the byte stays for the bank that now owns the port.
conin_detached:
        call cur_index
        jp nc, fail_svc
        call out_ptr
        inc hl
        ld (hl), OUT_FLAG_CONIN
        inc hl
        inc hl
        ld de, (pxCurrentTCB)
        ld (hl), e
        inc hl
        ld (hl), d
        call mark_blocked
        jp nu_decision

; HL = the disk waiter sys_done just woke. One deferred relog is
; enough: the disk thread finishes a single request, and the queue
; holds the rest until each one completes.
relog_deferred:
        ld a, (relog_defer)
        or a
        ret z
        push hl
        inc hl
        inc hl
        ld a, (hl)
        pop hl
        ld hl, relog_defer
        cp (hl)
        ret nz
        ld (sw_bbr), a
        xor a
        ld (relog_defer), a
        ld a, (sw_bbr)
        call bank_index
        ret nc
        ld (sw_index), a
        call tcb_of
        ld (relog_tcb), hl
        jp relog_now

; Rebuild one bank. The nucleus, the disk thread, and the other banks
; stay. A bank inside a disk call is deferred until that call returns.
relog_now:
        di
        ld hl, (disk_waiter)
        ld de, (relog_tcb)
        ld a, h
        cp d
        jr nz, rn_q
        ld a, l
        cp e
        jr z, rn_defer

rn_q:
        ld hl, q_waiters
        ld b, Q_SLOTS
rn_qlp:
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        push hl
        ld hl, (relog_tcb)
        ld a, l
        cp e
        jr nz, rn_qn
        ld a, h
        cp d
        jr z, rn_qhit

rn_qn:
        pop hl
        djnz rn_qlp
        jr rn_go

rn_qhit:
        pop hl
rn_defer:
        ld a, (sw_bbr)
        ld (relog_defer), a
        jp relog_ei

rn_go:
        ld hl, (relog_tcb)
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        or a
        jr nz, rn_out
        ld hl, (relog_tcb)
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        call list_remove
rn_out:
        ld a, (sw_index)
        call out_ptr
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        call rn_disarm
        ld a, (sw_bbr)
        call ow_release_bank
        ld a, (sw_bbr)
        call plant_page0
        ld hl, bdos_line
        ld (hl), 0
        ld de, bdos_line + 1
        ld bc, disk_ctx_end - bdos_line - 1
        ldir
        ld hl, 0x0080
        ld (bdos_dma), hl
        ld a, BBR_SYSTEM
        out0 (BBR), a
        call entry_of
        ld (frame_pc), hl
        ld a, (sw_bbr)
        ld c, a
        ld hl, CCP_ORG
        ld de, (relog_tcb)
        call build_frame
        ld hl, (relog_tcb)
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_READY
        inc hl
        xor a
        ld (hl), a
        ld a, PRIO_USER
        call list_for_prio
        ld hl, (relog_tcb)
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        ld de, (relog_tcb)
        call insert_end
        ld a, (sw_index)
        inc a
        or 0x80
        out (PORT_EVT), a
relog_ei:
        ei
        ret

rn_disarm:
        ld hl, (wait_tcb0)
        ld de, (relog_tcb)
        ld a, l
        cp e
        jr nz, rn_d1
        ld a, h
        cp d
        jr nz, rn_d1
        xor a
        ld (wait0), a
rn_d1:
        ld hl, (wait_tcb1)
        ld de, (relog_tcb)
        ld a, l
        cp e
        ret nz
        ld a, h
        cp d
        ret nz
        xor a
        ld (wait1), a
        ret

cur_index:
        ld hl, (pxCurrentTCB)
        inc hl
        inc hl
        ld a, (hl)
        jp bank_index

; A = BBR. Carry set and A = 0..6 when it is a CP/M bank.
bank_index:
        cp BBR_A
        ret c
        cp 0xF1
        jr c, bi_ok
        or a
        ret

bi_ok:
        sub BBR_A
        srl a
        srl a
        srl a
        srl a
        scf
        ret

index_bbr:
        ld a, (sw_index)
        sla a
        sla a
        sla a
        sla a
        add a, BBR_A
        ret

; A = index. HL = that slot. 22 is not a shift.
out_ptr:
        ld hl, OUT_BASE
        or a
        ret z
        ld b, a
op_lp:
        ld de, OUT_STRIDE
        add hl, de
        djnz op_lp
        ret

; HL = entry. Z when this bank has no program.
entry_of:
        ld hl, entry_tab
        jr word_at

tcb_of:
        ld hl, tcb_tab
word_at:
        ld a, (sw_index)
        add a, a
        ld e, a
        ld d, 0
        add hl, de
        ld e, (hl)
        inc hl
        ld d, (hl)
        ex de, hl
        ld a, h
        or l
        ret

entry_tab:
        defw task_a
        defw task_b
        defw task_c
        defw task_shell
        defw 0
        defw 0
        defw 0

tcb_tab:
        defw TCB_A
        defw TCB_B
        defw TCB_C
        defw TCB_D
        defw TCB_E
        defw TCB_F
        defw TCB_G

cl_port:        defb 0
cl_base:        defb 0
cl_kept:        defb 0
cl_byte:        defb 0
cl_dst:         defw 0
sw_index:       defb 0
sw_bbr:         defb 0
sw_port:        defb 0
det_port:       defb 0
det_bbr:        defb 0
det_index:      defb 0
det_tcb:        defw 0
fl_ptr:         defw 0
fl_data:        defw 0
fl_n:           defb 0
fl_byte:        defb 0
relog_tcb:      defw 0
relog_defer:    defb 0
st_tcb:         defw 0
