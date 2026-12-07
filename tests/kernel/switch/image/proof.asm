; tests/kernel/switch/image/proof.asm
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
; Frozen proof fixture for kernel-switch.
; Cooperative register switch proof. Enter at start; the proof runs from
; proof_main. The shipped switch is src/kernel/nucleus.asm (task_resume).
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for the increment-3 cooperative switch.
;
; The stock +scz180 preamble, page-zero CRT, and buffered ASCI driver are
; not linked. That preamble writes CBAR = 0xE0, and asm_asci0_putc executes
; ei around the transmit. Gaps: docs/z88dk-additions.md preamble-mmu,
; preamble-timer, preamble-device-init. This image writes CBAR = 0xF0
; and a direct TDR0 byte so the console path does not change IFF.
; Clock, PRT, and ASCI init
; belong to increment 1. The new code is the register switch.
;
; Two banks (BBR 0x90 and 0xA0) share this common-area code. Each dirties
; both register files, IX, IY, and I, yields, and checks them on the way
; back. The switch tail enables interrupts with in_kernel still set, and
; the ticks model plants one interrupt there. A minute of this loop at
; 36.864 MHz is the acceptance run. CHECKS_EACH is the per-task count
; that reaches that budget; host/check.sh measures the T-states.

        INCLUDE "z180.inc"

; Per task, successful register checks required. Tuned so the ticks run
; covers PHI_HZ * 60 T-states. host/check.sh refuses a shorter run.
defc CHECKS_EACH = 230000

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

        ; Real IFF image, so the initial frame's jp po sees a flag byte
        ; this emulator actually produces from ld a,i. Nothing is armed.
        ; ld a,i has to be the instruction after ei: Table 8 copies
        ; IEF1 into P/V, and a sample before that read would clear it.
        ; di closes the observation.
        ei
        ld a, i
        di
        push af
        pop hl
        ld (iff_image), hl

        jp proof_main

        SECTION bss_bank0
        ORG TCB1

        defs (TCB2 + TCB_SIZE) - TCB1

        SECTION code_common
        ORG CA1_ORIGIN

        INCLUDE "switch.asm"

proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a

        ld a, (VEC_A)
        cp kernel_mode_isr & 0xFF
        jp nz, fail_vec
        ld a, (VEC_A + 1)
        cp kernel_mode_isr / 256
        jp nz, fail_vec
        ld a, (VEC_B)
        cp kernel_mode_isr & 0xFF
        jp nz, fail_vec
        ld a, (VEC_B + 1)
        cp kernel_mode_isr / 256
        jp nz, fail_vec

        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld hl, TCB1
        ld de, INIT_SP
        ld a, BBR_A
        ld c, I_A
        call write_tcb
        ld hl, TCB2
        ld de, INIT_SP
        ld a, BBR_B
        ld c, I_B
        call write_tcb

        ld a, BBR_A
        call init_user
        ld a, BBR_B
        call init_user

        ; init_user left a user bank mapped. The TCB bodies are in BANK_0.
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld hl, TCB1
        ld (pxCurrentTCB), hl
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a
        jp switch_restore

; HL = TCB, DE = initial SP, A = BBR, C = I. System bank is mapped.
write_tcb:
        ld (hl), e
        inc hl
        ld (hl), d
        inc hl
        ld (hl), a
        inc hl
        ld (hl), c
        ret

; A = application BBR. Plants the tag, the canary, and the initial frame.
init_user:
        out0 (BBR), a
        ld (PRIV_TAG), a
        xor a
        ld (PRIV_WARM), a
        ld (PRIV_ITER), a
        ld (PRIV_ITER + 1), a
        ld (PRIV_ITER + 2), a
        ld a, CANARY_TASK
        ld (TASK_CANARY), a
        call plant_frame
        ret

; Build the FreeRTOS image, highest address first. Returns nothing.
; SP value left for the TCB is INIT_SP, the address of the planted IY.
plant_frame:
        ld hl, TASK_STACK_TOP
        ld de, task_entry
        call plant_word
        ld de, 0
        call plant_word
        ld de, (iff_image)
        call plant_word
        ld b, 9
