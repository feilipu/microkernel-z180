; tests/kernel/interrupt/image/proof.asm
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
; Frozen proof fixture for kernel-interrupt.
; Kernel-mode interrupt entry proof. Enter at start; proof runs from
; proof_main. The shipped entry is src/kernel/nucleus.asm (kmode_entry).
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for the increment-4 kernel-mode interrupt entry.
;
; Three tests, plus the design's thousand-byte lost wakeup:
;   A  serial interrupt inside the scheduler decision. Task SP stays.
;   B  serial interrupt between the PRT clear and the enable. Task SP stays.
;   WAKE  one thousand bytes planted in the block window. Each recheck of
;        asci0_rx_wake sees the byte, and the task SP stays.
;   C  PRT at ten times the 256 Hz tick, both ASCI ports flooded.
;        Zero overruns, zero corruption, canary intact.
;
; The stock +scz180 preamble is not linked. This image writes CBAR = 0xF0.
; Gaps: docs/z88dk-additions.md preamble-mmu, preamble-timer,
; preamble-device-init.
; Clock and baud init beyond the interrupt sources belong to increment 1.

        INCLUDE "z180.inc"

        SECTION code_reset
        ORG 0

start:
        di
        ld a, IO_BASE
        out0 (ICR_RESET), a
        ld a, 0xF0
        out0 (CBAR), a
        xor a
        out0 (BBR), a
        ; Copy common into physical 0xFF000 before any fetch from it.
        ; The loop stays below 0xF000. Host proofs leave MK_SEAL unset.
        xor a
        out0 (CBR), a
        ld hl, CA1_ORIGIN
        ld bc, 0x1000
copy_ca1:
        ld a, (hl)
        ld e, a
        ld a, 0xF0
        out0 (CBR), a
        ld a, e
        ld (hl), a
        xor a
        out0 (CBR), a
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, copy_ca1
        ld a, 0xF0
        out0 (CBR), a
        ld sp, STACK_TOP
        ld a, 0xFF
        ld i, a
        ld a, 0xE0
        out0 (IL), a
        im 2
        jp proof_main

        SECTION bss_bank0
        ORG TCB1

        defs 4

        SECTION code_common
        ORG CA1_ORIGIN

        INCLUDE "entry.asm"

proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a

        ld a, CNTLA_8N2
        out0 (CNTLA0), a
        out0 (CNTLA1), a
        ld a, CNTLB_SS_DIV_2
        out0 (CNTLB0), a
        out0 (CNTLB1), a
        ld a, STAT_RIE
        out0 (STAT0), a
        out0 (STAT1), a

        ; Ten times the 256 Hz tick. Reload 719, PRT input PHI/20.
        ld a, PRT_RELOAD & 0xFF
        out0 (RLDR0L), a
        ld a, PRT_RELOAD / 256
        out0 (RLDR0H), a
        ld a, TCR_RUN
        out0 (TCR), a

        ld a, BBR_A
        out0 (BBR), a
        ld a, CANARY_TASK
        ld (TASK_CANARY), a

        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld hl, TCB1
        ld (pxCurrentTCB), hl
        ld (hl), TASK_STACK_TOP & 0xFF
        inc hl
        ld (hl), TASK_STACK_TOP / 256
        inc hl
        ld (hl), BBR_A
        inc hl
        ld (hl), 0xFF

        ld a, 1
        ld (wake_expect), a
        ld a, PHASE_A
        ld (phase), a
        xor a
        ld (in_kernel), a

        ld a, BBR_A
        out0 (BBR), a
        ld sp, TASK_STACK_TOP
        ; Flag-plus-stack before enable (N1).
        ; SP is the task stack and in_kernel is clear. Kernel enables
        ; have not run; they wait for task_entry_sp and task_entry_flag.
startup_ei:
        ei
        jp task_main

; Called with the kernel stack loaded, in_kernel set, IFF still off.
; Phase A snaps inside the decision, after the enable. Every other
; phase snaps here, before tick_enable, so a plant in that window is
; inside the compared range.
tick_hook:
        ld a, (phase)
        cp PHASE_A
        ret z
        call snap_saved_sp
        ld a, (phase)
        cp PHASE_B
        ret nz
        ld a, 1
        ld (gap_arm), a
        ld a, (pair_done)
        or a
        jr nz, hook_arm_b
        ld a, 1
        ld (pair_done), a
        out (PORT_ARM_PAIR), a
        ret

hook_arm_b:
        ld a, 1
        out (PORT_ARM_B), a
        ret

decision:
        ld a, (phase)
        cp PHASE_A
        jp z, dec_a
        cp PHASE_B
        jp z, dec_b
        cp PHASE_WAKE
        jp z, dec_wake
        cp PHASE_C
        jp z, dec_c
        jp task_resume

