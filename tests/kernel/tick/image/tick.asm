; tests/kernel/tick/image/tick.asm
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
; Frozen proof fixture for kernel-tick.
; The tick prologue under proof. Assembled with proof.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; PRT0 tick and kernel entry for increment 5. Included from proof.asm.
; The code lives in Common Area 1. Ready lists and TCB bodies are in
; BANK_0 and are touched only while that bank is mapped.
;
; Register image, FreeRTOS Z180 port order, as in increment 4:
;   AF, synthesized IFF (ld a,0x7F / inc a; ld a,i would see the flag
;   the acknowledge just cleared), BC, DE, HL, AF', BC', DE', HL', IX, IY.
; Hardware has already pushed PC. The stub has already pushed AF.
;
; Tick prologue, in this order: clear PRT0 (the asm_system_tick pair,
; in0 TCR then in0 TMDR0L), load the kernel stack, set in_kernel, and
; only then EI. The ready-list decision runs with interrupts on and
; returns through task_resume, which ends in RETI.
;
; ASCI service follows asm_asci0_interrupt's receive loop: STAT, RDRF,
; RDR, drop an error byte, drain while RDRF. The ring store is a counter
; and asciN_rx_wake. A ten-minute flood does not fit a 256-byte ring.
; The driver's own ei/ret stays in that driver; this top half returns
; through the entry that called it.
;
; Two scheduler writes of BBR, and no others in this file:
;   task_bbr_system  maps BANK_0. The next instruction loads the kernel SP.
;   task_bbr_task    maps the task. The next instruction is ld sp, hl.
; No push, call, or ld sp sits between either out0 and that ld sp.
; Kernel-mode has neither write. The PRT clear is two in0s before the
; bank switch, while the task stack is still the one mapped.
;
; Fallback if the flood budget fails: lower READY_LISTS and keep this
; List_t / ListItem_t. The walk below is the only consumer of the count.

entry_start:

prt0_isr:
        push af
        ld a, SRC_PRT
        jr isr_join

asci0_isr:
        push af
        ld a, SRC_ASCI0
        jr isr_join

asci1_isr:
        push af
        ld a, SRC_ASCI1

isr_join:
        ld (isr_source), a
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

        ld a, (in_kernel)
        or a
        jp nz, kmode_entry

; ----- task entry. Image is on the task stack. -----
task_entry:
        ld a, (TASK_CANARY)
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
        ld a, (isr_source)
        cp SRC_PRT
        jp nz, task_bbr_system

; PRT from a task. Clear, kernel stack, flag, then EI, then the decision.
; The clear is in0 only: the task stack is still mapped, and nothing
; pushes. The bank switch's next instruction is the kernel ld sp.
tick_clear:
        in0 a, (TCR)
        in0 a, (TMDR0L)

task_bbr_system:
        ; Scheduler BBR write 1 of 2. Map BANK_0. SP value stays in HL.
        ld a, BBR_SYSTEM
        out0 (BBR), a
tick_sp:
serial_sp:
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

        ld hl, task_entries
        call inc32

        ld a, 1
tick_flag:
serial_flag:
        ld (in_kernel), a
        ld a, (isr_source)
        cp SRC_PRT
        jp nz, serial_serve

tick_ei:
        ; Kernel stack and in_kernel are committed, and tick_clear has
        ; read TCR. Serial bytes take serial_serve, which stays disabled
        ; until task_resume. decision is ordinary kernel work: a strike
        ; takes kmode and does not write a TCB or BBR. The jp is that
        ; transfer. serial_serve sits between this jp and decision.
        ei
        jp decision

; Serial interrupt of a task. The drain stays disabled: a poll between
; STAT and RDR would let a nested entry consume the byte this loop is
; about to count, and a PRT in that window would nest inside the entry.
; in_kernel is already set, so task_resume enables only after the flag
; is cleared. A byte that arrives during the decision takes kmode.
serial_serve:
        ld c, a
        call serve
        jp task_resume

; ----- kernel-mode. The image was pushed on the kernel stack. -----
kmode_entry:
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld hl, nest_depth
        inc (hl)
        ld a, (hl)
        ld hl, nest_max
        cp (hl)
        jr c, kmode_max_ok
        ld (nest_max), a
kmode_max_ok:
        ld a, (nest_depth)
        cp NEST_LIMIT
        jp nc, fail_nest
        ld hl, kmode_count
        call inc32
        ld a, (isr_source)
        ld c, a
        call serve
        ; Stay disabled through the pop. The kernel stack is 128 bytes
        ; and the decision frame is still under this one. ticks has no
        ; EI-delay, so the enable and RETI are adjacent and PORT_HOLD
        ; drops the one poll between them.
        ld hl, nest_depth
        dec (hl)
        ld a, (hl)
        cp NEST_LIMIT
        jp nc, fail_nest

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