plant_zero:
        ld de, 0
        call plant_word
        djnz plant_zero
        ret

; HL = address above the slot, DE = word. HL returns the new SP slot.
plant_word:
        dec hl
        ld (hl), d
        dec hl
        ld (hl), e
        ret

task_entry:
        push hl
        ld hl, PRIV_GOT
        ld (snap_ptr), hl
        pop hl
        call snap_all

        ld hl, 0
        add hl, sp
        ld de, TASK_STACK_TOP
        or a
        sbc hl, de
        jp nz, fail_sp

        call sample_iff
        jp z, fail_iff
        di
        xor a
        ld (in_kernel), a

        ld a, (task_entry_hits)
        or a
        jp nz, fail_task
        ld a, (task_entry_hits + 1)
        or a
        jp nz, fail_task
        ld a, (task_entry_hits + 2)
        or a
        jp nz, fail_task
        ld a, (task_entry_hits + 3)
        or a
        jp nz, fail_task
        ld a, (bad_bbr)
        or a
        jp nz, fail_bbr
        ld a, (spur_hits)
        or a
        jp nz, fail_spur

        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel

        in0 a, (BBR)
        ld hl, PRIV_TAG
        cp (hl)
        jp nz, fail_marker

        ld a, (PRIV_WARM)
        or a
        jr z, task_first
        call regs_match
        jp nz, fail_regs
        call bump_checks
        call both_done
        jr c, task_run
        jp pass_line

task_first:
        ld a, 1
        ld (PRIV_WARM), a

task_run:
        ld hl, PRIV_EXPECT
        ld (snap_ptr), hl
        call load_pattern
        call snap_all
        ; The counter reads above are the critical part (a torn
        ; multi-byte count fails the proof). yield itself samples IFF
        ; and disables for the switch. Nothing is pending: the tail
        ; plant is armed inside yield, after that di. On the hardware
        ; the call retires before a sample, so the return address is
        ; on the stack when a strike can land at yield.
        ei
        call yield
        jp task_entry

; Snapshot 20 image bytes plus I. Preserves every register, including AF.
; snap_ptr is the destination. Stack use is balanced.
snap_all:
        push af
        ld a, i
        ld (snap_i), a
        pop af
        push af
        push bc
        push de
        push hl
        push ix
        push iy
        exx
        ex af, af'
        push af
        push bc
        push de
        push hl
        ld hl, 0
        add hl, sp
        ld de, (snap_ptr)
        ld bc, 20
        ldir
        ld a, (snap_i)
        ld (de), a
        pop hl
        pop de
        pop bc
        pop af
        ex af, af'
        exx
        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ret

; Compare PRIV_GOT to PRIV_EXPECT. NZ and fail_index set on mismatch.
regs_match:
        ld hl, PRIV_EXPECT
        ld de, PRIV_GOT
        ld b, SNAP_BYTES
        ld c, 0
regs_cmp:
        ld a, (de)
        cp (hl)
        jr nz, regs_bad
        inc hl
        inc de
        inc c
        djnz regs_cmp
        xor a
        ret

regs_bad:
        ld a, c
        ld (fail_index), a
        or 1
        ret

; NZ means IFF was clear. Uses A, HL, and a balanced push.
sample_iff:
        ld a, i
        push af
        pop hl
        bit 2, l
        ret

bump_checks:
        in0 a, (BBR)
        cp BBR_A
        ld hl, checks_a
        jr z, bump_have
        ld hl, checks_b
bump_have:
        call inc32
        ret

; CY if either task is still short of CHECKS_EACH.
both_done:
        ld hl, checks_a
        ld de, goal_each
        call u32_lt
        ret c
        ld hl, checks_b
        ld de, goal_each
        call u32_lt
        ret

; CY if the counter at HL is below the counter at DE.
u32_lt:
        push bc
        push hl
        push de
        ld b, 4
        or a
u32_lt_loop:
        ld a, (de)
        ld c, a
        ld a, (hl)
        sbc a, c
        inc hl
        inc de
        djnz u32_lt_loop
        pop de
        pop hl
        pop bc
        ret

