; tests/kernel/tick/image/proof.asm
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
; PRT0 tick and ready-list proof. Enter at start; proof runs from
; proof_main. The shipped tick is src/kernel/nucleus.asm (tick_flag,
; nu_decision).
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for the increment-5 preemptive tick.
;
; PRT0 at 256 Hz (reload 7199). Two banks spin on a counter in common
; code. The ready lists live in BANK_0. The tick prologue clears the
; timer, loads the kernel stack, sets in_kernel, and only then enables
; interrupts. The decision runs with interrupts on and returns with RETI.
;
; The stock +scz180 preamble is not linked. This image writes CBAR = 0xF0.
; Gaps: docs/z88dk-additions.md preamble-mmu, preamble-timer,
; preamble-device-init.
; Fallback (fewer ready lists, same List_t) is documented in z180.inc and
; is not used: READY_LISTS stays 4.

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
        ORG READY0

        defs (TCB_IDLE + TCB_BYTES) - READY0

        SECTION code_common
        ORG CA1_ORIGIN

        INCLUDE "tick.asm"

proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP

        ld a, CNTLA_8N2
        out0 (CNTLA0), a
        out0 (CNTLA1), a
        ld a, CNTLB_SS_DIV_2
        out0 (CNTLB0), a
        out0 (CNTLB1), a
        ld a, STAT_RIE
        out0 (STAT0), a
        out0 (STAT1), a

        ld a, PRT_RELOAD & 0xFF
        out0 (RLDR0L), a
        ld a, PRT_RELOAD / 256
        out0 (RLDR0H), a
        ld a, TCR_RUN
        out0 (TCR), a

        ld ix, READY0
        call list_init
        ld ix, READY1
        call list_init
        ld ix, READY2
        call list_init
        ld ix, READY3
        call list_init

        ld hl, TCB_A
        ld (hl), TASK_STACK_TOP & 0xFF
        inc hl
        ld (hl), TASK_STACK_TOP / 256
        inc hl
        ld (hl), BBR_A
        inc hl
        ld (hl), 0xFF

        ld c, BBR_B
        ld hl, TASK_STACK_TOP
        ld de, TCB_B
        call build_frame
        ld c, BBR_SYSTEM
        ld hl, IDLE_STACK_TOP
        ld de, TCB_IDLE
        call build_frame

        ld a, PRIO_USER
        ld (TCB_A + TCB_PRIO), a
        ld (TCB_B + TCB_PRIO), a
        ld a, PRIO_IDLE
        ld (TCB_IDLE + TCB_PRIO), a

        ; vListInsertEnd of A, then B, with pxIndex on the end marker.
        ; The ring is end, A, B. The first decision takes A.
        ld iy, READY1
        ld ix, TCB_A_ITEM
        ld de, TCB_A
        call insert_end
        ld iy, READY1
        ld ix, TCB_B_ITEM
        ld de, TCB_B
        call insert_end
        ld iy, READY0
        ld ix, TCB_IDLE_ITEM
        ld de, TCB_IDLE
        call insert_end

        ld hl, TCB_A
        ld (pxCurrentTCB), hl
        xor a
        ld (in_kernel), a

        ld a, BBR_A
        out0 (BBR), a
        ld sp, TASK_STACK_TOP
        ld a, CANARY_TASK
        ld (TASK_CANARY), a
        xor a
        out (PORT_FLOOD), a
startup_ei:
        ; in_kernel is clear and SP is bank A's stack. The jp is the
        ; transfer to the task. The first PRT takes task_entry, which
        ; loads the kernel stack and sets in_kernel before it enables.
        ei
        jp task_spin

; C = bank, HL = stack top, DE = tcb. IFF is off. Pushes a RETI frame
; whose PC is task_spin and whose saved IFF is enabled. Bytes 0-3 of
; the TCB are SP, BBR, and I. The list item at byte 6 is left alone.
build_frame:
        ld (frame_top), hl
        ld (frame_tcb), de
        ld hl, 0
        add hl, sp
        ld (frame_ksp), hl
        ld a, c
        ld (frame_bbr), a
        out0 (BBR), a
        ld a, CANARY_TASK
        ld (TASK_CANARY), a
        ld hl, (frame_top)
        ld sp, hl
        ld hl, task_spin
        push hl
        xor a
        push af
        ld a, 0x7F
        inc a
        push af
        xor a
        ld b, 9
