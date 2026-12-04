; src/kernel/nucleus.asm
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
; Shipped-system nucleus. PRT0 and ASCI dispatch, one kernel stack, and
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

; entry_start. Start of the nucleus code region. The map spans
; entry_start through entry_code_end; nothing jumps here.
entry_start:

; prt0_isr. PRT0 vector stub. Pushes AF, tags the source, and joins
; the shared frame. Call. Hardware interrupt, IFF clear. Return. Never
; returns; ends in task_join. Clobber. AF, then the frame path owns all.
prt0_isr:
        push af
        ld a, SRC_PRT
        jr isr_frame
; asci0_isr. ASCI0 vector stub. Same shape as prt0_isr for SRC_ASCI0.
; Call. Hardware interrupt, IFF clear. Return. Never returns.
asci0_isr:
        push af
        ld a, SRC_ASCI0
        jr isr_frame
; asci1_isr. ASCI1 vector stub. Same shape as prt0_isr for SRC_ASCI1.
; Call. Hardware interrupt, IFF clear. Return. Never returns.
asci1_isr:
        push af
        ld a, SRC_ASCI1

; isr_frame. Shared interrupt frame. Records entry_kind, pushes the
; FreeRTOS-order image with a synthesized IFF word, and joins task_join.
; Call. AF pushed, A holds the SRC_ tag. Return. Never returns.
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

; syscall. Task syscall gate. Saves B and E, builds the same image an
; interrupt pushes, and joins task_join. Call. C holds FN_, E the argument,
; B the port. Return. Never returns. Clobber. All, via the frame path.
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

; task_join. Task or kernel-mode split. Reads in_kernel and takes the
; task path (task_entry) or the kernel path (kmode_entry).
; Call. Full register image on the stack. Return. Never returns.
task_join:
        ld a, (in_kernel)
        or a
        jp nz, kmode_entry

; task_entry. Task-path entry. Checks the stack canary and the SP, saves
; SP/BBR/I into the TCB, maps BANK_0, and sets in_kernel.
; Call. Image on the task stack, BBR holds the task bank. Return. Never
; returns; falls into serve or entry_syscall. Clobber. AF, BC, DE, HL.
task_entry:
        call task_canary_check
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

; tick_clear. PRT acknowledge on the task path. Reads TCR then TMDR0L,
; the asm_system_tick clear pair. Call. PRT source pending. Return. Flag
; clear. Clobber. AF.
tick_clear:
        in0 a, (TCR)
        in0 a, (TMDR0L)

; task_bbr_system. Scheduler BBR write 1 of 2. Maps BANK_0 and loads the
; kernel SP; HL already holds the task SP for the TCB store.
; Call. HL holds the task SP, C holds BBR, DE holds pxCurrentTCB.
; Return. SP is STACK_TOP, in_kernel set. Clobber. AF, DE, HL.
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
; tick_flag. Commit point. Stores in_kernel and dispatches to serve or
; entry_syscall. The kernel stack and the flag are live before any enable.
tick_flag:
        ld (in_kernel), a
        ; Kernel stack and the flag are committed. The ASCI driver holds
        ; IFF clear from its status read through its data read, then
        ; enables. PRT's flag clear is the TCR/TMDR0L pair inside serve,
        ; still before this ei.
        ; Syscall has no device byte, so it enables on the way
        ; into dispatch.
        ld a, (entry_kind)
        cp SRC_SYSCALL
        jp z, entry_syscall
        ld c, a
        call serve
        ; A task may have rewritten IL. Own it again before enabling.
        ld a, 0xE0
        out0 (IL), a
        ei
        jp nu_decision

; Kernel-mode. The image was pushed on the kernel stack. Do not write
; a TCB and do not write BBR.
; kmode_entry. Kernel-mode entry. The image sits on the kernel stack; no
; TCB and no BBR is written. Counts nest_depth and serves the device.
; Call. Image on the kernel stack, in_kernel set. Return. Never returns;
; falls into kmode_pop. Clobber. AF, BC, DE, HL.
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
; kmode_pop. Kernel-mode unwind. Pops the image and restores the IFF the
; frame saved. Call. nest_depth counted down. Return. Falls into kmode_ei
; (IFF set) or kmode_iff (IFF clear). Clobber. AF, BC, DE, HL, IX, IY.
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
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
; kmode_ei. Kernel-mode enable. Flag-plus-stack before enable: the kernel
; stack is live and in_kernel is set. Return. reti to the kernel path.
kmode_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        reti
; kmode_iff. Kernel-mode IFF-clear return. The saved image had IFF clear.
; Return. reti with interrupts still clear.
kmode_iff:
        pop af
        reti

