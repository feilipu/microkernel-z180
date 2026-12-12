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
; FN_DISK until FN_DONE. Each console port has a waiter chain.
; FN_YIELD and
; an empty FN_CONST leave the caller ready and switch.
;
; Register image, FreeRTOS Z180 order. Hardware or the CALL has
; already pushed PC. The stub pushes AF, then a synthesized IFF word
; (ld a,0x7F / inc a sets overflow, which the restore reads as
; interrupts enabled).
;
; Two scheduler writes of BBR:
;   task_bbr_system  maps the bank that holds the ready lists.
;   The product writes BBR_SHELL. The proof writes BBR_SYSTEM.
;   The next instruction loads the kernel SP.
;   task_bbr_task    maps the task. The next instruction is ld sp, hl.
; Kernel-mode has neither scheduler write. The ASCI top half does not
; touch a TCB. Product shell_svc and reap_add map the shell bank.
; The ASCI rings are in common RAM. serve does not switch BBR.

; entry_start. Start of the nucleus code region. The map spans
; entry_start through entry_code_end; nothing jumps here.
entry_start:

; prt0_isr. PRT0 vector stub. Saves the interrupted SP, switches to the
; kernel stack, pushes AF, counts the tick, tags the source, and joins
; the shared mode split. The task stack keeps only the hardware return
; PC. Call. Hardware interrupt, IFF clear. Return. Never returns; ends
; in task_join. Clobber. AF, then the frame path owns all.
prt0_isr:
        ld (entry_sp), sp
        ld sp, ENTRY_AF_TOP
        push af
        IF PRODUCT
        push hl
        ld hl, tick_count
        inc (hl)
        jr nz, prt_tick_nz
        inc hl
        inc (hl)
prt_tick_nz:
        pop hl
        ENDIF
        ld a, SRC_PRT
        jr isr_mode

; asci0_isr. ASCI0 vector stub. Same shape as prt0_isr for SRC_ASCI0.
; Call. Hardware interrupt, IFF clear. Return. Never returns.
asci0_isr:
        ld (entry_sp), sp
        ld sp, ENTRY_AF_TOP
        push af
        ld a, SRC_ASCI0
        jr isr_mode

; asci1_isr. ASCI1 vector stub. Same shape as prt0_isr for SRC_ASCI1.
; Call. Hardware interrupt, IFF clear. Return. Never returns.
asci1_isr:
        ld (entry_sp), sp
        ld sp, ENTRY_AF_TOP
        push af
        ld a, SRC_ASCI1
        jr isr_mode

; isr_mode. Task or kernel-mode stack split. A task's image goes to the
; top of the empty kernel stack; the TCB slot takes it in task_entry. A
; kernel-mode image goes below its interrupted SP, so the nested frame
; never covers the outer return PC.
; Call. AF is on the ENTRY_AF_TOP scratch, A holds the SRC_ tag, and
; entry_sp holds the interrupted SP. Return. Never returns.
isr_mode:
        ld (entry_kind), a
        ld a, (in_kernel)
        or a
        jr nz, isr_kernel
        ; Task mode. Move AF to the empty kernel stack top.
        pop af
        ld sp, STACK_TOP
        push af
        jr isr_frame
isr_kernel:
        ; Kernel mode. Move AF below the interrupted SP.
        pop af
        ld sp, (entry_sp)
        push af

; isr_frame. Shared interrupt frame. Pushes the FreeRTOS-order image
; with a synthesized IFF word and joins task_join.
; Call. AF pushed below the frame, A is scratch. Return. Never returns.
isr_frame:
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

; syscall. Task syscall gate. Saves the interrupted SP, switches to the
; kernel stack, saves B and E, and joins the shared frame. Call. C holds
; FN_, E the argument, B the port. Return. Never returns. Clobber. All,
; via the frame path.
syscall:
        ; The frame records interrupts enabled. Return always enables.
        ; A COM that entered with DI is resumed with EI.
        di
        IF HOST_BUILD
        out (PORT_OFF), a
        ENDIF
        ld (entry_sp), sp
        ld sp, ENTRY_AF_TOP
        push af
        ld (svc_slot), bc
        ld (svc_arg), de
        ld a, SRC_SYSCALL
        jr isr_mode

; task_join. Task or kernel-mode split. Reads in_kernel and takes the
; task path (task_entry) or the kernel path (kmode_entry).
; Call. Full register image on the stack. Return. Never returns.
task_join:
        ld a, (in_kernel)
        or a
        jp nz, kmode_entry

; task_entry. Task-path entry. Checks the saved task SP, records the
; task BBR, maps BANK_0, and stores the entry frame in the TCB's
; kernel-owned slot. Only the 2-byte hardware return PC stays on the
; task stack. Sets in_kernel.
; Call. The frame is at STACK_TOP-FRAME_BYTES, entry_sp holds the task
; return-PC address, and BBR holds the task bank.
; Return. Never returns; falls into serve or entry_syscall.
; Clobber. AF, BC, DE, HL.
task_entry:
        ; The SP test runs before the map. An invalid task SP must not
        ; reach common memory.
        ld hl, (entry_sp)
        ld a, h
        cp 0xF0
        jp nc, fail_sp
        ; The proof runs clients in copies of the system bank, so the
        ; canary check with that bank mapped reads the right byte. The
        ; product checks after the shell map, where a client returns at
        ; once and the fixed stacks are visible.
        IF !PRODUCT
        ld sp, STACK_TOP - FRAME_BYTES - 2
        call task_canary_check
        ld sp, STACK_TOP
        ENDIF
        in0 a, (BBR)
        ld (entry_bbr), a

; task_bbr_system. Scheduler BBR write 1 of 2. Maps the shell bank
; so the ready lists and TCBs are visible. The serial rings are in
; common RAM and do not need this map. Then loads the kernel SP.
; Call. The frame image is at STACK_TOP-FRAME_BYTES.
; Return. SP is STACK_TOP. Clobber. AF, BC, DE, HL.
task_bbr_system:
        ; Scheduler BBR write 1 of 2. Map the bank that holds the
        ; ready lists and TCBs.
        IF PRODUCT
        ld a, BBR_SHELL
        ELSE
        ld a, BBR_SYSTEM
        ENDIF
        out0 (BBR), a
        ld sp, STACK_TOP
        jp task_frame_store
