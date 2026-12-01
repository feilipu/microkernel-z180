; Increment 9 nucleus. PRT0 and ASCI dispatch, one kernel stack, and
; one disk waiter. The disk thread is priority 2. A user blocks in
; FN_DISK until FN_DONE. Console input blocks per port. FN_YIELD and
; an empty FN_CONST leave the caller ready and switch.
;
; Register image, FreeRTOS Z180 order. Hardware or the CALL has
; already pushed PC. The stub pushes AF, then a synthesized IFF word
; (ld a,0x7F / inc a sets overflow, which the restore reads as
; interrupts enabled).
;
; Two scheduler writes of BBR, and no others in this file:
;   task_bbr_system  maps BANK_0. The next instruction loads the kernel SP.
;   task_bbr_task    maps the task. The next instruction is ld sp, hl.
; Kernel-mode has neither write. The ASCI top half does not touch a TCB.

entry_start:

prt0_isr:
        push af
        ld a, SRC_PRT
        jr isr_frame
asci0_isr:
        push af
        ld a, SRC_ASCI0
        jr isr_frame
asci1_isr:
        push af
        ld a, SRC_ASCI1

isr_frame:
        ld (entry_kind), a
        ld a, 0x7F
        inc a
        push af
        push bc
        push de
        push hl
        exx
        ex af, af'
        push af
        push bc
        push de
        push hl
        push ix
        push iy
        jp task_join

; C = function, E = argument. Called by a task.
syscall:
        di
        out (PORT_OFF), a
        push af
        ld (svc_slot), bc
        ld (svc_arg), de
        ld a, SRC_SYSCALL
        ld (entry_kind), a
        ld a, 0x7F
        inc a
        push af
        push bc
        push de
        push hl
        exx
        ex af, af'
        push af
        push bc
        push de
        push hl
        push ix
        push iy

task_join:
        ld a, (in_kernel)
        or a
        jp nz, kmode_entry

task_entry:
        ld a, (task_canary)
        cp CANARY_TASK
        jp nz, fail_canary_task
        ld hl, 0
        add hl, sp
        ld a, h
        cp 0xF0
        jp nc, fail_sp
        in0 a, (BBR)
        ld c, a
        ld a, i
        ld b, a
        ld a, (entry_kind)
        cp SRC_PRT
        jp nz, task_bbr_system

tick_clear:
        in0 a, (TCR)
        in0 a, (TMDR0L)

task_bbr_system:
        ; Scheduler BBR write 1 of 2. Map BANK_0. SP value stays in HL.
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP
        ld de, (pxCurrentTCB)
        ld a, l
        ld (de), a
        inc de
        ld a, h
        ld (de), a
        inc de
        ld a, c
        ld (de), a
        inc de
        ld a, b
        ld (de), a
        ld a, 1
tick_flag:
        ld (in_kernel), a
        ; Kernel stack and the flag are committed. The ASCI driver holds
        ; IFF clear from its status read through its data read, then
        ; enables. PRT's count update stays inside serve, still before
        ; this ei. Syscall has no device byte, so it enables on the way
        ; into dispatch.
        ld a, (entry_kind)
        cp SRC_SYSCALL
        jp z, entry_syscall
        ld c, a
        call serve
        ei
        jp nu_decision

; Kernel-mode. The image was pushed on the kernel stack. Do not write
; a TCB and do not write BBR.
kmode_entry:
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld a, (entry_kind)
        cp SRC_SYSCALL
        jp z, fail_svc
        ld hl, nest_depth
        inc (hl)
        ld a, (hl)
        cp NEST_LIMIT
        jp nc, fail_nest
        ld a, (entry_kind)
        ld c, a
        call serve
        ld hl, nest_depth
        dec (hl)
kmode_pop:
        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ex af, af'
        exx
        pop hl
        pop de
        pop bc
        pop af
        jp po, kmode_iff
        pop af
        out (PORT_HOLD), a
kmode_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        reti
kmode_iff:
        pop af
        reti

; C = source. Top half only. ASCI work is the shipped driver.
; PRT counts one nucleus tick. The hardware flag is cleared here
; when the entry did not already clear it on the task path.
serve:
        ld a, c
        cp SRC_ASCI0
        jp z, serve0
        cp SRC_ASCI1
        jp z, serve1
        cp SRC_PRT
        ret nz
        in0 a, (TCR)
        in0 a, (TMDR0L)
        ld hl, (prt_ticks)
        inc hl
        ld (prt_ticks), hl
        ret