; serve. Interrupt top half. Runs the ASCI body or the PRT clear pair.
; Call. C holds the SRC_ tag, IFF clear. Return. Device served.
; Clobber. AF, plus the driver body on ASCI paths.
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

; serve0. ASCI0 top half. Runs the generated asm_asci0_interrupt body.
; Call. C holds SRC_ASCI0, IFF clear. Return. Byte stored, wake set.
; Clobber. Whatever the driver body touches (AF, BC, DE, HL).
serve0:
        call asm_asci0_interrupt
        ret

; serve1. ASCI1 top half. Runs the generated asm_asci1_interrupt body.
; Call. C holds SRC_ASCI1, IFF clear. Return. Byte stored, wake set.
serve1:
        call asm_asci1_interrupt
        ret

; entry_syscall. Syscall transfer. Restores IL, enables, and falls into
; svc_dispatch. Dispatch runs enabled. Call. in_kernel set, kernel stack
; live. Return. Never returns.
entry_syscall:
        ; Dispatch runs enabled. Restore IL before that, so a task
        ; write cannot retarget the tick that arrives during the call.
        ld a, 0xE0
        out0 (IL), a
        ei
; svc_dispatch. Syscall fan-out. Reads svc_slot and jumps to the sys_
; handler. Unknown functions stop in fail_svc. Call. Enabled, svc_slot
; holds the FN_ code. Return. Never returns. Clobber. AF.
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
        cp FN_PAUSE
        jp z, sys_pause
        cp FN_KILL
        jp z, sys_kill
        cp FN_COM
        jp z, sys_com
        jp fail_svc

; sys_accept. Disk-thread accept. Hands one queued caller to the disk
; thread, or blocks it until one arrives. Call. Enabled dispatch.
; Return. A = 1 with disk_waiter set, or never (blocked). Disk thread:
; A = 1 when a waiter was dequeued into disk_waiter, else never returns.
sys_accept:
        ld a, (q_count)
        or a
        jr z, accept_sleep
        call dequeue_waiter
        ld a, 1
        jp return_a

; accept_sleep. No queued caller. Blocks the disk thread until one arrives.
accept_sleep:
        call mark_blocked
        jp nu_decision

; sys_pause. Disk-thread pause. Returns at once when a second caller is
; queued; blocks while disk_waiter alone is in service, which it leaves.
; Call. Enabled dispatch. Return. A = 0, or never (blocked).
sys_pause:
        ld a, (q_count)
        or a
        jr nz, pause_ready
        call mark_blocked
        jp nu_decision
; pause_ready. A second caller is already queued. Returns ready at once.
pause_ready:
        xor a
        jp return_a

; sys_kill. Kill the caller. Counts a COM exit in com_mode, then blocks.
; A TRAP kill leaves the count alone so the COM launch can tell the two
; apart. Call. Enabled dispatch. Return. Never returns.
sys_kill:
        ; A dead bank must not keep write claims. Record its BBR for the
        ; disk thread, which releases them before its next request.
        ld hl, (pxCurrentTCB)
        inc hl
        inc hl
        ld a, (hl)
        di
        call reap_add
        ei
        ld a, (com_mode)
        or a
        jr z, kill_block
        ld hl, com_exits
        inc (hl)
        ld a, 1
        ld (com_dead), a
; kill_block. Common kill path. Blocks the caller after counting the exit.
kill_block:
        call mark_blocked
        jp nu_decision