; tick_flag. Commit point. Stores in_kernel and dispatches to serve or
; entry_syscall. The kernel stack and the flag are live before any enable.
tick_flag:
        ld (in_kernel), a
        ; Kernel stack and the flag are committed. The receive drain
        ; stays disabled until each byte is in the ring. The driver
        ; does not enable. This ei is the one after serve returns.
        ; PRT's flag clear is the TCR/TMDR0L pair inside serve, still
        ; before this ei.
        ; Syscall has no device byte, so it enables on the way
        ; into dispatch.
        ld a, (entry_kind)
        cp SRC_SYSCALL
        jp z, entry_syscall
        ld c, a
        call serve
        ; A task may have rewritten I and IL. Own both before enabling.
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        ei
        jp nu_decision

; Kernel-mode. The image was pushed on the kernel stack. Do not write
; a TCB and do not write BBR.
; kmode_entry. Kernel-mode entry. The image sits below the interrupted
; kernel SP; no TCB and no BBR is written. Counts nest_depth and serves
; the device.
; Call. Image below the interrupted SP, in_kernel set. Return. Never
; returns; falls into kmode_pop. Clobber. AF, BC, DE, HL.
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
        IF HOST_BUILD
        out (PORT_HOLD), a
        ENDIF
        push af
        ld a, 0xFF
        ld i, a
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
        IF PRODUCT
        call rx_keep
        ld a, (led_mode_c)
        cp 2
        jr nc, sv_led
        ld a, (tick_count)
        and 31
        jr nz, sv_ret
sv_led:
        in0 a, (BBR)
        push af
        ld a, BBR_SHELL
        out0 (BBR), a
        call led_apply
        pop af
        out0 (BBR), a
sv_ret:
        ENDIF
        ret

; serve0. ASCI0 top half. Runs the generated asm_asci0_interrupt body.
; The ring bytes are in common RAM. BBR stays on the interrupted bank.
; Call. C holds SRC_ASCI0, IFF clear. Return. Byte stored, wake set.
; Clobber. Whatever the driver body touches (AF, BC, DE, HL).
serve0:
        call asm_asci0_interrupt
        ret

; serve1. ASCI1 top half. Runs the generated asm_asci1_interrupt body.
; The ring bytes are in common RAM. BBR stays on the interrupted bank.
; Call. C holds SRC_ASCI1, IFF clear. Return. Byte stored, wake set.
serve1:
        call asm_asci1_interrupt
        ret

        IF PRODUCT
; rx_keep. The tick writes RIE back. A STAT read can drop that bit,
; and the receive interrupt then stays off after the banner.
; A byte already in RDR is taken before that write.
; The rings are in common RAM, so BBR is left alone.
; Call. IFF clear. Return. RIE set on both ports. Clobber. AF, BC, DE, HL.
rx_keep:
        in0 a, (STAT0)
        and STAT0_RDRF
        call nz, asm_asci0_interrupt
        in0 a, (STAT0)
        or STAT0_RIE
        out0 (STAT0), a
        in0 a, (STAT1)
        and STAT1_RDRF
        call nz, asm_asci1_interrupt
        in0 a, (STAT1)
        or STAT1_RIE
        out0 (STAT1), a
        ret
        ENDIF

; entry_syscall. Syscall transfer. Restores IL, enables, and falls into
; svc_dispatch. Dispatch runs enabled. Call. in_kernel set, kernel stack
; live. Return. Never returns.
entry_syscall:
        ; Dispatch runs enabled. Restore I and IL before that, so a task
        ; write cannot retarget the tick that arrives during the call.
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        ei
; svc_dispatch. Syscall fan-out. Reads svc_slot and jumps to the sys_
; handler. Unknown functions resume the caller with A = 0xFF. Call.
; Enabled, svc_slot holds the FN_ code. Return. Never returns. Clobber. AF.
svc_dispatch:
        ld a, (svc_slot)
        cp FN_ACCEPT
        jp z, sys_accept
        cp FN_DONE
        jp z, sys_done
        cp FN_CONST
        jp z, sys_const
        cp FN_CONIN
        IF PRODUCT
        jp z, conin_gate
        ELSE
        jp z, sys_conin
        ENDIF
        cp FN_CONOUT
        IF PRODUCT
        jp z, conout_gate
        ELSE
        jp z, sys_conout
        ENDIF
        cp FN_DISK
        jp z, sys_disk
        cp FN_YIELD
        jp z, sys_yield
        cp FN_PAUSE
        jp z, sys_pause
        cp FN_KILL
        jp z, sys_kill
        IF !PRODUCT
        cp FN_COM
        jp z, sys_com
        ENDIF
        IF PRODUCT
        ld a, BBR_SHELL
        out0 (BBR), a
        ENDIF
        jp shell_svc

; only_disk. Disk-thread gate. Call. pxCurrentTCB holds the caller.
; Return. Continues when the caller is the disk thread. Any other
; caller resumes with A = 0xFF and does not return here.
only_disk:
        ld hl, (pxCurrentTCB)
        ld de, TCB_DISK
        or a
        sbc hl, de
        ret z
        ld a, 0xFF
        jp return_a

; sys_accept. Disk-thread accept. Hands one queued caller to the disk
; thread, or blocks it until one arrives. Call. Enabled dispatch.
; Return. A = 1 with disk_waiter set, or never (blocked). A caller
; that is not the disk thread resumes with A = 0xFF.
sys_accept:
        call only_disk
        ld a, (q_count)
        or a
        jr z, accept_sleep
        call dequeue_waiter
        ld a, 1
        jp return_a

; accept_sleep. No queued caller. Blocks the disk thread until one arrives.
accept_sleep:
        call mark_blocked
        IF PRODUCT
        jp accept_fast
        ELSE
        jp nu_decision
        ENDIF

; sys_pause. Disk-thread pause. Returns at once when a second caller is
; queued; blocks while disk_waiter alone is in service, which it leaves.
; Call. Enabled dispatch. Return. A = 0, or never (blocked). A caller
; that is not the disk thread resumes with A = 0xFF.
sys_pause:
        call only_disk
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
        IF PRODUCT
        push af
        ld a, BBR_SHELL
        out0 (BBR), a
        pop af
        ENDIF
        call reap_add
        IF PRODUCT
        call kill_clear_have
        ld hl, (pxCurrentTCB)
        call port_clear_hl
        ENDIF
        ld hl, (pxCurrentTCB)
        push hl
        pop ix
        call detach_chains
        call mark_blocked
        ei
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jr z, kill_shell
        ld hl, (pxCurrentTCB)
        ld de, (SHELL_FROM)
        or a
        sbc hl, de
        jr nz, kill_counted
        ld hl, 0
        ld (SHELL_FROM), hl
        jr kill_counted