; Dirty every register from the per-task iteration, then leave them live.
load_pattern:
        ld hl, PRIV_ITER
        inc (hl)
        jr nz, iter_done
        inc hl
        inc (hl)
        jr nz, iter_done
        inc hl
        inc (hl)
iter_done:
        ld a, (PRIV_ITER + 1)
        or a
        jr nz, no_announce
        ld a, (PRIV_ITER + 2)
        or a
        jr nz, no_announce
        ld a, (PRIV_ITER)
        cp 3
        call c, announce
no_announce:
        call fill_pat
        ld a, (pat_i)
        ld i, a
        ld ix, (pat_ix)
        ld iy, (pat_iy)
        exx
        ld hl, (pat_hl2)
        ld de, (pat_de2)
        ld bc, (pat_bc2)
        ex af, af'
        ld a, (pat_a2)
        or a
        ex af, af'
        exx
        ld hl, (pat_hl)
        ld de, (pat_de)
        ld bc, (pat_bc)
        ld a, (pat_a)
        or a
        ret

; Staging bytes. Register loads read them back, so the formulas stay
; out of the way of the registers they define.
fill_pat:
        ld a, (PRIV_ITER)
        ld (pat_n0), a
        ld a, (PRIV_ITER + 1)
        ld (pat_n1), a
        ld a, (PRIV_ITER + 2)
        ld (pat_n2), a
        ld a, (PRIV_TAG)
        ld (pat_tag), a

        ld a, (pat_n0)
        ld hl, pat_tag
        xor (hl)
        ld (pat_bc), a
        ld a, (pat_n1)
        xor 0x5A
        ld (pat_bc + 1), a

        ld a, (pat_n2)
        ld hl, pat_tag
        xor (hl)
        xor 0xA5
        ld (pat_de), a
        ld a, (pat_n0)
        cpl
        ld (pat_de + 1), a

        ld a, (pat_n1)
        ld (pat_hl), a
        ld a, (pat_n2)
        ld hl, pat_tag
        xor (hl)
        ld (pat_hl + 1), a

        ld a, (pat_tag)
        ld (pat_ix), a
        ld a, (pat_n0)
        ld hl, pat_n1
        xor (hl)
        ld (pat_ix + 1), a

        ld a, (pat_n1)
        ld (pat_iy), a
        ld a, (pat_n2)
        ld (pat_iy + 1), a

        ld a, (pat_n0)
        cpl
        ld (pat_bc2), a
        ld a, (pat_n1)
        cpl
        ld (pat_bc2 + 1), a

        ld a, (pat_n2)
        cpl
        ld (pat_de2), a
        ld a, (pat_tag)
        cpl
        ld (pat_de2 + 1), a

        ld a, (pat_n0)
        ld hl, pat_n2
        xor (hl)
        ld (pat_hl2), a
        ld a, (pat_tag)
        ld (pat_hl2 + 1), a

        ld a, (pat_n0)
        ld hl, pat_n2
        xor (hl)
        ld (pat_a), a
        ld a, (pat_n1)
        ld hl, pat_n0
        xor (hl)
        ld (pat_a2), a

        ld a, (pat_tag)
        cp BBR_A
        ld a, I_A
        jr z, fill_i
        ld a, I_B
fill_i:
        ld (pat_i), a
        ret

announce:
        in0 a, (BBR)
        call puthex8
        ld a, ' '
        call putc
        ld a, (PRIV_ITER + 2)
        call puthex8
        ld a, (PRIV_ITER + 1)
        call puthex8
        ld a, (PRIV_ITER)
        call puthex8
        ld a, 10
        call putc
        ret

; Tail hits must be yield_count + 1 (one plant on the initial restore).
pass_line:
        ld hl, yield_count
        ld de, yield_scratch
        ld bc, 4
        ldir
        ld hl, yield_scratch
        call inc32
        ld hl, tail_hits
        ld de, yield_scratch
        call u32_eq
        jp nz, fail_tail

        ld hl, s_pass
        call puts
        ld hl, s_yields
        call puts
        ld hl, yield_count
        call puthex32
        ld hl, s_tail
        call puts
        ld hl, tail_hits
        call puthex32
        ld hl, s_task
        call puts
        ld hl, task_entry_hits
        call puthex32
        ld hl, s_ok
        call puts
        jp proof_stop