; Highest ready list, then the next owner on that list. Interrupts are
; already on. A serial byte in here takes kmode and does not touch a list.
; Shape: taskSELECT_HIGHEST_PRIORITY_TASK and listGET_OWNER_OF_NEXT_ENTRY.
decision:
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld b, READY_LISTS - 1
        ld iy, READY_TOP
dec_walk:
        ld a, (iy+LIST_COUNT)
        or (iy+LIST_COUNT+1)
        jr nz, dec_hit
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

dec_hit:
        call select_next
        ld (pxCurrentTCB), hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, d
        cp 0xF0
        jp nc, fail_sp
        ld a, (pxCurrentTCB)
        cp TCB_A & 0xFF
        jr z, dec_user_a
        cp TCB_B & 0xFF
        jr z, dec_user_b
        ld hl, idle_runs
        call inc32
        jr dec_counted

dec_user_a:
        ld hl, runs_a
        call inc32
        jr dec_counted

dec_user_b:
        ld hl, runs_b
        call inc32
dec_counted:
        ld hl, tick_count
        call inc32
        ld a, (tick_count)
        cp PROOF_B0
        jp nz, task_resume
        ld a, (tick_count+1)
        cp PROOF_B1
        jp nz, task_resume
        ld a, (tick_count+2)
        cp PROOF_B2
        jp nz, task_resume
        ld a, (tick_count+3)
        cp PROOF_B3
        jp nz, task_resume
        ld a, 1
        ld (done_flag), a
        jp task_resume

; IY = list. Returns the next owner in HL and stores pxIndex.
; Skips the end marker, which is what listGET_OWNER_OF_NEXT_ENTRY does.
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

; C = source. Drains that device. Does not switch banks and does not
; touch a TCB. ASCI errors increment the overrun count and clear EFR,
; which is the asm_asci0_interrupt error arm.
serve:
        ld a, c
        cp SRC_ASCI0
        jp z, serve0
        cp SRC_ASCI1
        jp z, serve1
        cp SRC_PRT
        ret nz

serve_prt:
        in0 a, (TCR)
        in0 a, (TMDR0L)
        ld hl, nested_prt
        jp inc32

serve0:
        in0 a, (STAT0)
        ld b, a
        tst STAT_RDRF
        ret z
        in0 a, (RDR0)
        ld d, a
        ld a, b
        and STAT_ERR
        jr nz, serve0_err
        ld a, d
        ld (asci0_last), a
        ld hl, rx0_count
        call inc32
        ld a, 1
        ld (asci0_rx_wake), a
        jr serve0

serve0_err:
        ld hl, ovrn0_count
        call inc32
        in0 a, (CNTLA0)
        and 0xF7
        out0 (CNTLA0), a
        jr serve0

serve1:
        in0 a, (STAT1)
        ld b, a
        tst STAT_RDRF
        ret z
        in0 a, (RDR1)
        ld d, a
        ld a, b
        and STAT_ERR
        jr nz, serve1_err
        ld a, d
        ld (asci1_last), a
        ld hl, rx1_count
        call inc32
        ld a, 1
        ld (asci1_rx_wake), a
        jr serve1

serve1_err:
        ld hl, ovrn1_count
        call inc32
        in0 a, (CNTLA1)
        and 0xF7
        out0 (CNTLA1), a
        jr serve1

; Pop the image, load the task, clear in_kernel, EI, RETI.
; DI is first: the decision and the serial drain return with interrupts on.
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
        ex de, hl
        ld a, h
        cp 0xF0
        jp nc, fail_sp

task_bbr_task:
        ; Scheduler BBR write 2 of 2. Map the task. SP stays in HL.
        ld a, c
        out0 (BBR), a
        ld sp, hl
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
        xor a
        ld (in_kernel), a
        pop af
        out (PORT_HOLD), a
        push af
        ld a, 0xE0
        out0 (IL), a
        pop af
task_resume_ei:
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

; vListInsertEnd. IY = list, IX = item, DE = owner. Init only, IFF off.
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

; HL = first byte of a 4-byte little-endian counter. Preserves HL and BC.
inc32:
        push hl
        push bc
        ld b, 4
inc32_loop:
        inc (hl)
        jr nz, inc32_done
        inc hl
        djnz inc32_loop

inc32_done:
        pop bc
        pop hl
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
nest_max:       defb 0
isr_source:     defb 0
done_flag:      defb 0
asci0_rx_wake:  defb 0
asci1_rx_wake:  defb 0
asci0_last:     defb 0
asci1_last:     defb 0
spur_hits:      defb 0

tick_count:     defb 0, 0, 0, 0
runs_a:         defb 0, 0, 0, 0
runs_b:         defb 0, 0, 0, 0
idle_runs:      defb 0, 0, 0, 0
task_entries:   defb 0, 0, 0, 0
kmode_count:    defb 0, 0, 0, 0
nested_prt:     defb 0, 0, 0, 0
rx0_count:      defb 0, 0, 0, 0
rx1_count:      defb 0, 0, 0, 0
ovrn0_count:    defb 0, 0, 0, 0
ovrn1_count:    defb 0, 0, 0, 0

entry_end:
