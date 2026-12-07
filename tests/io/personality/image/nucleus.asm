; tests/io/personality/image/nucleus.asm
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
; Frozen proof fixture for io-personality.
; Stage nucleus under proof. Assembled with proof.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Increment 7 nucleus. Common syscall entry, block and wake, PRT0
; and ASCI dispatch. The ASCI top half is the shipped driver: this file
; calls it and does not reimplement the ring. B in the syscall is the
; console port: 0 is ASCI0, 1 is ASCI1. Only port 0 blocks in CONIN.
;
; Register image, FreeRTOS Z180 order, as in increment 5. Hardware or
; the CALL has already pushed PC. The stub pushes AF, then a synthesized
; IFF word (ld a,0x7F / inc a sets overflow, which the restore reads
; as interrupts enabled).
;
; Two scheduler writes of BBR, and no others in this file:
;   task_bbr_system  maps BANK_0. The next instruction loads the kernel SP.
;   task_bbr_task    maps the task. The next instruction is ld sp, hl.
; Kernel-mode has neither write. The ISR sets asci0_rx_wake or
; asci1_rx_wake and does not touch a TCB. The block path marks the
; task blocked, then reads asci0_rx_wake again before any switch.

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

; C = function, E = CONOUT byte. Called by a user-bank task.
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
        ld a, (wboot_arm)
        or a
        jp nz, fail_wgap
        call task_canary_check
        ld hl, 0
        add hl, sp
        ld (sp_saved), hl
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
        ; Kernel stack and the flag are committed. PRT was cleared in
        ; tick_clear. A strike from here takes kernel mode on this stack.
        ; ei is ahead of the taken jump, so PRT and syscall land enabled.
        ; The device path falls through enabled. The driver holds IFF
        ; clear only from its status read through its data read.
        ld a, (entry_kind)
        cp SRC_PRT
        ei
        jp z, decision
        cp SRC_SYSCALL
        jp z, svc_dispatch
        ld c, a
        call serve
        ei
; Highest ready list, then the next owner. A yielded CONST skips itself
; once so an empty poll returns to the other task. A woken CONIN is
; preferred so the flag, not the next tick, releases it.
decision:
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        call wake_if_flag
        ld b, READY_LISTS - 1
        ld iy, READY_TOP
        ld a, (prefer_on)
        or a
        jr z, dec_walk
        xor a
        ld (prefer_on), a
        ld hl, (prefer_tcb)
        push hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        pop hl
        or a
        jr z, dec_consider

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
        push bc
        call select_next
        pop bc
dec_consider:
        ld a, (yield_skip)
        or a
        jr z, dec_take
        ld de, (pxCurrentTCB)
        ld a, l
        cp e
        jr nz, dec_yielded
        ld a, h
        cp d
        jr nz, dec_yielded
        ld a, (iy+LIST_COUNT)
        cp 2
        jr c, dec_lower
        push bc
        call select_next
        pop bc
dec_yielded:
        ld a, (yield_skip)
        or a
        jr z, dec_take
        xor a
        ld (yield_skip), a
        ld de, yield_to_other
        ld a, (de)
        inc a
        ld (de), a
        jr nz, dec_take
        inc de
        ld a, (de)
        inc a
        ld (de), a
dec_take:
        ld (pxCurrentTCB), hl
        push hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        pop hl
        or a
        jp nz, fail_spin
        ld de, TCB_IDLE
        ld a, l
        cp e
        jr nz, dec_resume
        ld a, h
        cp d
        jr nz, dec_resume
        push hl
        ld hl, idle_runs
        call inc16
        pop hl
dec_resume:
        jp task_resume

; HL = canary under this task's stack. User stacks top out at ccp.
; Idle's stack top is IDLE_STACK_TOP. The task bank is mapped.
task_canary_addr:
        ld hl, (pxCurrentTCB)
        ld de, TCB_IDLE
        or a
        sbc hl, de
        ld hl, ccp - STACK_BYTES - 1
        ret nz
        ld hl, IDLE_STACK_TOP - STACK_BYTES - 1
        ret

; See drives-consoles task_canary_check. The probe sets canary_expect.
task_canary_check:
        call task_canary_addr
        ld a, (hl)
        cp CANARY_TASK
        ret z
        ld a, (canary_expect)
        or a
        jp z, fail_canary_task
        xor a
        ld (canary_expect), a
        ld a, CANARY_TASK
        ld (hl), a
        ld a, 1
        ld (ovf_ok), a
        ret

; Kernel-mode. The image was pushed on the kernel stack. Do not write
; a TCB and do not write BBR. A byte that lands here is the block window.
kmode_entry:
        ld a, (wboot_arm)
        or a
        jr z, kmode_no_wboot
        xor a
        ld (wboot_arm), a
        ld hl, wboot_hits
        inc (hl)