; sys_com. Launch the two COM tasks. Spawns com_image into banks B and C
; and frames both at 0x0100. DMA runs enabled; the frame build runs under
; DI. Call. Enabled dispatch. Return. A = 0, or fail_svc on refusal.
sys_com:
        ld c, BBR_B
        ld hl, com_image
        ld de, com_end - com_image
        call spawn_image
        or a
        jp nz, fail_svc
        ld c, BBR_C
        ld hl, com_image
        ld de, com_end - com_image
        call spawn_image
        or a
        jp nz, fail_svc
        di
        ld hl, 0x0100
        ld (frame_pc), hl
        ld c, BBR_B
        ld hl, CCP_ORG
        ld de, TCB_B
        call build_frame
        xor a
        ld (TCB_B + TCB_SVC), a
        ld (TCB_B + TCB_RES), a
        ld a, STATE_READY
        ld (TCB_B + TCB_STATE), a
        ld iy, READY1
        ld ix, TCB_B_ITEM
        ld de, TCB_B
        call insert_end
        ld hl, 0x0100
        ld (frame_pc), hl
        ld c, BBR_C
        ld hl, CCP_ORG
        ld de, TCB_C
        call build_frame
        xor a
        ld (TCB_C + TCB_SVC), a
        ld (TCB_C + TCB_RES), a
        ld a, STATE_READY
        ld (TCB_C + TCB_STATE), a
        ld iy, READY1
        ld ix, TCB_C_ITEM
        ld de, TCB_C
        call insert_end
        xor a
        jp return_a

; sys_done. Disk completion. Wakes disk_waiter with result 0 and clears
; the waiter. The disk thread has already copied disk_ctx back.
; Call. Disk thread only. Return. A = 0. A missing waiter is fail_svc.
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

; sys_const. Console status. Returns 0xFF when the port ring is nonempty;
; empty yields and stays ready. Bit 0 is what ckconsol tests.
; Call. svc_port holds the port. Return. A = 0xFF or never (yielded).
sys_const:
        ld a, (svc_port)
        or a
        jr nz, const_1
        ld a, (asci0RxCount)
        jr const_count
; const_1. Port 1 count path. Loads asci1RxCount for the CONST test.
const_1:
        ld a, (asci1RxCount)
; const_count. CONST test. A nonzero ring returns 0xFF; empty yields.
const_count:
        or a
        jr z, const_yield
        ld a, 0xFF
        jp return_a
; const_yield. Empty-ring CONST. Returns 0 and reschedules, staying ready.
const_yield:
        xor a
        jp return_switch

; sys_conout. Console output. Queues via putc; when the Tx ring is full
; blocks on the Tx waiter instead of spinning. The Tx ISR (top half)
; drains one byte per TIE+TDRE in serve; the decision wakes the waiter
; when space appears, queues the pending byte, and returns success.
; Boot stays polled: smoke, loader, install, and the host-port putc use
; direct TDR writes with no TIE and no ISR, because the rings, TCBs,
; vectors, and in_kernel are not up yet (enabling TIE there hung the
; smoke test: the ISR read an uninitialised TxCount/TxIn and wrote TDR
; while TDRE was clear). Handover is after proof_main sets in_kernel,
; kernel SP, rings, IL/IM2, and PRT: tasks use this path, which arms TIE
; only when queuing, and the ISR owns the drain. Call. svc_port holds
; the port, svc_arg the byte. Return. A = 0. Blocked tasks resume via
; wake_tx.
sys_conout:
        ld a, (svc_port)
        or a
        jr nz, conout_1
; conout_0. Port 0 queue try. Queues the byte or blocks on Tx0 full.
conout_0:
        ld a, (svc_arg)
        ld l, a
        call asm_asci0_putc
        ld a, l
        or a
        jr z, conout_ok
        jr conout_full
; conout_1. Port 1 queue try. Same shape as port 0 on ASCI1.
conout_1:
        ld a, (svc_arg)
        ld l, a
        call asm_asci1_putc
        ld a, l
        or a
        jr z, conout_ok
; conout_full. Tx full. Blocks with the pending byte; wake_tx queues it
; when space appears. Level-triggered (TxCount), so no DI recheck: the
; next decision wakes even if space freed in the window. No polling spin.
conout_full:
        call mark_blocked
        ld a, (svc_port)
        or a
        jr nz, conf_1
        ld hl, (pxCurrentTCB)
        ld (wait_tcb_tx0), hl
        ld a, (svc_arg)
        ld (tx_pend0), a
        ld hl, wait_tx0
        inc (hl)
        jp nu_decision
conf_1:
        ld hl, (pxCurrentTCB)
        ld (wait_tcb_tx1), hl
        ld a, (svc_arg)
        ld (tx_pend1), a
        ld hl, wait_tx1
        inc (hl)
        jp nu_decision
; conout_ok. CONOUT done. Returns result 0 to the caller.
conout_ok:
        xor a
        jp return_a

