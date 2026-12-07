; tests/kernel/switch/image/switch.asm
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
; The switch under proof. Assembled with proof.asm; see its entry note.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Cooperative register switch for increment 3.
;
; Included by proof.asm. It lives in Common Area 1.
;
; Save image, FreeRTOS Z180 port order:
;   AF, IFF (from ld a,i / push af), BC, DE, HL,
;   AF', BC', DE', HL', IX, IY.
; The yield restore ends in ret. The planted ISR ends in reti.
;
; TCB, in BANK_0, pxCurrentTCB pointing at it from common memory:
;   +0 SP word, +2 BBR byte, +3 I byte.
;
; Two scheduler writes of BBR, and no others:
;   yield_bbr_system  maps BANK_0. SP is in HL across that out0.
;   yield_bbr_task    maps the next task. SP is in HL across that out0.
; No push, call, or ld sp sits between either out0 and the ld sp that
; follows it.
;
; N1 / increment 4 flag protocol: load the kernel stack, then set
; in_kernel, and only then is an ei possible. The only ei on this path
; is yield_tail_ei, after both of those stores. The kernel-mode stub
; (increment 4, stubbed here) is taken when in_kernel is already set:
; push, serve, return. It does not write a TCB and it does not write BBR.

yield:
        push af
        ld a, i
        di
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

        ; Task canary, while this bank is still mapped, before BBR changes.
        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task

        ; Hold the task SP in HL. B and C hold I and BBR.
        ld hl, 0
        add hl, sp
        in0 a, (BBR)
        ld c, a
        ld a, i
        ld b, a

yield_bbr_system:
        ; Scheduler BBR write 1 of 2. Map BANK_0. SP stays in HL.
        ld a, BBR_SYSTEM
        out0 (BBR), a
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

yield_kernel_sp:
        ; Kernel stack first, then the flag. Interrupts are still off.
        ld sp, STACK_TOP
        ld a, 1
yield_flag_set:
        ld (in_kernel), a

        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel

        ; The other of the two tasks. BANK_0 is mapped, so the TCBs are real.
        ; TCB1 is 0x0200 and TCB2 is 0x0204, so the low byte names the
        ; task that is running. The other one is the resume target.
        ld a, (pxCurrentTCB)
        cp TCB2 & 0xFF
        jr z, yield_to_a
        ld hl, TCB2
        jr yield_have

yield_to_a:
        ld hl, TCB1
yield_have:
        ld (pxCurrentTCB), hl
        ld hl, yield_count
        call inc32

switch_restore:
        ld hl, (pxCurrentTCB)
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld c, (hl)
        inc hl
        ld b, (hl)
        ex de, hl

yield_bbr_task:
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

        ; Tail. in_kernel is still 1. Arm the plant, then enable.
        ; A task that saved IFF clear skips the enable and the wait.
        ld a, 1
        ld (tail_arm), a
        out (PORT_TAIL), a
        pop af
        jp po, yield_iff_off

yield_tail_ei:
        ; The switch is done. Task stack, registers restored except the
        ; real AF still under SP, in_kernel still 1. A strike takes the
        ; stub: push AF/HL, clear tail_arm, ei/reti. It does not save a
        ; TCB and it does not write BBR. The first load may still see
        ; the old flag; the loop reads it again after the stub returns.
        ei
yield_tail_wait:
        ld a, (tail_arm)
        or a
        jr nz, yield_tail_wait

yield_iff_off:
        pop af
yield_ret:
        ret

; Increment 4 kernel-mode entry, stubbed. Hardware has pushed PC and
; cleared IFF. The current stack is the kernel stack during a decision
; and the task stack during the switch tail. Either way: do not treat
; it as a task, do not store SP, do not write BBR.
kernel_mode_isr:
        push af
        push hl
        ld a, (in_kernel)
        or a
        jr z, isr_from_task
        ld hl, tail_hits
        call inc32
        jr isr_count_done

isr_from_task:
        ld hl, task_entry_hits
        call inc32
isr_count_done:
        ; System bank during the decision is the kernel's own map.
        ; Only the armed switch tail is required to be in the task bank.
        ld a, (tail_arm)
        or a
        jr z, isr_clear_tail
        in0 a, (BBR)
        cp BBR_SYSTEM
        jr nz, isr_clear_tail
        ld hl, bad_bbr
        inc (hl)
isr_clear_tail:
        xor a
        ld (tail_arm), a
        pop hl
        pop af
        ei
        reti

; HL = first byte of a 4-byte little-endian counter.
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
        ld a, (spur_hits)
        inc a
        ld (spur_hits), a
        pop af
        ei
        reti

pxCurrentTCB:   defw 0
in_kernel:      defb 0
tail_arm:       defb 0
yield_count:    defb 0, 0, 0, 0
tail_hits:      defb 0, 0, 0, 0
task_entry_hits: defb 0, 0, 0, 0
bad_bbr:        defb 0
spur_hits:      defb 0