kmode_no_wboot:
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
        ; The byte arrived on the kernel stack. The syscall still in
        ; progress must enter the decision instead of returning to itself.
        ; Its user gap is shorter than the ticks poll, so this is the
        ; release path for a blocked CONIN.
        ld a, (asci0_rx_wake)
        or a
        jr z, kmode_served
        ld (need_resched), a
kmode_served:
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
        ret

serve0:
        call asm_asci0_interrupt
        ret

serve1:
        call asm_asci1_interrupt
        ret

svc_dispatch:
        ld a, (svc_slot)
        cp FN_CONST
        jp z, sys_const
        cp FN_CONIN
        jp z, sys_conin
        cp FN_CONOUT
        jp z, sys_conout
        jp fail_svc

; L is the byte. The shipped putc is one port per entry.
; Retry while the TX ring is full. putc returns L = 1 and arms TIE.
sys_conout:
        ld a, (svc_port)
        or a
        jr nz, conout_1

conout_0:
        ld a, (svc_arg)
        ld l, a
        call asm_asci0_putc
        ld a, l
        or a
        jr z, conout_ok
        ei
        jp conout_0

conout_1:
        ld a, (svc_arg)
        ld l, a
        call asm_asci1_putc
        ld a, l
        or a
        jr z, conout_ok
        ei
        jp conout_1

conout_ok:
        xor a
        jp return_a

; Bit 0 of A is what ckconsol tests. Empty is 0, ready is FFh.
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
        ld hl, yield_count
        call inc16
        ld a, 1
        ld (yield_skip), a
        xor a
        jp return_switch

; Blocking console read. Empty ring: leave the ready list, let a byte
; arrive, then read asci0_rx_wake before deciding to switch.
port_getc:
        ld a, (conin_port)
        or a
        jp z, asm_asci0_getc
        jp asm_asci1_getc

sys_conin:
        ; This increment wakes ASCI0 only. Port 1 would block forever.
        ; drives-consoles has the per-port waiters.
        ld a, (svc_port)
        or a
        jr z, conin_asc0
        ld a, 0x1A
        jp return_a

conin_asc0:
        xor a
        ld (conin_port), a
        call port_getc
        jr nc, conin_empty
        ld a, l
        jp return_a

conin_empty:
        call mark_blocked
        xor a
        ld (win_armed), a
        ld hl, (wake_left)
        ld a, h
        or l
        jr z, conin_nops
        ld a, 1
        ld (win_armed), a
        out (PORT_WIN), a
conin_nops:
        ; ticks asks the model every -int period (128 T), not each
        ; instruction. The wait is longer than that period, so the
        ; planted byte is taken before the recheck DI.
        ld b, 32
conin_spin:
        nop
        djnz conin_spin
        di
        ld a, (asci0_rx_wake)
        or a
        jr z, conin_sleep
        call unmark_ready
        xor a
        ld (asci0_rx_wake), a
        call port_getc
        jr c, conin_stay
        ld a, (asci0_rx_wake)
        or a
        jr z, conin_remark
        xor a
        ld (asci0_rx_wake), a
        call port_getc
        jr nc, conin_remark

conin_stay:
        push hl
        ld a, (win_armed)
        or a
        jr z, conin_have
        call prove_sp
        ld hl, (wake_left)
        dec hl
        ld (wake_left), hl
        ld hl, wake_got
        call inc16
conin_have:
        pop hl
        ld a, l
        jp return_a

conin_remark:
        call mark_blocked
conin_sleep:
        ld a, 1
        ld (sleeping), a
        ld hl, (a_loops)
        ld (a_snap), hl
        ld hl, (b_loops)
        ld (b_snap), hl
        ld hl, (idle_runs)
        ld (idle_snap), hl
        out (PORT_ASLEEP), a
        ; The sleeper is published before EI. z88dk-ticks samples the
        ; instruction after EI, so an out in that slot can be interrupted
        ; before it retires and the model can inject the wake first.
        ; decision calls the wake path, so a byte that arrives after EI
        ; is still taken. The jp is the transfer to that decision.
        ei
        jp decision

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
        jp decision

mark_blocked:
        call load_current
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_BLOCKED
        pop hl
        ld (conin_waiter), hl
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

; HL = TCB, IX = list item, IY = ready list. Bank is BANK_0.
load_current:
        ld hl, (pxCurrentTCB)
        push hl
        ld de, TCB_PRIO
        add hl, de
        ld a, (hl)
        pop hl
        ld iy, READY0
        or a
        jr z, load_item
        ld iy, READY1
load_item:
        push hl
        ld de, TCB_ITEM
        add hl, de
        push hl
        pop ix
        pop hl
        ret