; kill_shell. The monitor itself is leaving. Wake the taker it still
; holds. The product never stores SHELL_FROM, so a killed shell has
; no task to resume.
kill_shell:
        ld hl, (SHELL_FROM)
        ld a, h
        or l
        jr z, kill_counted
        push hl
        ld hl, 0
        ld (SHELL_FROM), hl
        pop hl
        call wake_ready
kill_counted:
        IF PRODUCT
        ld a, (SHELL_WAIT)
        or a
        jr z, kill_com
        ld hl, (pxCurrentTCB)
        ld de, TCB_SHELL
        or a
        sbc hl, de
        jr z, kill_com
        xor a
        ld (SHELL_WAIT), a
        ld hl, TCB_SHELL
        call wake_ready
kill_com:
        ENDIF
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

        IF !PRODUCT
; sys_com. Launch the two COM tasks. Spawns com_image into banks B and C
; and frames both at 0x0100. Both targets must already be blocked and
; off every waiter list. DMA runs enabled; the frame build runs under
; DI. Call. Enabled dispatch. Return. A = 0. A live target resumes
; with A = 0xFF. A spawn refusal resumes with A = 0xFF.
sys_com:
        di
        ld ix, TCB_B
        call com_target
        jp nz, com_refuse
        ld ix, TCB_C
        call com_target
        jp nz, com_refuse
        ei
        ld c, BBR_B
        ld hl, com_image
        ld de, com_end - com_image
        call spawn_image
        or a
        jp nz, refuse_a
        ld c, BBR_C
        ld hl, com_image
        ld de, com_end - com_image
        call spawn_image
        or a
        jp nz, refuse_a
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

; com_refuse. A COM target is still live. Resumes the caller with
; A = 0xFF. The banks are left as they were.
com_refuse:
        ld a, 0xFF
        jp return_a
        ENDIF

; sys_done. Disk completion. Wakes disk_waiter with result 0 and clears
; the waiter. The disk thread has already copied disk_ctx back.
; Call. Disk thread only. Return. A = 0. A missing waiter is fail_svc.
; A caller that is not the disk thread resumes with A = 0xFF.
sys_done:
        call only_disk
        ld hl, (disk_waiter)
        ld a, h
        or l
        jr z, done_empty
        xor a
        call set_result
        ld hl, (disk_waiter)
        call wake_ready
        ld hl, 0
        ld (disk_waiter), hl
        xor a
        jp return_a

; done_empty. No in-service waiter. A kill already detached that client.
; Any other empty done is still fail_svc.
done_empty:
        ld a, (waiter_dead)
        or a
        jp z, fail_svc
        xor a
        ld (waiter_dead), a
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
; Boot stays polled: sector 0, the loader, install, and the host-port
; putc use direct TDR writes with no TIE and no ISR, because the rings, TCBs,
; vectors, and in_kernel are not up yet. Enabling TIE before those exist
; reads an uninitialised TxCount and writes TDR while TDRE is clear.
; Handover is after proof_main sets in_kernel,
; kernel SP, rings, IL/IM2, and PRT: tasks use this path, which arms TIE
; only when queuing, and the ISR owns the drain. Call. svc_port holds
; the port, svc_arg the byte. Return. A = 0. Blocked tasks resume via
; wake_tx.
sys_conout:
        ld a, (svc_port)
        or a
        jr nz, conout_1

; conout_0. Port 0 queue try. A waiter already on this port blocks
; behind it. An empty chain queues the byte or blocks when the ring
; is full.
conout_0:
        ld hl, (wait_tx0)
        ld a, h
        or l
        jr nz, conout_full
        ld a, (svc_arg)
        ld l, a
        call asm_asci0_putc
        ld a, l
        or a
        jr z, conout_ok
        jr conout_full

; conout_1. Port 1 queue try. Same shape as port 0 on ASCI1.
conout_1:
        ld hl, (wait_tx1)
        ld a, h
        or l
        jr nz, conout_full
        ld a, (svc_arg)
        ld l, a
        call asm_asci1_putc
        ld a, l
        or a
        jr z, conout_ok

; conout_full. Tx full, or a writer is already waiting. Blocks with
; the pending byte in TCB_RES. wake_tx sends it when this task is the
; head and the ring has space. No polling spin.
conout_full:
        jp tx_block

; conout_ok. CONOUT done. Returns result 0 to the caller.
conout_ok:
        xor a
        jp return_a

; sys_conin. Console input. Returns a waiting byte when this port's
; chain is empty. A task already waiting is left at the head: this
; caller blocks behind it. The empty-chain slow path arms, then
; rechecks under DI so a byte in that window is taken.
; Call. svc_port holds the port. Return. A holds the byte, or never.
sys_conin:
        ld a, (svc_port)
        ld (conin_port), a
        or a
        jr nz, conin_see1
        ld hl, (cq0_head)
        jr conin_see

conin_see1:
        ld hl, (cq1_head)
conin_see:
        ld a, h
        or l
        jr nz, conin_wait

; conin_take. Fast take. The chain was empty. Returns a waiting byte
; without blocking.
conin_take:
        call port_getc
        jr nc, conin_empty
        ; drop_conin clobbers HL. L still holds the byte.
        push hl
        call drop_conin
        pop hl
        ld a, l
        IF PRODUCT
        jp port_give
        ELSE
        jp return_a
        ENDIF

; conin_empty. Slow block for an empty chain. Blocks, arms, and
; rechecks under DI so a byte arriving in the window is taken.
conin_empty:
        call mark_blocked
        call arm_conin
        di
        call conin_pending
        jr z, conin_sleep
        call drop_conin
        call unmark_ready
        jr conin_take

; conin_wait. Someone is already waiting. Block behind that chain.
; Do not take a byte here. wake_consoles feeds the head first.
conin_wait:
        call mark_blocked
        call arm_conin
; conin_sleep. Sleep transfer. Enables and jumps to nu_decision; the
; decision drains a byte that arrived after the enable.
conin_sleep:
        ; The sleeper is already on the chain. Nothing here publishes
        ; a flag the model has to see first. The jp is the transfer
        ; into the decision, which drains a byte after this enable.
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
; A full queue resumes the caller with A = 0xFF and does not mark the
; pair. Call. Enabled dispatch. Return. Never.
sys_disk:
        ld a, (q_count)
        cp Q_SLOTS
        jp nc, disk_refuse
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
; disk_enq. Queue this disk caller. The slot test above already passed.
; The disk thread is woken for the request. There is no shell card
; hold until a design uses one.
disk_enq:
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
        IF PRODUCT
        call mark_blocked
        jp disk_fast
        ENDIF
; disk_block. Sleep on the disk. Blocks the caller until FN_DONE.
disk_block:
        call mark_blocked
        jp nu_decision

