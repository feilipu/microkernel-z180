; tests/io/console/image/proof.asm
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
; Frozen proof fixture for io-console.
; Blocking console proof. Enter at start; proof runs from proof_main.
; The shipped console is src/kernel/nucleus.asm (sys_conin/sys_conout).
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Host proof for the increment-6 blocking console.
;
; Task A (bank 0x90) blocks in CONIN on ASCI0 and prints the byte.
; Task B (bank 0xA0) polls CONST on ASCI1 and yields when the ring is
; empty. Idle HALTs at priority 0. The rings and the ASCI top half are
; the shipped driver, included from the adapted fragment.
;
; Phase order: thirty-two empty CONST yields, a thousand lost-wakeup
; injections inside the block window, the typed line (real sleeps),
; then a paced ASCI0 flood while ASCI1 keeps receiving.

        INCLUDE "z180.inc"

        ; BANK_0 lists and TCBs are bss_bank0. The rings are their own
        ; sections. Common code starts at 0xF380. The stitch zero-fills
        ; the holes. It does not choose these origins.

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

        SECTION data_asci0_rx
        ORG CA1_ORIGIN

asci0RxBuffer:  defs 0x100, 0

        SECTION data_asci0_tx
        ORG CA1_ORIGIN + 0x100

asci0TxBuffer:  defs 0x080, 0

        SECTION data_asci1_rx
        ORG CA1_ORIGIN + 0x200

asci1RxBuffer:  defs 0x100, 0

        SECTION data_asci1_tx
        ORG CA1_ORIGIN + 0x300

asci1TxBuffer:  defs 0x080, 0

        SECTION code_common
        ORG CA1_ORIGIN + 0x380

        INCLUDE "asci.inc"
        INCLUDE "nucleus.asm"

proof_main:
        ld a, CANARY_KERNEL
        ld (KERNEL_CANARY), a
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld sp, STACK_TOP

        ; IFF is off. push_di / pop_ei leave it off.
        call asm_asci0_init
        call asm_asci1_init
        ; Shipped asm_asci1_init programs 9600. The board rate is 115200.
        ld a, 0x01
        out0 (CNTLB1), a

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

        ld hl, b_task
        ld (frame_pc), hl
        ld c, BBR_B
        ld hl, TASK_STACK_TOP
        ld de, TCB_B
        call build_frame
        ld hl, idle_task
        ld (frame_pc), hl
        ld c, BBR_SYSTEM
        ld hl, IDLE_STACK_TOP
        ld de, TCB_IDLE
        call build_frame

        ld a, PRIO_USER
        ld (TCB_A + TCB_PRIO), a
        ld (TCB_B + TCB_PRIO), a
        ld a, PRIO_IDLE
        ld (TCB_IDLE + TCB_PRIO), a

        ; end, A, B. The first decision takes A. Idle stays at priority 0.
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
startup_ei:
        ; in_kernel is clear and SP is bank A's stack. The jp is the
        ; transfer to the task. A strike is an ordinary task entry.
        ei
        jp a_task

; C = bank, HL = stack top, DE = tcb. IFF is off. Pushes a frame whose
; PC is frame_pc and whose saved IFF is enabled.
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
        ld hl, (frame_pc)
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

; Wait until B has yielded on an empty ring, then echo ASCI0.
a_task:
        ld hl, (yield_count)
        ld de, YIELD_NEED
        or a
        sbc hl, de
        jr c, a_task

a_rx:
        ld hl, (a_loops)
        inc hl
        ld (a_loops), hl
        ld c, FN_CONIN
        call syscall
        call check_echo
        ld e, a
        ld c, FN_CONOUT
        call syscall
        ld hl, (echo_i)
        inc hl
        ld (echo_i), hl
        ld de, ECHO_N
        or a
        sbc hl, de
        jp z, a_banner
        ld hl, (echo_i)
        ld de, WAKE_N
        or a
        sbc hl, de
        jr nz, a_flood_phase
        ld a, PHASE_TYPED
        out (PORT_PHASE), a
        jp a_rx

a_flood_phase:
        ld hl, (echo_i)
        ld de, WAKE_N + TYPED_N
        or a
        sbc hl, de
        jp nz, a_rx
        ld a, PHASE_FLOOD
        out (PORT_PHASE), a
        jp a_rx

; A = received byte. echo_i is the index not yet stored.
check_echo:
        push af
        ld hl, (echo_i)
        ld de, WAKE_N
        or a
        sbc hl, de
        jr nc, check_typed
        ld a, (echo_i)
        jr check_cmp

check_typed:
        ld de, TYPED_N
        or a
        sbc hl, de
        jr nc, check_flood
        ld hl, (echo_i)
        ld de, WAKE_N
        or a
        sbc hl, de
        ld de, typed_msg
        add hl, de
        ld a, (hl)
        jr check_cmp

check_flood:
        ld hl, (echo_i)
        ld de, WAKE_N + TYPED_N
        or a
        sbc hl, de
        ld a, l
check_cmp:
        pop bc
        cp b
        jp nz, fail_echo
        ld a, b
        ret