dec_a:
        call snap_saved_sp
        ld a, 1
        out (PORT_ARM_A), a
        nop
        call prove_sp_same
        ld hl, a_ok
        call inc32
        jp task_resume

dec_b:
        call prove_sp_same
        ld hl, b_ok
        call inc32
        jp task_resume

; Lost wakeup. The task is marked blocked, a byte is planted, and the
; wake flag is read again before any switch. Kernel-mode entry is what
; lets that ISR store the byte without replacing the task SP.
dec_wake:
        ld hl, WAKE_N
        ld (wake_left), hl
wake_iter:
        xor a
        ld (asci0_rx_wake), a
        ld a, 1
        ld (task_blocked), a
        call snap_saved_sp
        ld a, 1
        out (PORT_ARM_WAKE), a
        nop
        call prove_sp_same
        ld a, (asci0_rx_wake)
        or a
        jp z, fail_wake
        ld a, (wake_expect)
        ld hl, asci0_last
        cp (hl)
        jp nz, fail_wake
        inc a
        ld (wake_expect), a
        xor a
        ld (task_blocked), a
        ld (asci0_rx_wake), a
        ld hl, wake_got
        call inc32
        ld hl, (wake_left)
        dec hl
        ld (wake_left), hl
        ld a, h
        or l
        jr nz, wake_iter
        jp task_resume

dec_c:
        ld b, 32
dec_c_spin:
        nop
        djnz dec_c_spin
        call prove_sp_same
        ld hl, stress_ticks
        call inc32
        ld a, (stress_ticks)
        cp STRESS_TICKS & 0xFF
        jp nz, task_resume
        ld a, (stress_ticks + 1)
        cp STRESS_TICKS / 256
        jp nz, task_resume
        ld a, (stress_ticks + 2)
        or a
        jp nz, task_resume
        ld a, PHASE_DONE
        ld (phase), a
        jp task_resume

; Snapshot the saved task SP, the TCB pointer, and BBR. Kernel-mode
; entry is not allowed to change any of the three.
snap_saved_sp:
        ld hl, (pxCurrentTCB)
        ld (tcb_before), hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld (sp_before), de
        in0 a, (BBR)
        ld (bbr_before), a
        ret

prove_sp_same:
        ld hl, (pxCurrentTCB)
        ld de, (tcb_before)
        or a
        sbc hl, de
        jp nz, fail_tcb
        ld hl, (pxCurrentTCB)
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, d
        cp 0xF0
        jp nc, fail_sp
        ld hl, (sp_before)
        or a
        sbc hl, de
        jp nz, fail_sp
        in0 a, (BBR)
        ld hl, bbr_before
        cp (hl)
        jp nz, fail_bbr
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ret

task_main:
task_a:
        ld a, (a_ok + 1)
        or a
        jr nz, task_to_b
        ld a, (a_ok)
        cp A_N
        jr z, task_to_b
        ld a, 1
        out (PORT_FIRE_TICK), a
        nop
        jp task_a

task_to_b:
        di
        ld a, (a_ok)
        add a, a
        ld hl, kmode_count
        cp (hl)
        jp nz, fail_nest
        ld a, (kmode_count + 1)
        or a
        jp nz, fail_nest
        ld a, (nest_max)
        cp 2
        jp nz, fail_nest
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        call expect_saved_sp
        ld hl, s_a
        call puts
        ld hl, a_ok
        call puthex32
        ld hl, s_sp
        call puts
        ld hl, sp_before
        call puthex16
        ld hl, s_kmode
        call puts
        ld hl, kmode_count
        call puthex32
        ld a, 10
        call putc
        ld a, (rx1_count)
        ld (pair_base), a
        ld a, PHASE_B
        ld (phase), a
        ; Flag-plus-stack before enable (N1).
        ; Back on the task stack, in_kernel clear, after the A proof.
        ; The next kernel enable is tick_enable on the following PRT.
task_b_ei:
        ei
        jp task_b

task_b:
        ld a, (b_ok + 1)
        or a
        jr nz, task_to_wake
        ld a, (b_ok)
        cp B_N
        jr z, task_to_wake
        ld a, 1
        out (PORT_FIRE_TICK), a
        nop
        jp task_b