; NZ if the 4 bytes at HL differ from the 4 bytes at DE.
u32_eq:
        push bc
        ld b, 4
u32_eq_loop:
        ld a, (de)
        cp (hl)
        jr nz, u32_eq_no
        inc hl
        inc de
        djnz u32_eq_loop
        pop bc
        xor a
        ret

u32_eq_no:
        pop bc
        or 1
        ret

fail_canary_task:
        ld hl, s_canary_task
        jp fail_msg

fail_canary_kernel:
        ld hl, s_canary_kernel
        jp fail_msg

fail_sp:
        ld hl, s_sp
        jp fail_msg

fail_iff:
        ld hl, s_iff
        jp fail_msg

fail_task:
        ld hl, s_taskbad
        jp fail_msg

fail_bbr:
        ld hl, s_bbr
        jp fail_msg

fail_spur:
        ld hl, s_spur
        jp fail_msg

fail_marker:
        ld hl, s_marker
        jp fail_msg

fail_regs:
        di
        ld sp, STACK_TOP
        ld hl, s_fail
        call puts
        ld hl, s_regs
        call puts
        ld a, (fail_index)
        call puthex8
        ld a, 10
        call putc
        jp proof_stop

fail_vec:
        ld hl, s_vec
        jp fail_msg

fail_tail:
        ld hl, s_tailbad
        jp fail_msg

fail_msg:
        di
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

s_pass:         defm "PASS"
                defb 0
s_yields:       defm " YIELDS="
                defb 0
s_tail:         defm " TAIL="
                defb 0
s_task:         defm " TASK="
                defb 0
s_ok:           defm " CANARY=OK REGS=OK IFF=OK"
                defb 10, 0
s_fail:         defm "FAIL "
                defb 0
s_canary_task:  defm "CANARY=40 TASK"
                defb 0
s_canary_kernel: defm "CANARY=40 KERNEL"
                defb 0
s_sp:           defm "SP"
                defb 0
s_iff:          defm "IFF"
                defb 0
s_taskbad:      defm "TASK"
                defb 0
s_bbr:          defm "BBR"
                defb 0
s_spur:         defm "SPUR"
                defb 0
s_marker:       defm "MARKER"
                defb 0
s_regs:         defm "REGS="
                defb 0
s_vec:          defm "VEC"
                defb 0
s_tailbad:      defm "TAIL"
                defb 0

iff_image:      defw 0
snap_ptr:       defw 0
snap_i:         defb 0
fail_index:     defb 0
checks_a:       defb 0, 0, 0, 0
checks_b:       defb 0, 0, 0, 0
goal_each:      defb CHECKS_EACH & 0xFF
                defb (CHECKS_EACH / 256) & 0xFF
                defb (CHECKS_EACH / 65536) & 0xFF
                defb (CHECKS_EACH / 16777216) & 0xFF
yield_scratch:  defb 0, 0, 0, 0

pat_n0:         defb 0
pat_n1:         defb 0
pat_n2:         defb 0
pat_tag:        defb 0
pat_bc:         defw 0
pat_de:         defw 0
pat_hl:         defw 0
pat_ix:         defw 0
pat_iy:         defw 0
pat_bc2:        defw 0
pat_de2:        defw 0
pat_hl2:        defw 0
pat_a:          defb 0
pat_a2:         defb 0
pat_i:          defb 0

common_code_end:
        SECTION code_vec_a
        ORG VEC_A

        defw kernel_mode_isr

        SECTION code_vec_b
        ORG VEC_B

        defw kernel_mode_isr

        SECTION data_canary
        ORG KERNEL_CANARY

        defb CANARY_KERNEL

        SECTION code_vectors
        ORG VEC_BASE

vec_base:
        defw kernel_mode_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