b_task:
        ld hl, (b_loops)
        inc hl
        ld (b_loops), hl
        ld c, FN_CONST
        call syscall
        or a
        jp z, b_task
        jp b_task

idle_task:
        ; The resumed frame may have been built with interrupts enabled.
        ; Enable again so HALT cannot sit with IFF off.
        ; Entering halt is the last step of committing to idle. EI is
        ; immediately before it, so a pending interrupt is the one that
        ; ends this halt. An instruction between them consumes that
        ; interrupt, and halt then waits for another.
        ei
        halt
        jr idle_task

a_banner:
        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_wake
        ld de, wake_got
        call print_w
        ld hl, s_spin
        call puts
        ld a, (spin_bad)
        call puthex8
        ld hl, s_yield
        ld de, yield_count
        call print_w
        ld hl, s_other
        ld de, yield_to_other
        call print_w
        ld a, 10
        call putc

        ld hl, s_ov0
        ld de, ovrn_seen
        call print_w
        ld hl, s_ov1
        ld de, ovrn_seen
        call print_w
        ld hl, s_lat
        call puts
        ld hl, lat_bytes
        ld b, 4
lat_read:
        in a, (PORT_LAT)
        ld (hl), a
        inc hl
        djnz lat_read
        ld hl, lat_bytes
        call puthex32
        ld hl, s_slept
        ld de, slept_n
        call print_w
        ld hl, s_echo
        ld de, echo_i
        call print_w
        ld a, 10
        call putc

        call prove_banner
        ld hl, s_pass
        call puts
        jp proof_stop

prove_banner:
        ld hl, (wake_got)
        ld de, WAKE_N
        or a
        sbc hl, de
        jp nz, fail_wake
        ld hl, (yield_count)
        ld de, YIELD_NEED
        or a
        sbc hl, de
        jp c, fail_yield
        ld hl, (yield_to_other)
        ld a, h
        or l
        jp z, fail_yield
        ld hl, (slept_n)
        ld de, TYPED_N
        or a
        sbc hl, de
        jp c, fail_slept
        ld hl, (echo_i)
        ld de, ECHO_N
        or a
        sbc hl, de
        jp nz, fail_echo
        ld a, (spur_hits)
        or a
        jp nz, fail_spur
        ld a, (spin_bad)
        or a
        jp nz, fail_spin
        ld a, (lat_bytes + 3)
        or a
        jp nz, fail_lat
        ld a, (lat_bytes + 2)
        or a
        ld hl, (lat_bytes)
        or h
        or l
        jp z, fail_lat
        ld a, (lat_bytes + 2)
        cp 2
        jr c, prove_ok
        jp nz, fail_lat
        ld hl, (lat_bytes)
        ld de, TICK_T & 0xFFFF
        or a
        sbc hl, de
        jp nc, fail_lat

prove_ok:
        ret

print_w:
        push de
        call puts
        pop hl
        ld e, (hl)
        inc hl
        ld d, (hl)
        ld a, d
        call puthex8
        ld a, e
        jp puthex8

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

fail_svc:
        ld hl, s_svc
        jp fail_msg

fail_empty:
        ld hl, s_empty
        jp fail_msg

fail_spin:
        ld hl, s_spinbad
        jp fail_msg

fail_echo:
        ld hl, s_echobad
        jp fail_msg

fail_wake:
        ld hl, s_wakebad
        jp fail_msg

fail_yield:
        ld hl, s_yieldbad
        jp fail_msg

fail_slept:
        ld hl, s_sleptbad
        jp fail_msg

fail_lat:
        ld hl, s_latbad
        jp fail_msg

fail_spur:
        ld hl, s_spurbad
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

proof_stop:
        di
        out (PORT_STOP), a
proof_done:
        halt

s_wake:         defm "WAKE="
                defb 0
s_spin:         defm " SPIN="
                defb 0
s_yield:        defm " YIELD="
                defb 0
s_other:        defm " OTHER="
                defb 0
s_ov0:          defm "OV0="
                defb 0
s_ov1:          defm " OV1="
                defb 0
s_lat:          defm " LAT="
                defb 0
s_slept:        defm " SLEPT="
                defb 0
s_echo:         defm " ECHO="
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
s_svc:          defm "SVC"
                defb 0
s_empty:        defm "EMPTY"
                defb 0
s_spinbad:      defm "SPIN"
                defb 0
s_echobad:      defm "ECHO"
                defb 0
s_wakebad:      defm "WAKE"
                defb 0
s_yieldbad:     defm "YIELD"
                defb 0
s_sleptbad:     defm "SLEPT"
                defb 0
s_latbad:       defm "LAT"
                defb 0
s_spurbad:      defm "SPUR"
                defb 0

typed_msg:      defm "Hello from ASCI0."
                defb 10
spin_bad:       defb 0
ovrn_seen:      defw 0
lat_bytes:      defb 0, 0, 0, 0
frame_top:      defw 0
frame_tcb:      defw 0
frame_ksp:      defw 0
frame_sp:       defw 0
frame_pc:       defw 0
frame_bbr:      defb 0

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