serve0:
        call asm_asci0_interrupt
        ret

serve1:
        call asm_asci1_interrupt
        ret

entry_syscall:
        ei
svc_dispatch:
        ld a, (svc_slot)
        cp FN_ACCEPT
        jp z, sys_accept
        cp FN_DONE
        jp z, sys_done
        cp FN_CONST
        jp z, sys_const
        cp FN_CONIN
        jp z, sys_conin
        cp FN_CONOUT
        jp z, sys_conout
        cp FN_DISK
        jp z, sys_disk
        cp FN_YIELD
        jp z, sys_yield
        jp fail_svc

; Disk thread. A = 1 when a user is waiting. A = 0 when none is.
sys_accept:
        ld a, (disk_pending)
        or a
        jr z, accept_sleep
        xor a
        ld (disk_pending), a
        ld a, 1
        jp return_a

accept_sleep:
        call mark_blocked
        jp nu_decision

; The disk thread has already copied disk_ctx back. Wake the user.
sys_done:
        ld hl, (disk_waiter)
        ld a, h
        or l
        jp z, fail_svc
        xor a
        call set_result
        ld hl, (disk_waiter)
        call wake_ready
        ld hl, 0
        ld (disk_waiter), hl
        xor a
        jp return_a

; Bit 0 of A is what ckconsol tests. Empty yields and stays ready.
sys_const:
        ld a, (svc_port)
        or a
        jr nz, const_1
        ld a, (asci0RxCount)
        jr const_count
const_1:
        ld a, (asci1RxCount)
const_count:
        or a
        jr z, const_yield
        ld a, 0xFF
        jp return_a
const_yield:
        xor a
        jp return_switch

sys_conout:
        ld a, (svc_arg)
        ld l, a
        ld a, (svc_port)
        or a
        jr nz, conout_1
        call asm_asci0_putc
        xor a
        jp return_a
conout_1:
        ld a, (svc_arg)
        ld l, a
        call asm_asci1_putc
        xor a
        jp return_a

; A byte already in the ring is returned and the wake flag is cleared.
; The flag stays set after a drain, so a stale flag must not leave the
; task blocked with the waiter disarmed. A miss arms the waiter again.
sys_conin:
        ld a, (svc_port)
        ld (conin_port), a
conin_take:
        call port_getc
        jr nc, conin_empty
        call conin_disarm
        ld a, l
        jp return_a

conin_empty:
        call mark_blocked
        call conin_arm
        di
        call conin_pending
        jr z, conin_sleep
        call conin_disarm
        call unmark_ready
        jr conin_take
conin_sleep:
        ; mark, arm, and the pending recheck already ran under DI.
        ; Nothing here publishes a sleeper the model has to see first.
        ; The jp is the transfer into the decision, which drains a byte
        ; that arrives after this enable.
        ei
        jp nu_decision

port_getc:
        ld a, (conin_port)
        or a
        jp z, asm_asci0_getc
        jp asm_asci1_getc

conin_arm:
        ld hl, (pxCurrentTCB)
        ld a, (svc_port)
        or a
        jr nz, conin_arm1
        ld (wait_tcb0), hl
        ld a, 1
        ld (wait0), a
        ret
conin_arm1:
        ld (wait_tcb1), hl
        ld a, 1
        ld (wait1), a
        ret

conin_disarm:
        ld a, (svc_port)
        or a
        jr nz, conin_dis1
        xor a
        ld (wait0), a
        ld (asci0_rx_wake), a
        ret
conin_dis1:
        xor a
        ld (wait1), a
        ld (asci1_rx_wake), a
        ret

; Z when this port has no wake flag.
conin_pending:
        ld a, (svc_port)
        or a
        jr nz, conin_pend1
        ld a, (asci0_rx_wake)
        or a
        ret
conin_pend1:
        ld a, (asci1_rx_wake)
        or a
        ret