; disk_refuse. The waiter slots are full. The caller stays ready.
disk_refuse:
        ld a, 0xFF
        jp return_a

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
        ld (hl-), a
        ld (hl), 1
        jp task_resume

; return_switch. Reschedule with a result byte. Stores A in the TCB, leaves
; the thread ready, and runs the decision. Call. A holds the result.
; Return. Never returns; ends in nu_decision.
return_switch:
        ld hl, (pxCurrentTCB)
        ld de, TCB_RES
        add hl, de
        ld (hl-), a
        ld (hl), 1
        jp nu_decision

; mark_blocked. Block the current thread. Sets STATE_BLOCKED and unlinks
; its ready-list item. A thread already off that list has ITEM_LIST zero.
; list_remove would then write through address 0, so that case returns.
; Call. pxCurrentTCB holds the thread. The TCB bank is mapped.
; Return. Thread unlinked, or already off the list. Clobber. AF, BC, DE, HL, IX, IY.
mark_blocked:
        call load_current
        push hl
        ld de, TCB_STATE
        add hl, de
        ld (hl), STATE_BLOCKED
        pop hl
        push hl
        ld de, TCB_ITEM+ITEM_LIST
        add hl, de
        ld a, (hl+)
        or (hl)
        pop hl
        ret z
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
        ld (hl-), a
        ld (hl), 1
        pop hl
        ret

; wake_ready. Ready a thread. Sets STATE_READY and inserts its item at the
; tail of its priority list. Call. HL holds the TCB. The TCB bank is mapped.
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

        SECTION code_bank0

; Waiter chains. Both images keep them in the bank window.
; The scheduler maps that bank before the call. Product uses the
; shell bank. The proof uses the system bank.
; A blocked task is already unlinked from its ready list before its
; ITEM_NEXT becomes the chain link.
; insert_end overwrites that word, so a wake pops the task first.

; wq_zero_link. End a chain node. Call. IX holds the TCB. Return. Its
; TCB_LINK is zero. Clobber. AF, DE, HL.
wq_zero_link:
        push ix
        pop hl
        ld de, TCB_LINK
        add hl, de
        xor a
        ld (hl+), a
        ld (hl), a
        ret

; wq_find_ix. Search one chain. Call. HL holds the head word. IX holds
; the TCB. Return. NZ when IX is on the chain. Z when it is absent.
; HL is preserved. The search is bounded: a chain that does not end
; inside the bound is treated as "absent", never as a machine stop.
wq_find_ix:
        push hl
        push de
        push bc
        ld a, CLIENT_N + 1
wf_loop:
        ld e, (hl+)
        ld d, (hl-)
        push af
        ld a, d
        or e
        jr z, wf_no
        pop af
        push hl
        push ix
        pop hl
        push af
        ld a, l
        cp e
        jr nz, wf_diff
        ld a, h
        cp d
        jr nz, wf_diff
        pop af
        pop hl
        jr wf_yes

wf_diff:
        pop af
        pop hl
        dec a
        jr z, wf_absent
        ex de, hl
        ld bc, TCB_LINK
        add hl, bc
        jr wf_loop

wf_no:
        pop af
wf_absent:
        xor a
        jr wf_out

wf_yes:
        or 1
wf_out:
        pop bc
        pop de
        pop hl
        ret

; wq_append. Hang IX on the chain. A task already on it is left there.
; Call. HL holds the head word. IX holds the TCB. Return. Linked, or
; unchanged when the chain does not end inside the bound. Clobber.
; AF, BC, DE.
wq_append:
        call wq_find_ix
        ret nz
        ld e, (hl+)
        ld d, (hl-)
        ld a, d
        or e
        jr z, wa_store
        ld a, CLIENT_N + 1
wa_walk:
        ld e, (hl+)
        ld d, (hl-)
        push af
        ld a, d
        or e
        jr z, wa_store_af
        pop af
        dec a
        jr z, wa_full
        ex de, hl
        ld bc, TCB_LINK
        add hl, bc
        jr wa_walk

wa_full:
        ret

wa_store_af:
        pop af
wa_store:
        push ix
        pop de
        ld (hl+), e
        ld (hl), d
        jp wq_zero_link

; wq_pop. Take the head task. Call. HL holds the head word. Return.
; NZ and DE holds the TCB, or Z when the chain was empty. The popped
; TCB_LINK is left alone. HL is preserved. Clobber. AF, BC.
wq_pop:
        ld e, (hl+)
        ld d, (hl-)
        ld a, d
        or e
        ret z
        push hl
        ld hl, TCB_LINK
        add hl, de
        ld c, (hl+)
        ld b, (hl)
        pop hl
        ld (hl+), c
        ld (hl-), b
        or 1
        ret

; wq_unlink. Remove IX from the chain, wherever it sits. Call. HL holds
; the head word. IX holds the TCB. Return. Unlinked, or unchanged when
; IX was absent or the chain does not end inside the bound. HL is
; preserved. Clobber. AF, BC, DE.
wq_unlink:
        push hl
        ld a, CLIENT_N + 1
wu_loop:
        ld e, (hl+)
        ld d, (hl-)
        ld c, a
        ld a, d
        or e
        jr z, wu_done
        push hl
        push ix
        pop hl
        ld a, l
        cp e
        jr nz, wu_next
        ld a, h
        cp d
        jr z, wu_cut

wu_next:
        pop hl
        ld a, c
        dec a
        jr z, wu_done
        ex de, hl
        ld bc, TCB_LINK
        add hl, bc
        jr wu_loop

wu_cut:
        ld de, TCB_LINK
        add hl, de
        ld e, (hl+)
        ld d, (hl)
        pop hl
        ld (hl+), e
        ld (hl), d
wu_done:
        pop hl
        ret

; wq_push_head. Put IX back at the head. Used when putc refuses a byte
; that was already popped, so the waiter order stays put. Call. HL holds
; the head word. IX holds the TCB. Return. IX is the head. HL is
; preserved. Clobber. AF, BC, DE.
wq_push_head:
        push hl
        ld e, (hl+)
        ld d, (hl)
        push ix
        pop hl
        ld bc, TCB_LINK
        add hl, bc
        ld (hl+), e
        ld (hl), d
        pop hl
        push ix
        pop de
        ld (hl+), e
        ld (hl-), d
        ret

; conin_head. Head word for svc_port. Call. Return. HL holds cq0_head
; or cq1_head. Clobber. AF, HL.
conin_head:
        ld hl, cq0_head
        ld a, (svc_port)
        or a
        ret z
        ld hl, cq1_head
        ret