task_to_wake:
        di
        ld a, (gap_kmode)
        cp B_N
        jp nz, fail_gap
        ld a, (gap_kmode + 1)
        or a
        jp nz, fail_gap
        ld hl, gap_task
        call u32_zero
        jp nz, fail_gap
        ; The first phase-B plant queues ASCI0 and ASCI1 together.
        ; serve drains one source, so ASCI1 strikes at kmode_ei while
        ; the first kmode is still on the kernel stack. rx1 advances
        ; only if that second strike was served and the frame returned.
        ld a, (rx1_count)
        ld hl, pair_base
        cp (hl)
        jp z, fail_nest
        call expect_saved_sp
        ld hl, s_b
        call puts
        ld hl, b_ok
        call puthex32
        ld hl, s_sp
        call puts
        ld hl, sp_before
        call puthex16
        ld hl, s_gapk
        call puts
        ld hl, gap_kmode
        call puthex32
        ld hl, s_gapt
        call puts
        ld hl, gap_task
        call puthex32
        ld a, 10
        call putc
        ld a, PHASE_WAKE
        ld (phase), a
        ; Flag-plus-stack before enable (N1).
        ; Task stack, in_kernel clear. The wake plants run later, inside
        ; the decision, after tick_enable.
task_wake_ei:
        ei
        jp task_wake

task_wake:
        ld a, (wake_got)
        cp WAKE_N & 0xFF
        jr nz, task_wake_fire
        ld a, (wake_got + 1)
        cp WAKE_N / 256
        jr z, task_to_c

task_wake_fire:
        ld a, 1
        out (PORT_FIRE_TICK), a
        nop
        jp task_wake

task_to_c:
        di
        call expect_saved_sp
        ld a, (task_blocked)
        or a
        jp nz, fail_wake
        ld hl, s_wake
        call puts
        ld hl, wake_got
        call puthex32
        ld hl, s_sp
        call puts
        ld hl, sp_before
        call puthex16
        ld a, 10
        call putc
        ld bc, PAT_BC
        ld de, PAT_DE
        ld hl, PAT_HL
        ld ix, PAT_IX
        ld iy, PAT_IY
        exx
        ld bc, PAT_BC2
        ld de, PAT_DE2
        ld hl, PAT_HL2
        exx
        ex af, af'
        ld a, PAT_A2
        ex af, af'
        ld a, PHASE_C
        ld (phase), a
        ld a, 1
        out (PORT_STRESS), a
        ; Flag-plus-stack before enable (N1).
        ; Task stack, in_kernel clear, pattern live. Stress serial and
        ; the 10x PRT start at the out above; this ei is the task.
task_c_ei:
        ei
        jp task_c

task_c:
        ld a, (phase)
        cp PHASE_DONE
        jr z, task_finish
        ld a, c
        cp PAT_C
        jp nz, fail_corrupt
        ld a, b
        cp PAT_B
        jp nz, fail_corrupt
        ld a, e
        cp PAT_E
        jp nz, fail_corrupt
        ld a, d
        cp PAT_D
        jp nz, fail_corrupt
        ld a, l
        cp PAT_L
        jp nz, fail_corrupt
        ld a, h
        cp PAT_H
        jp nz, fail_corrupt
        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        jp task_c

task_finish:
        di
        ld a, c
        cp PAT_C
        jp nz, fail_corrupt
        ld a, b
        cp PAT_B
        jp nz, fail_corrupt
        ld a, e
        cp PAT_E
        jp nz, fail_corrupt
        ld a, d
        cp PAT_D
        jp nz, fail_corrupt
        ld a, l
        cp PAT_L
        jp nz, fail_corrupt
        ld a, h
        cp PAT_H
        jp nz, fail_corrupt
        exx
        ld a, c
        cp PAT_C2
        jp nz, fail_corrupt
        ld a, b
        cp PAT_B2
        jp nz, fail_corrupt
        ld a, e
        cp PAT_E2
        jp nz, fail_corrupt
        ld a, d
        cp PAT_D2
        jp nz, fail_corrupt
        ld a, l
        cp PAT_L2
        jp nz, fail_corrupt
        ld a, h
        cp PAT_H2
        jp nz, fail_corrupt
        exx
        ex af, af'
        cp PAT_A2
        jp nz, fail_corrupt
        ex af, af'
        ld (pat_ix), ix
        ld (pat_iy), iy
        ld hl, (pat_ix)
        ld de, PAT_IX
        or a
        sbc hl, de
        jp nz, fail_corrupt
        ld hl, (pat_iy)
        ld de, PAT_IY
        or a
        sbc hl, de
        jp nz, fail_corrupt
        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ld hl, ovrn0_count
        call u32_zero
        jp nz, fail_ovrn
        ld hl, ovrn1_count
        call u32_zero
        jp nz, fail_ovrn
        ld a, (spur_hits)
        or a
        jp nz, fail_spur
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld hl, (pxCurrentTCB)
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld (sp_before), de
        ld a, d
        cp 0xEE
        jp nz, fail_sp
        ld a, e
        cp 0x80
        jp c, fail_sp
        ld a, BBR_A
        out0 (BBR), a
        ld hl, s_c
        call puts
        ld hl, stress_ticks
        call puthex32
        ld hl, s_rx0
        call puts
        ld hl, rx0_count
        call puthex32
        ld hl, s_rx1
        call puts
        ld hl, rx1_count
        call puthex32
        ld hl, s_ov
        call puts
        ld hl, ovrn0_count
        call puthex32
        ld hl, s_nest
        call puts
        ld a, (nest_max)
        call puthex8
        ld hl, s_kmode
        call puts
        ld hl, kmode_count
        call puthex32
        ld a, 10
        call putc
        ld hl, s_pass
        call puts
        jp proof_stop