; One user at a time. A blocked disk thread is woken with A = 1.
; A running disk thread sees disk_pending at its next accept.
sys_disk:
        ld hl, (pxCurrentTCB)
        ld (disk_waiter), hl
        ld hl, TCB_DISK
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        cp STATE_BLOCKED
        jr nz, disk_defer
        xor a
        ld (disk_pending), a
        ld hl, TCB_DISK
        ld a, 1
        call set_result
        ld hl, TCB_DISK
        call wake_ready
        jr disk_block
disk_defer:
        ld a, 1
        ld (disk_pending), a
disk_block:
        call mark_blocked
        jp nu_decision

sys_yield:
        xor a
        jp return_switch

; A = result. Resume this task. The frame's PC is the caller.
return_a:
        ld hl, (pxCurrentTCB)
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        jp task_resume

; A = result. The task stays ready and the decision picks another.
return_switch:
        ld hl, (pxCurrentTCB)
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        jp nu_decision

mark_blocked:
        call load_current
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_BLOCKED
        pop hl
        call list_remove
        ret

unmark_ready:
        call load_current
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_READY
        pop de
        call insert_end
        ret

; HL = TCB, A = result byte. Sets SVC so the next resume returns it.
set_result:
        push hl
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        pop hl
        ret

; HL = TCB. State becomes ready and the item joins that priority.
wake_ready:
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_READY
        pop hl
        push hl
        ld de, TCB_PRIO
        add hl, de
        ld a, (hl)
        call list_for_prio
        pop hl
        push hl
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        pop de
        jp insert_end

; HL = TCB, IX = list item, IY = ready list. Bank is BANK_0.
load_current:
        ld hl, (pxCurrentTCB)
        push hl
        ld de, TCB_PRIO
        add hl, de
        ld a, (hl)
        call list_for_prio
        pop hl
        push hl
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        pop hl
        ret

; A = priority. IY = that ready list. Saves HL, DE, BC.
list_for_prio:
        push hl
        push de
        push bc
        ld b, a
        ld iy, READY0
        ld a, b
        or a
        jr z, lfp_done
lfp_step:
        push iy
        pop hl
        ld de, LIST_SIZE
        add hl, de
        push hl
        pop iy
        djnz lfp_step
lfp_done:
        pop bc
        pop de
        pop hl
        ret

; Highest ready list, then the next owner.
; A blocked CONIN is resumed when its port's wake flag is set.
wake_consoles:
        ld a, (wait0)
        or a
        jr z, wake_try1
        ld a, (asci0_rx_wake)
        or a
        jr z, wake_try1
        xor a
        ld (conin_port), a
        call port_getc
        jr c, wake0_have
        xor a
        ld (asci0_rx_wake), a
        jr wake_try1
wake0_have:
        ld b, l
        xor a
        ld (asci0_rx_wake), a
        ld (wait0), a
        ld a, b
        ld hl, (wait_tcb0)
        call set_result
        ld hl, (wait_tcb0)
        call wake_ready
wake_try1:
        ld a, (wait1)
        or a
        ret z
        ld a, (asci1_rx_wake)
        or a
        ret z
        ld a, 1
        ld (conin_port), a
        call port_getc
        jr c, wake1_have
        xor a
        ld (asci1_rx_wake), a
        ret
wake1_have:
        xor a
        ld (asci1_rx_wake), a
        ld (wait1), a
        ld a, l
        ld hl, (wait_tcb1)
        call set_result
        ld hl, (wait_tcb1)
        jp wake_ready

nu_decision:
        call wake_consoles
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld b, READY_LISTS - 1
        ld iy, READY_TOP
dec_walk:
        ld a, (iy+LIST_COUNT)
        or (iy+LIST_COUNT+1)
        jr nz, dec_pick
dec_lower:
        ld a, b
        or a
        jp z, fail_empty
        dec b
        push iy
        pop hl
        ld de, LIST_SIZE
        or a
        sbc hl, de
        push hl
        pop iy
        jr dec_walk
dec_pick:
        call select_next
        ld (pxCurrentTCB), hl
        push hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        pop hl
        or a
        jp nz, fail_spin
        jp task_resume