; sys_conin. Console input. Returns a waiting byte at once; otherwise
; blocks, arms the port waiter, and rechecks under DI so a byte arriving
; in the window is taken instead of slept through. A stale wake flag never
; leaves the task blocked with the waiter disarmed.
; Call. svc_port holds the port. Return. A holds the byte, or never.
sys_conin:
        ld a, (svc_port)
        ld (conin_port), a
; conin_take. Fast take. Returns a waiting byte without blocking.
conin_take:
        call port_getc
        jr nc, conin_empty
        call conin_disarm
        ld a, l
        jp return_a

; conin_empty. Slow block. Blocks, arms, and rechecks under DI so a byte
; arriving in the window is taken instead of slept through.
conin_empty:
        call mark_blocked
        call conin_arm
        di
        call conin_pending
        jr z, conin_sleep
        call conin_disarm
        call unmark_ready
        jr conin_take
; conin_sleep. Sleep transfer. Enables and jumps to nu_decision; the
; decision drains a byte that arrived after the enable.
conin_sleep:
        ; mark, arm, and the pending recheck already ran under DI.
        ; Nothing here publishes a sleeper the model has to see first.
        ; The jp is the transfer into the decision, which drains a byte
        ; that arrives after this enable.
        ld a, 0xE0
        out0 (IL), a
        ei
        jp nu_decision

; port_getc. Read one ring byte. Jumps to the getc of conin_port.
; Call. conin_port holds 0 or 1. Return. Carry set and L holds the byte,
; or carry clear on an empty ring. Clobber. AF, HL.
port_getc:
        ld a, (conin_port)
        or a
        jp z, asm_asci0_getc
        jp asm_asci1_getc

; conin_arm. Arm this port's console waiter. Stores pxCurrentTCB in
; wait_tcbN and sets waitN. Call. svc_port holds the port. Return. Armed.
; Clobber. AF, HL.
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

; conin_disarm. Disarm this port's console waiter. Clears waitN and the
; driver's rx_wake flag. Return. Disarmed. Clobber. AF.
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

; conin_pending. Wake-flag test. Reads this port's rx_wake flag.
; Call. svc_port holds the port, IFF clear. Return. Z when no wake is
; pending. Clobber. AF.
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

; sys_disk. Disk request. Queues the caller without overwriting disk_waiter;
; the disk thread dequeues one TCB per accept and a blocked disk thread is
; woken with A = 1. pair_seen records overlap with an in-service request.
; A full queue is fail_queue. Call. Enabled dispatch. Return. Never.
sys_disk:
        ld hl, (disk_waiter)
        ld a, h
        or l
        jr nz, disk_mark_pair
        ld a, (q_count)
        or a
        jr z, disk_enq
; disk_mark_pair. A request is already in service or queued. Records
; pair_seen and queues behind it.
disk_mark_pair:
        ld a, 1
        ld (pair_seen), a
; disk_enq. Queue this disk caller. Refuses when Q_SLOTS are full.
disk_enq:
        ld a, (q_count)
        cp Q_SLOTS
        jp nc, fail_queue
        call enqueue_waiter
        ld hl, TCB_DISK
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        cp STATE_BLOCKED
        jr nz, disk_block
        ; Accept sleeps with disk_waiter clear, so the queued caller
        ; becomes the in-service waiter here. Pause sleeps with
        ; disk_waiter already set; leave that waiter in service and
        ; leave the new caller queued.
        ld hl, (disk_waiter)
        ld a, h
        or l
        call z, dequeue_waiter
        ld hl, TCB_DISK
        ld a, 1
        call set_result
        ld hl, TCB_DISK
        call wake_ready
; disk_block. Sleep on the disk. Blocks the caller until FN_DONE.
disk_block:
        call mark_blocked
        jp nu_decision

; sys_yield. Cooperative yield. Returns result 0 and reschedules.
; Call. Enabled dispatch. Return. Never returns; ends in return_switch.
sys_yield:
        xor a
        jp return_switch

; return_a. Resume the current thread with a result byte. Stores A in the
; TCB and resumes; the stacked PC is the caller. Call. A holds the result.
; Return. Never returns; ends in task_resume.
return_a:
        ld hl, (pxCurrentTCB)
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        jp task_resume

; return_switch. Reschedule with a result byte. Stores A in the TCB, leaves
; the thread ready, and runs the decision. Call. A holds the result.
; Return. Never returns; ends in nu_decision.
return_switch:
        ld hl, (pxCurrentTCB)
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        jp nu_decision