; tx_head. Head word for the transmit chain. Call. Return. HL holds
; wait_tx0 or wait_tx1. Clobber. AF, HL.
tx_head:
        ld hl, wait_tx0
        ld a, (svc_port)
        or a
        ret z
        ld hl, wait_tx1
        ret

; arm_conin. Append the current task to this port's receive chain.
; Call. The task is already blocked. Return. Armed. Clobber. AF, BC,
; DE, HL, IX.
arm_conin:
        ld hl, (pxCurrentTCB)
        push hl
        pop ix
        call conin_head
        jp wq_append

; drop_conin. Unlink the current task and clear this port's rx_wake.
; The flag is the slow-path hint. The ring holds the bytes. A stale
; flag with an empty ring must not spin the recheck. Call. Return.
; Disarmed. Clobber. AF, BC, DE, HL, IX.
drop_conin:
        ld hl, (pxCurrentTCB)
        push hl
        pop ix
        call conin_head
        call wq_unlink
        ld a, (svc_port)
        or a
        jr nz, drop_w1
        xor a
        ld (asci0_rx_wake), a
        ret

drop_w1:
        xor a
        ld (asci1_rx_wake), a
        ret

; tx_block. Block the current writer. The byte sits in TCB_RES.
; tx_pend0 and tx_pend1 name that byte. Call. svc_port and svc_arg
; hold the attempt. Return. Never. Ends in nu_decision.
tx_block:
        call mark_blocked
        ld hl, (pxCurrentTCB)
        ld de, TCB_RES
        add hl, de
        ld a, (svc_arg)
        ld (hl), a
        ld hl, (pxCurrentTCB)
        push hl
        pop ix
        call tx_head
        call wq_append
        jp nu_decision

; detach_chains. Drop IX from the disk waiter, the disk queue, and
; every console chain. Call. IX holds the TCB. System bank mapped.
; Interrupts off. Return. Unhooked. A ready task keeps its list link.
; Clobber. AF, BC, DE, HL.
detach_chains:
        push ix
        pop de
        ld hl, (disk_waiter)
        or a
        sbc hl, de
        jr nz, dc_queue
        ld hl, 0
        ld (disk_waiter), hl
        ld a, 1
        ld (waiter_dead), a
dc_queue:
        call dc_unqueue
        ld hl, cq0_head
        call dc_chain
        ld hl, cq1_head
        call dc_chain
        ld hl, wait_tx0
        call dc_chain
        ld hl, wait_tx1
        jp dc_chain

; dc_chain. Unlink IX when it sits on the chain at HL. A task that is
; also on a ready list keeps ITEM_NEXT. Call. HL head, IX TCB.
; Return. Unlinked or absent. HL preserved until the zero. Clobber. AF, BC, DE.
dc_chain:
        call wq_find_ix
        ret z
        call wq_unlink
        push ix
        pop hl
        ld de, TCB_ITEM+ITEM_LIST
        add hl, de
        ld a, (hl+)
        or (hl)
        ret nz
        jp wq_zero_link

; dc_unqueue. Drop DE from the two-slot disk queue. The head slot is
; the oldest. The other slot is live only when the count is 2.
; Call. DE holds the TCB. Return. Removed or absent. Clobber. AF, BC, HL.
dc_unqueue:
        ld a, (q_count)
        or a
        ret z
        ld a, (q_head)
        call dc_slot
        jr nz, dc_tail
        call dc_clear_slot
        ld a, (q_head)
        inc a
        and 1
        ld (q_head), a
        ld hl, q_count
        dec (hl)
        ret

dc_tail:
        ld a, (q_count)
        cp 2
        ret c
        ld a, (q_head)
        xor 1
        call dc_slot
        ret nz
        push af
        call dc_clear_slot
        pop af
        ld (q_tail), a
        ld hl, q_count
        dec (hl)
        ret

; dc_slot. Point HL at queue slot A and compare it with DE.
; Return. Z when the slot holds DE. HL holds the slot. A is kept.
; Clobber. BC, HL.
dc_slot:
        ld c, a
        ld b, 0
        ld hl, q_waiters
        add hl, bc
        add hl, bc
        ld a, (hl)
        cp e
        jr nz, dc_miss
        inc hl
        ld a, (hl-)
        cp d
        ld a, c
        ret

dc_miss:
        ld a, c
        or 1
        ret

; dc_clear_slot. Store zero in the word at HL. Call. HL holds the slot.
; Return. Cleared. Clobber. AF.
dc_clear_slot:
        xor a
        ld (hl+), a
        ld (hl-), a
        ret

        IF !PRODUCT
; com_target. A COM bank may be rebuilt only when its TCB is blocked,
; off its ready list, and on no disk or console chain. Call. IX holds
; the TCB. Interrupts are off. Return. Z when the target is idle. NZ
; when it is still live. Clobber. AF, BC, DE, HL.
com_target:
        push ix
        pop hl
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        cp STATE_BLOCKED
        ret nz
        push ix
        pop hl
        ld de, TCB_ITEM+ITEM_LIST
        add hl, de
        ld a, (hl+)
        or (hl)
        ret nz
        push ix
        pop de
        ld hl, (disk_waiter)
        or a
        sbc hl, de
        jr z, ct_bad
        ; Occupied slots only. dequeue_waiter stores zero in a slot
        ; it retires. A leftover TCB must not refuse a dead bank.
        ld hl, (q_waiters)
        or a
        sbc hl, de
        jr z, ct_bad
        ld hl, (q_waiters+2)
        or a
        sbc hl, de
        jr z, ct_bad
        ld hl, cq0_head
        call wq_find_ix
        ret nz
        ld hl, cq1_head
        call wq_find_ix
        ret nz
        ld hl, wait_tx0
        call wq_find_ix
        ret nz
        ld hl, wait_tx1
        call wq_find_ix
        ret nz
        xor a
        ret

ct_bad:
        or 1
        ret
        ENDIF

; wake_consoles. Drain each receive chain from the ring. The ring is
; the truth. A port with no waiter is left alone. Call. Enabled, the
; system bank mapped. Return. Waiters updated. Clobber. AF, BC, DE, HL.
wake_consoles:
        xor a
        ld (conin_port), a
        ld hl, cq0_head
        ld de, asci0_rx_wake
        call wake_port
        ld a, 1
        ld (conin_port), a
        ld hl, cq1_head
        ld de, asci1_rx_wake
        jp wake_port