; IX = item. Unlink it. The end marker stays a list of one when the
; last task blocks.
list_remove:
        ld e, (ix+ITEM_NEXT)
        ld d, (ix+ITEM_NEXT+1)
        ld c, (ix+ITEM_PREV)
        ld b, (ix+ITEM_PREV+1)
        ld l, (ix+ITEM_LIST)
        ld h, (ix+ITEM_LIST+1)
        push hl
        pop iy
        ld hl, ITEM_NEXT
        add hl, bc
        ld (hl), e
        inc hl
        ld (hl), d
        ld hl, ITEM_PREV
        add hl, de
        ld (hl), c
        inc hl
        ld (hl), b
        push ix
        pop hl
        ld a, (iy+LIST_INDEX)
        cp l
        jr nz, rm_count
        ld a, (iy+LIST_INDEX+1)
        cp h
        jr nz, rm_count
        ld (iy+LIST_INDEX), c
        ld (iy+LIST_INDEX+1), b
rm_count:
        ld a, (iy+LIST_COUNT)
        sub 1
        ld (iy+LIST_COUNT), a
        jr nc, rm_clear
        ld a, (iy+LIST_COUNT+1)
        dec a
        ld (iy+LIST_COUNT+1), a
rm_clear:
        xor a
        ld (ix+ITEM_LIST), a
        ld (ix+ITEM_LIST+1), a
        ret

; IY = list. Returns the next owner in HL.
select_next:
        ld l, (iy+LIST_INDEX)
        ld h, (iy+LIST_INDEX+1)
        inc hl
        inc hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        push iy
        pop hl
        ld bc, LIST_END
        add hl, bc
        ld a, l
        cp e
        jr nz, select_keep
        ld a, h
        cp d
        jr nz, select_keep
        ld e, (iy+LIST_END+ITEM_NEXT)
        ld d, (iy+LIST_END+ITEM_NEXT+1)
select_keep:
        ld (iy+LIST_INDEX), e
        ld (iy+LIST_INDEX+1), d
        ld hl, ITEM_OWNER
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        ret

; Pop the image, load the task, clear in_kernel, enable, return.
; A pending syscall patches A and uses RET. An interrupt uses RETI.
task_resume:
        di
        out (PORT_OFF), a
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld hl, (pxCurrentTCB)
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld c, (hl)
        inc hl
        ld b, (hl)
        push de
        push bc
        ld de, TCB_SVC - TCB_I
        add hl, de
        ld a, (hl)
        ld (resume_ret), a
        ld (hl), 0
        inc hl
        ld a, (hl)
        ld (resume_a), a
        ld (hl), 0
        pop bc
        pop hl
        ld a, h
        cp 0xF0
        jp nc, fail_sp

task_bbr_task:
        ; Scheduler BBR write 2 of 2. Map the task. SP stays in HL.
        ld a, c
        out0 (BBR), a
        ld sp, hl
        ld a, (resume_ret)
        or a
        jr z, resume_no_patch
        ld hl, FRAME_A
        add hl, sp
        ld a, (resume_a)
        ld (hl), a
resume_no_patch:
        ld a, b
        ld i, a
        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ex af, af'
        exx
        pop hl
        pop de
        pop bc
        pop af
        jp po, task_iff0
        ; Still DI. Clear the kernel flag before the user AF is live,
        ; so the result byte survives ei / ret.
        xor a
        ld (in_kernel), a
        pop af
        out (PORT_HOLD), a
        push af
        ld a, (resume_ret)
        or a
        jr z, resume_iret
        pop af
task_resume_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        ret
resume_iret:
        pop af
resume_iret_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        reti
task_iff0:
        xor a
        ld (in_kernel), a
        pop af
        push af
        ld a, (resume_ret)
        or a
        jr z, task_iff0_iret
        pop af
        ret
task_iff0_iret:
        pop af
        reti

; Empty ring. IX = list. Init only.
list_init:
        xor a
        ld (ix+LIST_COUNT), a
        ld (ix+LIST_COUNT+1), a
        ld (ix+LIST_END), 0xFF
        ld (ix+LIST_END+1), 0xFF
        push ix
        pop hl
        ld de, LIST_END
        add hl, de
        ld (ix+LIST_INDEX), l
        ld (ix+LIST_INDEX+1), h
        ld (ix+LIST_END+ITEM_NEXT), l
        ld (ix+LIST_END+ITEM_NEXT+1), h
        ld (ix+LIST_END+ITEM_PREV), l
        ld (ix+LIST_END+ITEM_PREV+1), h
        ret