; mark_blocked. Block the current thread. Sets STATE_BLOCKED and unlinks
; its ready-list item. Call. pxCurrentTCB holds the thread, BANK_0 mapped.
; Return. Thread unlinked. Clobber. AF, BC, DE, HL, IX, IY.
mark_blocked:
        call load_current
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_BLOCKED
        pop hl
        call list_remove
        ret

; unmark_ready. Re-ready the current thread. Sets STATE_READY and inserts
; its item at the tail of its priority list. Return. Thread linked.
; Clobber. AF, BC, DE, HL, IX.
unmark_ready:
        call load_current
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_READY
        pop de
        call insert_end
        ret

; set_result. Stage a syscall result. Stores A and the SVC flag in the TCB
; so the next resume patches it into the stacked A.
; Call. HL holds the TCB, A the result byte. Return. Staged. Clobber. AF.
set_result:
        push hl
        ld de, TCB_RES
        add hl, de
        ld (hl), a
        dec hl
        ld (hl), 1
        pop hl
        ret

; wake_ready. Ready a thread. Sets STATE_READY and inserts its item at the
; tail of its priority list. Call. HL holds the TCB, BANK_0 mapped.
; Return. Thread linked. Clobber. AF, BC, DE, HL, IX, IY.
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

; load_current. Load the current thread's list context. Derives the ready
; list from the TCB priority and the item pointer from the TCB.
; Call. pxCurrentTCB holds the thread. Return. HL holds the TCB,
; IX its item, IY its list. Clobber. AF, BC, DE.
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

; list_for_prio. Priority to ready list. Maps a priority number to its list
; head. Call. A holds the priority. Return. IY holds the list. The caller
; registers HL, DE, BC are saved.
list_for_prio:
        push hl
        push de
        push bc
        ld b, a
        ld iy, READY0
        ld a, b
        or a
        jr z, lfp_done
; lfp_step. One list down. Advances IY by LIST_SIZE per priority step.
lfp_step:
        push iy
        pop hl
        ld de, LIST_SIZE
        add hl, de
        push hl
        pop iy
        djnz lfp_step
; lfp_done. List found. Restores the caller's registers and returns it.
lfp_done:
        pop bc
        pop de
        pop hl
        ret

; wake_consoles. Drain-before-decision. Takes waiting bytes for armed CONIN
; waiters and readies those threads; the highest ready list then wins.
; Call. Enabled, BANK_0 mapped. Return. Waiters updated. Clobber. AF, BC,
; DE, HL.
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
; wake0_have. Port 0 byte taken. Wakes wait_tcb0 with the byte.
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
; wake_try1. Port 1 wake check. Takes a waiting ASCI1 byte for a blocked
; CONIN, or returns with Z when none is waiting.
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
; wake1_have. Port 1 byte taken. Wakes wait_tcb1 with the byte.
wake1_have:
        xor a
        ld (asci1_rx_wake), a
        ld (wait1), a
        ld a, l
        ld hl, (wait_tcb1)
        call set_result
        ld hl, (wait_tcb1)
        jp wake_ready

; wake_tx. Tx-blocked wake. For each port with a waiter and space in
; the Tx ring, queues the pending byte via putc; on success clears the
; waiter, stores result 0, and readies the thread. The Tx ISR has
; already drained at least one byte (TIE+TDRE in serve), so space means
; the queue will accept. Call. Enabled, BANK_0 mapped. Return. Waiters
; updated. Clobber. AF, BC, DE, HL.
wake_tx:
        ld a, (wait_tx0)
        or a
        jr z, wake_tx1
        ld a, (asci0TxCount)
        cp __ASCI0_TX_SIZE-1
        jr nc, wake_tx1
        ld a, (tx_pend0)
        ld l, a
        call asm_asci0_putc
        ld a, l
        or a
        jr nz, wake_tx1
        xor a
        ld (wait_tx0), a
        ld hl, (wait_tcb_tx0)
        xor a
        call set_result
        call wake_ready
wake_tx1:
        ld a, (wait_tx1)
        or a
        ret z
        ld a, (asci1TxCount)
        cp __ASCI1_TX_SIZE-1
        ret nc
        ld a, (tx_pend1)
        ld l, a
        call asm_asci1_putc
        ld a, l
        or a
        ret nz
        xor a
        ld (wait_tx1), a
        ld hl, (wait_tcb_tx1)
        xor a
        call set_result
        jp wake_ready