; wake_port. Give queued readers the bytes already in the ring.
; A waiter that does not own this port is woken with no byte. The
; ring is left for the task that owns the port. Call. HL holds the
; head word. DE holds the rx_wake flag. conin_port is set.
; Return. That port is drained or out of waiters. Clobber. AF, BC, HL.
wake_port:
wp_loop:
        ld a, (hl+)
        or (hl-)
        ret z
        push de
        push hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, (conin_port)
        or a
        jr nz, wp_p1
        ld hl, (PORT_TASK0)
        jr wp_cmp

wp_p1:
        ld hl, (PORT_TASK1)

wp_cmp:
        or a
        sbc hl, de
        jr z, wp_take
        IF PRODUCT
        push de
        pop hl
        call port_wake_old
        pop hl
        pop de
        jr wp_loop
        ENDIF

wp_take:
        call port_getc
        jr c, wp_got
        pop hl
        pop de
        xor a
        ld (de), a
        ret

wp_got:
        ld a, l
        pop hl
        pop de
        push de
        push hl
        IF PRODUCT
        call port_turn
        jr c, wp_ate
        ENDIF
        push af
        call wq_pop
        jp z, fail_svc
        pop af
        pop hl
        push de
        push hl
        push de
        pop hl
        call set_result
        call wake_ready
        pop hl
        pop de
        pop de
        jr wp_loop

        IF PRODUCT
; wp_ate. The byte was Ctrl-[ or Ctrl-]. HL and DE were saved
; around port_turn. Z stays on this waiter. NZ stops the drain.
wp_ate:
        pop hl
        pop de
        ret nz
        jr wp_loop
        ENDIF

; wake_tx. Send one queued byte per port while the ring has space.
; A refused putc puts that waiter back at the head. Call. Enabled, the
; system bank mapped. Return. Waiters updated. Clobber. AF, BC, DE, HL.
wake_tx:
        call wake_tx0
        jp wake_tx1

wake_tx0:
wt0_loop:
        ld hl, wait_tx0
        ld a, (hl+)
        or (hl)
        ret z
        ld a, (asci0TxCount)
        cp __ASCI0_TX_SIZE-1
        ret nc
        ld hl, wait_tx0
        call wq_pop
        jp z, fail_svc
        push de
        ld hl, TCB_RES
        add hl, de
        ld l, (hl)
        call asm_asci0_putc
        pop de
        ld a, l
        or a
        jr nz, wt0_back
        push de
        pop hl
        xor a
        call set_result
        call wake_ready
        jr wt0_loop

wt0_back:
        push de
        pop ix
        ld hl, wait_tx0
        jp wq_push_head

wake_tx1:
wt1_loop:
        ld hl, wait_tx1
        ld a, (hl+)
        or (hl)
        ret z
        ld a, (asci1TxCount)
        cp __ASCI1_TX_SIZE-1
        ret nc
        ld hl, wait_tx1
        call wq_pop
        jp z, fail_svc
        push de
        ld hl, TCB_RES
        add hl, de
        ld l, (hl)
        call asm_asci1_putc
        pop de
        ld a, l
        or a
        jr nz, wt1_back
        push de
        pop hl
        xor a
        call set_result
        call wake_ready
        jr wt1_loop

wt1_back:
        push de
        pop ix
        ld hl, wait_tx1
        jp wq_push_head

; task_canary_addr. Canary address. Computes the stack-guard byte below the
; current thread's stack; idle's stack sits 0x400 below the shared CCP_ORG.
; The scheduler bank is mapped, so this runs with the TCBs visible.
; Call. Task bank mapped. Return. HL holds the canary address. Clobber. AF,
; DE, HL.
task_canary_addr:
        IF PRODUCT
        ld hl, (pxCurrentTCB)
        ld de, TCB_DISK
        or a
        sbc hl, de
        jr nz, canary_idle
        ld hl, DISK_STACK - STACK_BYTES - 1
        ret
        ENDIF

canary_idle:
        ; The CCP_ORG fallback is the shell's canary in the shell bank.
        ; A client TCB never reaches here. Nothing below 0xE906 in a
        ; client bank is a kernel address.
        ld hl, (pxCurrentTCB)
        ld de, TCB_IDLE
        or a
        sbc hl, de
        ld hl, CCP_ORG - STACK_BYTES - 1
        ret nz
        ld hl, CCP_ORG - 0x400 - STACK_BYTES - 1
        ret

; Fail when the canary byte is not CANARY_TASK. A client bank has no
; kernel canary: every byte below 0xE906 is the program's TPA, including
; the stack the program chooses. The client check returns at once below.
; The shell, disk thread, and idle still have a canary under their fixed
; stacks. A probe sets canary_expect, smashes the byte, and calls here;
; the byte is restored and ovf_ok is set instead of stopping the machine.
; Call. Task bank mapped. Return. Canary intact, or ovf_ok set.
; A client returns at once. Clobber. AF, DE, HL.
task_canary_check:
        IF PRODUCT
        ld hl, (pxCurrentTCB)
        ld de, TCB_A
        or a
        sbc hl, de
        jr c, tcc_body
        ld hl, (pxCurrentTCB)
        ld de, TCB_IDLE
        or a
        sbc hl, de
        jr c, tcc_client
        ENDIF
tcc_body:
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

        IF PRODUCT
; tcc_client. A client TCB. The client bank has no kernel canary, so
; there is nothing to check. The program owns every byte below 0xE906.
tcc_client:
        ret
        ENDIF

; task_frame_store. Copy the 22-byte entry image from the top of the
; kernel stack into the current TCB's frame slot, then record the task
; SP, BBR, and I. The task stack keeps only the return PC.
; Call. SP is STACK_TOP, entry_sp holds the return-PC address, and
; entry_bbr holds the task bank. Return. Never; joins tick_flag.
task_frame_store:
        ld hl, (pxCurrentTCB)
        ld de, TCB_FRAME
        add hl, de
        ex de, hl
        ld hl, STACK_TOP - FRAME_BYTES
        ld bc, FRAME_BYTES
        ldir
        ld hl, (pxCurrentTCB)
        ld de, (entry_sp)
        ld (hl+), e
        ld (hl+), d
        ld a, (entry_bbr)
        ld (hl+), a
        ; The kernel owns the vector page. A task LD I,A does not stick.
        ld a, 0xFF
        ld (hl), a
        IF PRODUCT
        ; A client TCB returns at once. A fixed-stack task checks its
        ; canary now that the shell bank and kernel stack are live.
        call task_canary_check
        ENDIF
        ld a, 1
        jp tick_flag

; The fail-closed stop paths share the scheduler bank, so they live in
; the bank window with the TCBs. Every caller maps that bank first.