build_push:
        push af
        djnz build_push
        ld hl, 0
        add hl, sp
        ld (frame_sp), hl
        ld hl, (frame_ksp)
        ld sp, hl
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld hl, (frame_tcb)
        ld de, (frame_sp)
        ld (hl), e
        inc hl
        ld (hl), d
        inc hl
        ld a, (frame_bbr)
        ld (hl), a
        inc hl
        ld (hl), 0xFF
        ret

task_spin:
        ld a, (done_flag)
        or a
        jp nz, task_finish
        ld hl, COUNTER
        inc (hl)
        jp nz, task_spin
        inc hl
        inc (hl)
        jp nz, task_spin
        inc hl
        inc (hl)
        jp nz, task_spin
        inc hl
        inc (hl)
        jp task_spin

task_finish:
        di
        out (PORT_STOP), a
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a

        ld a, BBR_A
        ld de, copy_c0
        call copy_bank
        ld a, BBR_B
        ld de, copy_c1
        call copy_bank
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel

        ld hl, off_bytes
        ld b, 4
read_off:
        in a, (PORT_WORST)
        ld (hl), a
        inc hl
        djnz read_off

        ld hl, s_c0
        ld de, copy_c0
        call print_kv
        ld hl, s_c1
        ld de, copy_c1
        call print_kv
        ld hl, s_idle
        ld de, idle_runs
        call print_kv
        ld a, 10
        call putc

        ld hl, s_rx0
        ld de, rx0_count
        call print_kv
        ld hl, s_rx1
        ld de, rx1_count
        call print_kv
        ld hl, s_ov0
        ld de, ovrn0_count
        call print_kv
        ld hl, s_ov1
        ld de, ovrn1_count
        call print_kv
        ld a, 10
        call putc

        ld hl, s_ticks
        ld de, tick_count
        call print_kv
        ld hl, s_runa
        ld de, runs_a
        call print_kv
        ld hl, s_runb
        ld de, runs_b
        call print_kv
        ld hl, s_kmode
        ld de, kmode_count
        call print_kv
        ld hl, s_nest
        call puts
        ld a, (nest_max)
        call puthex8
        ld hl, s_lists
        call puts
        ld hl, s_off
        ld de, off_bytes
        call print_kv
        ld a, 10
        call putc

        ld hl, s_nprt
        ld de, nested_prt
        call print_kv
        ld hl, s_spur
        call puts
        ld a, (spur_hits)
        call puthex8
        ld a, 10
        call putc

        ld hl, s_fall
        call puts
        ld a, 10
        call putc

        call prove
        ld hl, s_pass
        call puts
        jp proof_stop

; A = bank, DE = 4-byte destination. Checks the task canary in that bank.
copy_bank:
        out0 (BBR), a
        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task
        ld hl, COUNTER
        ld bc, 4
        ldir
        ret

prove:
        ld a, (off_bytes + 2)
        or a
        jp nz, fail_off
        ld a, (off_bytes + 3)
        or a
        jp nz, fail_off
        ld hl, (off_bytes)
        ld a, h
        or l
        jp z, fail_off
        ld de, CHAR_T
        or a
        sbc hl, de
        jp nc, fail_off

        ld hl, ovrn0_count
        call u32_zero
        jp nz, fail_ovrn
        ld hl, ovrn1_count
        call u32_zero
        jp nz, fail_ovrn
        ld hl, idle_runs
        call u32_zero
        jp nz, fail_idle
        ld hl, nested_prt
        call u32_zero
        jp nz, fail_nprt
        ld hl, kmode_count
        call u32_zero
        jp z, fail_kmode
        ld hl, runs_a
        call u32_zero
        jp z, fail_runs
        ld hl, runs_b
        call u32_zero
        jp z, fail_runs
        ld hl, runs_a
        ld de, runs_b
        call u32_eq
        jp nz, fail_runs
        ld hl, copy_c0
        call u32_zero
        jp z, fail_count
        ld hl, copy_c1
        call u32_zero
        jp z, fail_count

        ld a, (nest_max)
        or a
        jp z, fail_nest
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ld a, (spur_hits)
        or a
        jp nz, fail_spur

        ld a, (tick_count)
        cp PROOF_B0
        jp nz, fail_ticks
        ld a, (tick_count + 1)
        cp PROOF_B1
        jp nz, fail_ticks
        ld a, (tick_count + 2)
        cp PROOF_B2
        jp nz, fail_ticks
        ld a, (tick_count + 3)
        cp PROOF_B3
        jp nz, fail_ticks
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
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