; The saved task SP must still be the one syscall stored. Kernel-mode
; entry is what keeps the ISR from replacing it.
prove_sp:
        push hl
        push de
        push af
        ld hl, (pxCurrentTCB)
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld hl, (sp_saved)
        ld a, l
        cp e
        jp nz, fail_sp
        ld a, h
        cp d
        jp nz, fail_sp
        pop af
        pop de
        pop hl
        ret

; If the flag is set and the waiter is blocked, the byte is already in
; the ring. Take it, put the waiter back, and prefer it for this decision.
wake_if_flag:
        ld a, (asci0_rx_wake)
        or a
        ret z
        ld hl, (conin_waiter)
        ld a, h
        or l
        ret z
        push hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        cp STATE_BLOCKED
        pop hl
        ret nz
        push hl
        call asm_asci0_getc
        jr nc, wake_none
        ld b, l
        pop hl
        ld a, b
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        dec hl
        ld (hl), STATE_READY
        ld a, (asci0RxCount)
        or a
        jr nz, wake_flag_live
        xor a
        ld (asci0_rx_wake), a
wake_flag_live:
        ld a, (sleeping)
        or a
        jr z, wake_insert
        xor a
        ld (sleeping), a
        ld a, 1
        ld (pending_awake), a
wake_insert:
        ld hl, (conin_waiter)
        ld (prefer_tcb), hl
        ld a, 1
        ld (prefer_on), a
        push hl
        pop de
        ld iy, READY1
        push hl
        ld bc, TCB_ITEM
        add hl, bc
        push hl
        pop ix
        pop hl
        call insert_end
        ret

; Flag set, ring empty. Drop the flag and leave the waiter blocked.
wake_none:
        pop hl
        xor a
        ld (asci0_rx_wake), a
        ret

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
        ld a, (need_resched)
        or a
        jr z, resume_body
        xor a
        ld (need_resched), a
        jp decision

resume_body:
        out (PORT_OFF), a
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        xor a
        ld (do_awake), a
        ld a, (pending_awake)
        or a
        call nz, note_awake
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
        ld a, (do_awake)
        or a
        jr z, resume_user
        out (PORT_AWAKE), a
resume_user:
        xor a
        ld (in_kernel), a
        pop af
        out (PORT_HOLD), a
        push af
        ld a, (resume_ret)
        or a
        jr z, resume_iret
        pop af
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
task_resume_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        ret

resume_iret:
        pop af
        push af
        ld a, 0xE0
        out0 (IL), a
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
        ld a, 0xE0
        out0 (IL), a
        pop af
        push af
        ld a, (resume_ret)
        or a
        jr z, task_iff0_iret
        pop af
        ret

task_iff0_iret:
        pop af
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
        reti

; The blocked task did not run again. A byte that arrives in the same
; decision that blocked it is a wake, not a spin: the other task may
; not have executed yet. pending_awake is consumed only for the waiter.
note_awake:
        ld hl, (pxCurrentTCB)
        ld de, (conin_waiter)
        ld a, l
        cp e
        ret nz
        ld a, h
        cp d
        ret nz
        xor a
        ld (pending_awake), a
        ld a, 1
        ld (do_awake), a
        ld hl, (a_loops)
        ld de, (a_snap)
        or a
        sbc hl, de
        ld a, h
        or l
        jp nz, fail_spin
        ld hl, slept_n
        jp inc16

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

; HL = word. Preserves HL.
inc16:
        inc (hl)
        ret nz
        inc hl
        inc (hl)
        dec hl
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

entry_code_end:

pxCurrentTCB:   defw 0
in_kernel:      defb 0
nest_depth:     defb 0
entry_kind:     defb 0
asci0_rx_wake:  defb 0
asci1_rx_wake:  defb 0
yield_skip:     defb 0
yield_count:    defw 0
yield_to_other: defw 0
wake_left:      defw WAKE_N
wake_got:       defw 0
win_armed:      defb 0
sleeping:       defb 0
need_resched:   defb 0
pending_awake:  defb 0
do_awake:       defb 0
resume_ret:     defb 0
resume_a:       defb 0
conin_waiter:   defw 0
prefer_on:      defb 0
prefer_tcb:     defw 0
sp_saved:       defw 0
a_loops:        defw 0
b_loops:        defw 0
idle_runs:      defw 0
a_snap:         defw 0
b_snap:         defw 0
idle_snap:      defw 0
slept_n:        defw 0
echo_i:         defw 0
a_done:         defb 0
spur_hits:      defb 0
svc_slot:       defb 0
svc_port:       defb 0
svc_arg:        defb 0
                defb 0
conin_port:     defb 0
canary_expect:  defb 0
ovf_ok:         defb 0
trap_ok:        defb 0
nmi_hits:       defb 0
rst_hits:       defb 0
page_ok:        defb 0