; nu_decision. Scheduler decision. Wakes consoles with bytes, wakes Tx
; waiters with space, checks the kernel canary, walks ready lists from
; READY_TOP down, and resumes the next owner. An empty machine stops in
; fail_empty.
; Call. Enabled, BANK_0 mapped, kernel stack live. Return. Never returns.
nu_decision:
        call wake_consoles
        call wake_tx
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld b, READY_LISTS - 1
        ld iy, READY_TOP
; dec_walk. Ready-list scan. Checks each list count from READY_TOP down.
dec_walk:
        ld a, (iy+LIST_COUNT)
        or (iy+LIST_COUNT+1)
        jr nz, dec_pick
; dec_lower. Next lower list. Steps IY down one LIST_SIZE.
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
; dec_pick. Owner taken. Selects the next TCB and resumes it, or stops
; in fail_spin when that TCB is blocked.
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

; list_remove. Unlink a ready-list item. Patches its neighbours, moves the
; round-robin index off it when it was indexed, and decrements the count.
; The end marker keeps an emptied list a list of one.
; Call. IX holds the item. Return. Unlinked. Clobber. AF, BC, DE, HL, IY.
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
; rm_count. Decrement the list count after an unlink.
rm_count:
        ld a, (iy+LIST_COUNT)
        sub 1
        ld (iy+LIST_COUNT), a
        jr nc, rm_clear
        ld a, (iy+LIST_COUNT+1)
        dec a
        ld (iy+LIST_COUNT+1), a
; rm_clear. Item detached. Clears its ITEM_LIST pointer.
rm_clear:
        xor a
        ld (ix+ITEM_LIST), a
        ld (ix+ITEM_LIST+1), a
        ret

; select_next. Next owner. Advances the round-robin index past the end
; marker when reached and returns the owning TCB.
; Call. IY holds the ready list. Return. HL holds the TCB. Clobber. AF,
; BC, DE, HL.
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
; select_keep. Index kept. Stores the next owner as the list index.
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

; task_resume. Resume the chosen thread. Loads SP/BBR/I from the TCB,
; patches a pending syscall result into the stacked A, clears in_kernel,
; restores IL, and enables: RET for a syscall return, RETI for interrupt.
; A pending syscall patches A and uses RET; an interrupt uses RETI.
; Call. pxCurrentTCB holds a ready TCB, nest_depth clear. Return. Never.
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
; resume_no_patch. No syscall result pending. Skips the stacked-A patch.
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
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
task_resume_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        ret
; resume_iret. Interrupt return. The stacked IFF was set; use reti.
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
; task_iff0. IFF-clear resume. The saved image had IFF clear: clear
; in_kernel and return with interrupts still clear.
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
; task_iff0_iret. IFF-clear interrupt return. reti with IFF clear.
task_iff0_iret:
        pop af
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
        reti

; list_init. Empty ready list. Zeroes the count and points the index and the
; end marker at each other. Call. IX holds the list. Return. Initialized.
; Clobber. AF, DE, HL.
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

; insert_end. Ready-list tail insert. Links the item before the end marker
; and counts it. Call. IY holds the list, IX the item, DE the owner.
; Return. Inserted. Clobber. AF, BC, DE, HL.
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

; spur_isr. Spurious vector stub. Counts the hit and returns. Call.
; Hardware interrupt on an unclaimed vector. Return. reti, IFF as saved.
; Clobber. AF, HL.
spur_isr:
        push af
        ld hl, spur_hits
        inc (hl)
        pop af
        out (PORT_HOLD), a
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
        ; Flag-plus-stack before enable (N1).
        ei
        reti

; task_canary_addr. Canary address. Computes the stack-guard byte below the
; current thread's stack; idle's stack sits 0x400 below the shared CCP_ORG.
; Call. Task bank mapped. Return. HL holds the canary address. Clobber. AF,
; DE, HL.
task_canary_addr:
        ld hl, (pxCurrentTCB)
        ld de, TCB_IDLE
        or a
        sbc hl, de
        ld hl, CCP_ORG - STACK_BYTES - 1
        ret nz
        ld hl, CCP_ORG - 0x400 - STACK_BYTES - 1
        ret

; Fail when the canary byte is not CANARY_TASK. A probe sets
; canary_expect, smashes the byte, and calls here; the byte is
; restored and ovf_ok is set instead of stopping the machine.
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
        ld (hl), CANARY_TASK
        ld a, 1
        ld (ovf_ok), a
        ret