; Z if the 4 bytes at HL and DE match.
u32_eq:
        push bc
        ld b, 4
u32_eq_loop:
        ld a, (de)
        cp (hl)
        jr nz, u32_eq_out
        inc hl
        inc de
        djnz u32_eq_loop

u32_eq_out:
        pop bc
        ret

; HL = label, DE = 4-byte value. Both are consumed.
; puts keeps DE, so the value moves with ex de,hl instead of push/pop.
print_kv:
        call puts
        ex de, hl
        jp puthex32

fail_canary_task:
        ld hl, s_canary_task
        jp fail_msg

fail_canary_kernel:
        ld hl, s_canary_kernel
        jp fail_msg

fail_sp:
        ld hl, s_sp
        jp fail_msg

fail_nest:
        ld hl, s_nestbad
        jp fail_msg

fail_empty:
        ld hl, s_empty
        jp fail_msg

fail_off:
        ld hl, s_offbad
        jp fail_msg

fail_ovrn:
        ld hl, s_ovrn
        jp fail_msg

fail_idle:
        ld hl, s_idlebad
        jp fail_msg

fail_nprt:
        ld hl, s_nprtbad
        jp fail_msg

fail_kmode:
        ld hl, s_kmodebad
        jp fail_msg

fail_runs:
        ld hl, s_runs
        jp fail_msg

fail_count:
        ld hl, s_count
        jp fail_msg

fail_spur:
        ld hl, s_spurbad
        jp fail_msg

fail_ticks:
        ld hl, s_ticksbad
        jp fail_msg

fail_msg:
        di
        out (PORT_STOP), a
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

s_c0:           defm "C0="
                defb 0
s_c1:           defm " C1="
                defb 0
s_idle:         defm " IDLE="
                defb 0
s_rx0:          defm "RX0="
                defb 0
s_rx1:          defm " RX1="
                defb 0
s_ov0:          defm " OV0="
                defb 0
s_ov1:          defm " OV1="
                defb 0
s_ticks:        defm "TICKS="
                defb 0
s_runa:         defm " RUNA="
                defb 0
s_runb:         defm " RUNB="
                defb 0
s_kmode:        defm " KMODE="
                defb 0
s_nest:         defm " NEST="
                defb 0
s_lists:        defm " LISTS=04"
                defb 0
s_off:          defm " OFF="
                defb 0
s_nprt:         defm "NPRT="
                defb 0
s_spur:         defm " SPUR="
                defb 0
s_fall:         defm "FALLBACK=unused"
                defb 0
s_pass:         defm "PASS"
                defb 10, 0
s_fail:         defm "FAIL "
                defb 0
s_canary_task:  defm "CANARY TASK"
                defb 0
s_canary_kernel: defm "CANARY KERNEL"
                defb 0
s_sp:           defm "SP"
                defb 0
s_nestbad:      defm "NEST"
                defb 0
s_empty:        defm "EMPTY"
                defb 0
s_offbad:       defm "OFF"
                defb 0
s_ovrn:         defm "OVRN"
                defb 0
s_idlebad:      defm "IDLE"
                defb 0
s_nprtbad:      defm "NPRT"
                defb 0
s_kmodebad:     defm "KMODE"
                defb 0
s_runs:         defm "RUNS"
                defb 0
s_count:        defm "COUNT"
                defb 0
s_spurbad:      defm "SPUR"
                defb 0
s_ticksbad:     defm "TICKS"
                defb 0

frame_top:      defw 0
frame_tcb:      defw 0
frame_ksp:      defw 0
frame_sp:       defw 0
frame_bbr:      defb 0
copy_c0:        defb 0, 0, 0, 0
copy_c1:        defb 0, 0, 0, 0
off_bytes:      defb 0, 0, 0, 0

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