; nu_fail. Proof stop. Prints FAIL plus the letter in E, raises PORT_STOP,
; and ends at proof_done. Call. E holds the reason letter. Return. Never.
nu_fail:
        IF PRODUCT
        ld a, BBR_SHELL
        out0 (BBR), a
        ENDIF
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

; fail_canary_task. Task stack smashed its canary. Kills only that task.
fail_canary_task:
        jp fault_task

; fail_canary_kernel. Kernel stack smashed its canary. Stops with 'K'.
fail_canary_kernel:
        ld e, 'K'
        jp nu_fail

; fail_nest. Nest depth hit NEST_LIMIT, or resume saw depth set. 'N'.
fail_nest:
        ld e, 'N'
        jp nu_fail

; fail_svc. A genuine kernel invariant: a syscall from kernel mode, a
; dead sys_done with no waiter, or an empty pop on a chain already
; tested non-empty. Client-reachable paths resume with A = 0xFF.
fail_svc:
        ld e, 'V'
        jp nu_fail

; fail_empty. No ready thread. Stops with 'E'.
fail_empty:
        ld e, 'E'
        jp nu_fail

; fail_spin. A blocked TCB was still listed. Stops with 'P'.
fail_spin:
        ld e, 'P'
        jp nu_fail

        IF PRODUCT
; disk_fast. The disk thread was blocked and is now ready, and the
; caller is blocked. Resume the disk thread when the shell band is
; empty. A ready shell still walks.
disk_fast:
        call wake_consoles
        call wake_tx
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld a, (READY3)
        ld hl, READY3+1
        or (hl)
        jp nz, dec_enter
        ld hl, TCB_DISK
        ld (pxCurrentTCB), hl
        jp task_resume

; accept_fast. The disk thread just blocked with an empty queue.
; One ready client resumes through the normal pick. Two or more walk,
; so the pair keeps its turn.
accept_fast:
        call wake_consoles
        call wake_tx
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld a, (READY3)
        ld hl, READY3+1
        or (hl)
        jp nz, dec_enter
        ld a, (READY2)
        ld hl, READY2+1
        or (hl)
        jp nz, dec_enter
        ld a, (READY1+1)
        or a
        jp nz, dec_enter
        ld a, (READY1)
        cp 1
        jp nz, dec_enter
        ld iy, READY1
        jp dec_pick

; dec_head. Tick path. Resume the current task when the wakes changed
; no list count and that task is the only ready task on the highest
; non-empty band. Two ready clients still walk.
dec_head:
        ld a, (READY3)
        push af
        ld a, (READY2)
        push af
        ld a, (READY1)
        push af
        ld a, (READY0)
        push af
        call wake_consoles
        call wake_tx
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld a, (READY0)
        pop bc
        cp b
        jr nz, dh_p3
        ld a, (READY1)
        pop bc
        cp b
        jr nz, dh_p2
        ld a, (READY2)
        pop bc
        cp b
        jr nz, dh_p1
        ld a, (READY3)
        pop bc
        cp b
        jr nz, dh_walk
        jr dh_alone
dh_p3:
        pop bc
dh_p2:
        pop bc
dh_p1:
        pop bc
dh_walk:
        jp dec_enter
dh_alone:
        ld hl, (pxCurrentTCB)
        ld de, TCB_STATE
        add hl, de
        ld a, (hl)
        or a
        jp nz, dec_enter
        ld hl, (pxCurrentTCB)
        ld de, TCB_ITEM+ITEM_LIST
        add hl, de
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, d
        or e
        jp z, dec_enter
        push de
        pop iy
        ld a, (iy+LIST_COUNT)
        cp 1
        jp nz, dec_enter
        ld a, (iy+LIST_COUNT+1)
        or a
        jp nz, dec_enter
        ld bc, READY_TOP
dh_up:
        ld a, c
        cp e
        jr nz, dh_ne
        ld a, b
        cp d
        jp z, task_resume
dh_ne:
        ld a, (bc)
        or a
        jp nz, dec_enter
        inc bc
        ld a, (bc)
        or a
        jp nz, dec_enter
        dec bc
        push bc
        pop hl
        ld bc, LIST_SIZE
        or a
        sbc hl, bc
        ld a, h
        cp READY0 / 256
        jp c, dec_enter
        push hl
        pop bc
        jr dh_up
        ENDIF

        IF !PRODUCT
        SECTION code_common
        ENDIF

; nu_decision. Scheduler decision. Wakes consoles with bytes, wakes Tx
; waiters with space, checks the kernel canary, walks ready lists from
; READY_TOP down, and resumes the next owner. An empty machine stops in
; fail_empty. The product tick enters at dec_head.
; Call. Enabled, the scheduler bank mapped, kernel stack live.
; Return. Never returns.
nu_decision:
        IF PRODUCT
        jp dec_head
        ELSE
        call wake_consoles
        call wake_tx
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ENDIF
dec_enter:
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
        ld (hl+), e
        ld (hl), d
        ld hl, ITEM_PREV
        add hl, de
        ld (hl+), c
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
        ld e, (hl+)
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
        ld a, (hl+)
        ld h, (hl)
        ld l, a
        ret

        SECTION code_common

; task_resume. Resume the chosen thread. Loads SP/BBR/I from the TCB,
; patches a pending syscall result into the saved A, restores the
; register image from the TCB frame slot, maps the task, and returns
; with RET or RETI. The task stack holds only the return PC.
; A syscall return always enables; an interrupt keeps the saved IFF.
; Call. pxCurrentTCB holds a ready TCB, nest_depth clear. Return. Never.
task_resume:
        di
        IF HOST_BUILD
        out (PORT_OFF), a
        ENDIF
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld hl, (pxCurrentTCB)
        ld e, (hl+)
        ld d, (hl+)
        ld c, (hl+)
        push de
        ld de, TCB_SVC - TCB_I
        add hl, de
        ld a, (hl)
        ld (resume_ret), a
        ld (hl), 0
        inc hl
        ld a, (hl)
        ld (resume_a), a
        ld (hl), 0
        pop hl
        ld a, h
        cp 0xF0
        jp nc, fail_sp
        ld (resume_sp), hl
        ld a, c
        ld (resume_bbr), a
        ; Choose the return tail. A syscall always resumes with EI and
        ; RET. An interrupt keeps the saved IFF and uses RETI.
        ld a, (resume_ret)
        or a
        jr nz, tr_syscall
        ld hl, (pxCurrentTCB)
        ld de, TCB_FRAME + 18
        add hl, de
        ld a, (hl)
        and 0x04
        jr z, tr_int_di
        ld hl, r_tail_reti_ei
        jr tr_set_tail
tr_int_di:
        ld hl, r_tail_reti_di
        jr tr_set_tail