; enqueue_waiter. Queue the current thread for disk. Appends pxCurrentTCB
; to q_waiters; Q_SLOTS is 2, so the index mask is 1.
; Call. BANK_0 mapped. Return. Queued. Clobber. AF, DE, HL.
enqueue_waiter:
        ld a, (q_tail)
        ld hl, q_waiters
        add a, a
        ld e, a
        ld d, 0
        add hl, de
        ld de, (pxCurrentTCB)
        ld (hl), e
        inc hl
        ld (hl), d
        ld a, (q_tail)
        inc a
        and 1
        ld (q_tail), a
        ld hl, q_count
        inc (hl)
        ret

; dequeue_waiter. Oldest queued caller becomes disk_waiter. Advances the
; head the same masked way. Call. Queue nonempty. Return. disk_waiter set.
; Clobber. AF, DE, HL.
dequeue_waiter:
        ld a, (q_head)
        ld hl, q_waiters
        add a, a
        ld e, a
        ld d, 0
        add hl, de
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld (disk_waiter), de
        ld a, (q_head)
        inc a
        and 1
        ld (q_head), a
        ld hl, q_count
        dec (hl)
        ret

; nu_fail. Proof stop. Prints FAIL plus the letter in E, raises PORT_STOP,
; and ends at proof_done. Call. E holds the reason letter. Return. Never.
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

; fail_canary_task. Task stack smashed its canary. Stops with 'C'.
fail_canary_task:
        ld e, 'C'
        jp nu_fail
; fail_canary_kernel. Kernel stack smashed its canary. Stops with 'K'.
fail_canary_kernel:
        ld e, 'K'
        jp nu_fail
; fail_sp. Task SP reached common memory. Stops with 'S'.
fail_sp:
        ld e, 'S'
        jp nu_fail
; fail_nest. Nest depth hit NEST_LIMIT, or resume saw depth set. 'N'.
fail_nest:
        ld e, 'N'
        jp nu_fail
; fail_svc. Unknown syscall, syscall from kernel mode, or dead
; sys_done with no waiter. Stops with 'V'.
fail_svc:
        ld e, 'V'
        jp nu_fail
; fail_queue. Disk queue full (Q_SLOTS). Stops with 'Q'.
fail_queue:
        ld e, 'Q'
        jp nu_fail
; fail_empty. No ready thread. Stops with 'E'.
fail_empty:
        ld e, 'E'
        jp nu_fail
; fail_spin. A blocked TCB was still listed. Stops with 'P'.
fail_spin:
        ld e, 'P'
        jp nu_fail

; entry_code_end. End of the nucleus code region marker for the map.
entry_code_end:

pxCurrentTCB:   defw 0
in_kernel:      defb 0
nest_depth:     defb 0
entry_kind:     defb 0
canary_expect:  defb 0
ovf_ok:         defb 0
resume_ret:     defb 0
resume_a:       defb 0
spur_hits:      defb 0
asci0_rx_wake:  defb 0
asci1_rx_wake:  defb 0
svc_slot:       defb 0
svc_port:       defb 0
svc_arg:        defb 0
; D-sink. The syscall entry stores DE at svc_arg, so the caller's D
; lands here. It must stay a plain pad: anything named here is
; rewritten by every syscall.
                defb 0

write_hits:     defb 0

q_count:        defb 0
q_head:         defb 0
q_tail:         defb 0
q_waiters:      defs Q_SLOTS * 2, 0

disk_waiter:    defw 0
pair_hold:      defb 0
pair_seen:      defb 0
pair_go:        defb 0
pair_b_ok:      defb 0
pair_ok:        defb 0
com_mode:       defb 0
com_go:         defb 0
com_dead:       defb 0
com_exits:      defb 0
com_b_ok:       defb 0
com_c_ok:       defb 0
com_b_stk:      defb 0
com_c_stk:      defb 0
com_ok:         defb 0
trap_go:        defb 0
trap_ok:        defb 0
nmi_hits:       defb 0
rst_hits:       defb 0
page_ok:        defb 0
wait0:          defb 0
wait1:          defb 0
wait_tcb0:      defw 0
wait_tcb1:      defw 0
conin_port:     defb 0
wait_tx0:       defb 0
wait_tx1:       defb 0
wait_tcb_tx0:   defw 0
wait_tcb_tx1:   defw 0
tx_pend0:       defb 0
tx_pend1:       defb 0