; vListInsertEnd. IY = list, IX = item, DE = owner.
insert_end:
        ld (ix+ITEM_OWNER), e
        ld (ix+ITEM_OWNER+1), d
        push iy
        pop hl
        ld (ix+ITEM_LIST), l
        ld (ix+ITEM_LIST+1), h
        ld l, (iy+LIST_INDEX)
        ld h, (iy+LIST_INDEX+1)
        ld (ix+ITEM_NEXT), l
        ld (ix+ITEM_NEXT+1), h
        ld a, l
        add a, ITEM_PREV
        ld c, a
        ld a, h
        adc a, 0
        ld b, a
        ld a, (bc)
        ld (ix+ITEM_PREV), a
        inc bc
        ld a, (bc)
        ld (ix+ITEM_PREV+1), a
        dec bc
        ld l, (ix+ITEM_PREV)
        ld h, (ix+ITEM_PREV+1)
        inc hl
        inc hl
        push ix
        pop de
        ld (hl), e
        inc hl
        ld (hl), d
        ld a, e
        ld (bc), a
        inc bc
        ld a, d
        ld (bc), a
        inc (iy+LIST_COUNT)
        ret nz
        inc (iy+LIST_COUNT+1)
        ret

spur_isr:
        push af
        ld hl, spur_hits
        inc (hl)
        pop af
        out (PORT_HOLD), a
        ; Flag-plus-stack before enable (N1).
        ei
        reti

; A = slot index. HL = slot address.
slot_addr:
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, q_slots
        add hl, de
        ret

enqueue_submit:
        ld a, (q_tail)
        call slot_addr
        ld a, (svc_arg)
        ld (hl), a
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld de, submit_name
        ex de, hl
        ld bc, 11
        ldir
        ld a, (q_tail)
        inc a
        and 1
        ld (q_tail), a
        ld hl, q_count
        inc (hl)
        ret

dequeue_cur:
        ld a, (q_head)
        call slot_addr
        ld a, (hl)
        ld (cur_kind), a
        inc hl
        ld a, (hl)
        ld (cur_res), a
        inc hl
        ld de, cur_name
        ld bc, 11
        ldir
        ld a, (q_head)
        inc a
        and 1
        ld (q_head), a
        ld hl, q_count
        dec (hl)
        ret

nu_fail:
        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_fail
        call puts
        ld a, e
        call putc
        ld a, 10
        call putc
        ld a, 1
        out (PORT_STOP), a
        jp proof_done

fail_canary_task:
        ld e, 'C'
        jp nu_fail
fail_canary_kernel:
        ld e, 'K'
        jp nu_fail
fail_sp:
        ld e, 'S'
        jp nu_fail
fail_nest:
        ld e, 'N'
        jp nu_fail
fail_svc:
        ld e, 'V'
        jp nu_fail
fail_queue:
        ld e, 'Q'
        jp nu_fail
fail_empty:
        ld e, 'E'
        jp nu_fail
fail_spin:
        ld e, 'P'
        jp nu_fail

entry_code_end:

pxCurrentTCB:   defw 0
in_kernel:      defb 0
nest_depth:     defb 0
entry_kind:     defb 0
task_canary:    defb CANARY_TASK
resume_ret:     defb 0
resume_a:       defb 0
spur_hits:      defb 0
asci0_rx_wake:  defb 0
asci1_rx_wake:  defb 0
svc_slot:       defb 0
svc_port:       defb 0
svc_arg:        defb 0
                defb 0

prt_ticks:      defw 0
wait_base:      defw 0
wait_deadline:  defw 0
wait_delta:     defw 0
sd_stat:        defb 0
write_hits:     defb 0
vol_type:       defb 0
mount_rc:       defb 0
file_n:         defb 0
file_buf:       defs FILE_BYTES, 0

q_count:        defb 0
q_head:         defb 0
q_tail:         defb 0
submit_name:    defs 11, 0
cur_kind:       defb 0
cur_res:        defb 0
cur_name:       defs 11, 0
q_slots:        defs Q_SLOTS * Q_STRIDE, 0

disk_waiter:    defw 0
disk_pending:   defb 0
wait0:          defb 0
wait1:          defb 0
wait_tcb0:      defw 0
wait_tcb1:      defw 0
conin_port:     defb 0