tr_syscall:
        ld hl, r_tail_ret_ei
tr_set_tail:
        ld (resume_tail), hl
        ; Patch the saved A when a syscall result is pending.
        ld a, (resume_ret)
        or a
        jr z, tr_no_patch
        ld hl, (pxCurrentTCB)
        ld de, TCB_FRAME + FRAME_A
        add hl, de
        ld a, (resume_a)
        ld (hl), a
tr_no_patch:
        xor a
        ld (in_kernel), a
        ; The slot is the restore stack. The last word is the task AF,
        ; so its flags survive the flag-neutral tail below.
        ld hl, (pxCurrentTCB)
        ld de, TCB_FRAME
        add hl, de
        ld sp, hl
        ; The kernel owns the vector page. A task LD I,A does not stick
        ; past the next kernel enable. This store repairs the resume.
        ld a, 0xFF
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
        pop af
        ; All task registers are live. Save the three the map needs,
        ; then hand the tail a flag-neutral jump.
        ld (resume_a), a
        ld (resume_bc), bc
        ld (resume_hl), hl
        ; Restore IL while A is still scratch.
        ld a, 0xE0
        out0 (IL), a
        ld a, (resume_bbr)
        ld c, a
        ld hl, (resume_sp)

task_bbr_task:
        ; Scheduler BBR write 2 of 2. Map the task. The next
        ; instruction sets the task SP to the return PC.
        out0 (BBR), c
        ld sp, hl
        ld a, (resume_a)
        ld bc, (resume_bc)
        ld hl, (resume_tail)
        jp (hl)

; The four tails. Each restores the last register and ends the thread.
; No instruction here touches F: the task's flags are already live.
r_tail_ret_ei:
        ld hl, (resume_hl)
        IF HOST_BUILD
        out (PORT_HOLD), a
        ENDIF
task_resume_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        ret

r_tail_reti_ei:
        ld hl, (resume_hl)
        IF HOST_BUILD
        out (PORT_HOLD), a
        ENDIF
resume_iret_ei:
        ; Flag-plus-stack before enable (N1).
        ei
        reti

r_tail_ret_di:
        ld hl, (resume_hl)
        ret

r_tail_reti_di:
        ld hl, (resume_hl)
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
        ld (hl+), e
        ld (hl), d
        ld a, e
        ld (bc+), a
        ld a, d
        ld (bc), a
        inc (iy+LIST_COUNT)
        ret nz
        inc (iy+LIST_COUNT+1)
        ret

; spur_isr. Spurious vector stub. Counts the hit and returns. Call.
; Hardware interrupt on an unclaimed vector. Return. reti, IFF as saved.
; Clobber. None.
spur_isr:
        push af
        push hl
        ld hl, spur_hits
        inc (hl)
        jr nz, spur_kept
        inc hl
        inc (hl)
spur_kept:
        pop hl
        pop af
        IF HOST_BUILD
        out (PORT_HOLD), a
        ENDIF
        push af
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        pop af
        ; Flag-plus-stack before enable (N1).
        ei
        reti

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
        ld (hl+), e
        ld (hl), d
        ld a, (q_tail)
        inc a
        and 1
        ld (q_tail), a
        ld hl, q_count
        inc (hl)
        ret

; dequeue_waiter. Oldest queued caller becomes disk_waiter. Advances the
; head the same masked way. The slot is cleared. A retired TCB is not
; still queued. Call. Queue nonempty. Return. disk_waiter set.
; Clobber. AF, DE, HL.
dequeue_waiter:
        ld a, (q_head)
        ld hl, q_waiters
        add a, a
        ld e, a
        ld d, 0
        add hl, de
        ld e, (hl)
        ld (hl), 0
        inc hl
        ld d, (hl)
        ld (hl), 0
        ld (disk_waiter), de
        ld a, (q_head)
        inc a
        and 1
        ld (q_head), a
        ld hl, q_count
        dec (hl)
        ret

; refuse_a. Fail-closed syscall refusal. A privileged or unknown call
; from a caller that does not hold the privilege resumes that caller
; with A = 0xFF; the machine keeps running. Call. Enabled dispatch.
; Return. Never; ends in task_resume.
refuse_a:
        ld a, 0xFF
        jp return_a

; fault_task. Contain a task fault. Records the current task's bank for
; the disk reaper, clears its port and chain claims, blocks it, and
; reschedules. The shell, the disk thread, and idle keep running. Only
; a kernel canary, an empty ready set, a blocked TCB on a ready list,
; or a kernel-mode syscall still reaches nu_fail.
; Call. IFF may be either, in_kernel may be either, BBR may be any
; bank, and SP may be invalid. Return. Never.
fault_task:
        di
        IF PRODUCT
        ld a, BBR_SHELL
        ELSE
        ld a, BBR_SYSTEM
        ENDIF
        out0 (BBR), a
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a
        ld hl, (pxCurrentTCB)
        inc hl
        inc hl
        ld a, (hl)
        call reap_add
        IF PRODUCT
        call kill_clear_have
        ld hl, (pxCurrentTCB)
        call port_clear_hl
        ENDIF
        ld hl, (pxCurrentTCB)
        push hl
        pop ix
        call detach_chains
        call mark_blocked
        jp nu_decision

; fail_sp. A task SP reached common memory. Kills only that task.
fail_sp:
        jp fault_task

; entry_code_end. End of the nucleus code region marker for the map.
entry_code_end:

pxCurrentTCB:   defw 0
in_kernel:      defb 0
waiter_dead:    defb 0
nest_depth:     defb 0
entry_kind:     defb 0
canary_expect:  defb 0
ovf_ok:         defb 0
resume_ret:     defb 0
resume_a:       defb 0
resume_bbr:     defb 0
resume_sp:      defw 0
resume_bc:      defw 0
resume_hl:      defw 0
resume_tail:    defw 0
entry_sp:       defw 0
entry_bbr:      defb 0
spur_hits:      defw 0
asci0_rx_wake:  defb 0
asci1_rx_wake:  defb 0
; One byte per ASCI port. 1 while BIOS READER or BDOS 3 is waiting.
; port_turn delivers that byte without the Ctrl-\ check and clears it.
con_rdr:        defs 2, 0
svc_slot:       defb 0
svc_port:       defb 0
svc_arg:        defb 0
; D-sink. The syscall entry stores DE at svc_arg, so the caller's D
; lands here. It must stay a plain pad: anything named here is
; rewritten by every syscall.
                defb 0

write_hits:     defb 0

; Disk queue and serial waiter words are system-bank addresses
; in z180.inc. They are not in common memory.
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