; Z if the saved SP is the task frame and not a kernel address.
expect_saved_sp:
        ld hl, (sp_before)
        ld de, SAVED_SP
        or a
        sbc hl, de
        jp nz, fail_sp
        ret

; Z if the 4 bytes at HL are zero. Preserves HL.
u32_zero:
        push hl
        push bc
        ld b, 4
        xor a
u32_zero_loop:
        or (hl)
        inc hl
        djnz u32_zero_loop
        pop bc
        pop hl
        ret

fail_canary_task:
        ld hl, s_canary_task
        jp fail_msg

fail_canary_kernel:
        ld hl, s_canary_kernel
        jp fail_msg

fail_sp:
        ld hl, s_spbad
        jp fail_msg

fail_flag:
        ld hl, s_flag
        jp fail_msg

fail_gap:
        ld hl, s_gap
        jp fail_msg

fail_wake:
        ld hl, s_wakebad
        jp fail_msg

fail_nest:
        ld hl, s_nestbad
        jp fail_msg

fail_tcb:
        ld hl, s_tcb
        jp fail_msg

fail_bbr:
        ld hl, s_bbr
        jp fail_msg

fail_corrupt:
        ld hl, s_corrupt
        jp fail_msg

fail_ovrn:
        ld hl, s_ovrn
        jp fail_msg

fail_spur:
        ld hl, s_spur
        jp fail_msg

fail_msg:
        di
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP
        push hl
        ld hl, s_fail
        call puts
        pop hl
        call puts
        ld a, 10
        call putc
        jp proof_stop

puts:
        ld a, (hl)
        or a
        ret z
        call putc
        inc hl
        jr puts

putc:
        out (TDR0), a
        ret

puthex32:
        inc hl
        inc hl
        inc hl
        ld b, 4
puthex32_loop:
        ld a, (hl)
        call puthex8
        dec hl
        djnz puthex32_loop
        ret

puthex16:
        inc hl
        ld a, (hl)
        call puthex8
        dec hl
        ld a, (hl)
        jp puthex8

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
        add a, 0x30
        cp 0x3A
        jr c, putc
        add a, 7
        jr putc

proof_stop:
        di
proof_done:
        halt

s_a:            defm "A PASS COUNT="
                defb 0
s_b:            defm "B PASS COUNT="
                defb 0
s_wake:         defm "WAKE PASS COUNT="
                defb 0
s_c:            defm "C PASS TICKS="
                defb 0
s_sp:           defm " SP="
                defb 0
s_kmode:        defm " KMODE="
                defb 0
s_gapk:         defm " GAP_KMODE="
                defb 0
s_gapt:         defm " GAP_TASK="
                defb 0
s_rx0:          defm " RX0="
                defb 0
s_rx1:          defm " RX1="
                defb 0
s_ov:           defm " OVRN="
                defb 0
s_nest:         defm " NEST="
                defb 0
s_pass:         defm "PASS"
                defb 10, 0
s_fail:         defm "FAIL "
                defb 0
s_canary_task:  defm "CANARY=40 TASK"
                defb 0
s_canary_kernel: defm "CANARY=40 KERNEL"
                defb 0
s_spbad:        defm "SP"
                defb 0
s_flag:         defm "FLAG"
                defb 0
s_gap:          defm "GAP"
                defb 0
s_wakebad:      defm "WAKE"
                defb 0
s_nestbad:      defm "NEST"
                defb 0
s_tcb:          defm "TCB"
                defb 0
s_bbr:          defm "BBR"
                defb 0
s_corrupt:      defm "CORRUPT"
                defb 0
s_ovrn:         defm "OVRN"
                defb 0
s_spur:         defm "SPUR"
                defb 0

phase:          defb 0
wake_expect:    defb 0
bbr_before:     defb 0
sp_before:      defw 0
tcb_before:     defw 0
wake_left:      defw 0
a_ok:           defb 0, 0, 0, 0
b_ok:           defb 0, 0, 0, 0
wake_got:       defb 0, 0, 0, 0
stress_ticks:   defb 0, 0, 0, 0
pat_ix:         defw 0
pat_iy:         defw 0

common_code_end:
        SECTION data_canary
        ORG KERNEL_CANARY

        defb CANARY_KERNEL

        SECTION code_vectors
        ORG VEC_BASE

        defw spur_isr
        defw spur_isr
        defw prt0_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw asci0_isr
        defw asci1_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
