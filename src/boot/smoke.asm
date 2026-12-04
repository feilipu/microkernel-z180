; src/boot/smoke.asm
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
; Shipped flash smoke image for the SC131. Programs the clock, MMU, PRT,
; and ASCI0, measures HZ, prints the banner, floods the console, and halts.

;
; Custom startup. The stock +scz180 block is not linked: that block writes
; CBAR = 0xE0 (8 KB common). The +yaz180 block writes CBAR = 0xF0 and
; then CBR = 0. Neither is linked. Gaps: docs/upstream/z88dk-additions.md
; preamble-mmu, preamble-timer, preamble-device-init.
; This image writes CBAR = 0xF0 once.
;
; The smoke image runs from flash. BBR stays 0x00, the reset value.
; Writing the system-bank value 0x80 here would fetch the next instruction
; from RAM and leave the flash. That write belongs to the loader, after the
; checksum. N2.
;
; Common Area 1 is copied into RAM at physical 0xFF000 by toggling CBR,
; because the bank window is flash and cannot hold a bounce buffer.
; The copy loop itself stays below 0xF000, so the CBR writes do not move
; the instruction stream.
;
; Layout of the 4 KB common area:
;   ca1_base .. ca1_data_end-1   counters and read-back
;   ca1_data_end .. STACK_TOP-STACK_BYTES-1
;                                free bytes printed in the banner
;   STACK_TOP-STACK_BYTES .. STACK_TOP-1
;                                stack, SP = 0xFFDE
;   0xFFDE .. 0xFFDF             guard in front of the vector table
;   0xFFE0 .. 0xFFFF             IM2 table, I = 0xFF, IL = 0xE0

        INCLUDE "z180.inc"

        ; HZ math. +scz180 sets __CLIB_OPT_IMATH = 0, so these names are
        ; the Z180 MLT multiply and the small divider and shifter:
        ;   libsrc/math/integer/l_mulu_32_32x32.asm
        ;     -> libsrc/math/integer/z180/l_z180_mulu_32_32x32.asm
        ;   libsrc/math/integer/l_divu_32_32x32.asm
        ;     -> libsrc/math/integer/small/l_small_divu_32_32x32.asm
        ;   libsrc/l/util/5-z80/long/l_lsr_dehl.asm
        ;     -> libsrc/l/util/5-z80/long/small/l_small_lsr_dehl.asm
        EXTERN l_mulu_32_32x32
        EXTERN l_divu_32_32x32
        EXTERN l_lsr_dehl

        ; Flash-resident program. BBR stays 0. This is not BANK_0.
        SECTION code_boot
        ORG 0

; start. Reset entry. Programs ICR/RCR/ITC/OMCR/DCNTL, the doubler, CBAR,
; BBR (N2: left at reset 0x00), CBR, SP, I/IL/IM2, PRT reload, and ASCI0
; 8N2, then runs the self-check, the HZ measurement, the banner, and the
; flood. Call. Hardware reset. Return. Never returns; ends at smoke_done.
start:

        di

        ld a, IO_BASE
        out0 (ICR_RESET), a

        xor a
        out0 (RCR), a
        out0 (ITC), a

        ld a, OMCR_M1E
        out0 (OMCR), a

        ld a, DCNTL_SMOKE
        out0 (DCNTL), a

        ; Doubler is on in this image. Do not burn it until the bench
        ; inventory (docs/bench/bench-inventory.md) has read the part marking.
        ; A 20 MHz part stays at the crystal.

        ld a, CMR_X2
        out0 (CMR), a
        ld a, CCR_XTAL_X2
        out0 (CCR), a

        ld a, 0xF0
        out0 (CBAR), a

        ; N2 guard. Reset already leaves BBR at 0. The write makes
        ; that value explicit for the host check.
        xor a
        out0 (BBR), a

        ld hl, CA1_ORIGIN
        ld bc, 0x1000
; copy_ca1. Common Area 1 copy loop. Bounce-copies 4 KB through CBR so
; common code is in RAM before any fetch from it. Call. HL set, BC holds
; 0x1000. Return. Copied. Clobber. AF, BC, DE, HL.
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

        xor a
        out0 (TCR), a
        ld hl, PRT_RELOAD
        out0 (RLDR0L), l
        out0 (RLDR0H), h
        ld a, TCR_TIE0 | TCR_TDE0
        out0 (TCR), a

        ld a, CNTLA0_RE | CNTLA0_TE | CNTLA0_MODE_8N2
        out0 (CNTLA0), a
        ld a, CNTLB0_SS_DIV_2
        out0 (CNTLB0), a
        ld a, STAT0_RIE
        out0 (STAT0), a

        call math_self_check

        in0 a, (CBAR)
        ld (rb_cbar), a
        in0 a, (CBR)
        ld (rb_cbr), a
        in0 a, (BBR)
        ld (rb_bbr), a
        ld a, i
        ld (rb_i), a
        in0 a, (IL)
        ld (rb_il), a

        ; Vectors, the PRT, and ASCI0 are programmed and SP is set.
        ; The measurement is not a critical section. prt0_isr only
        ; counts and toggles the LED, then ei/reti.
        ei
        ld hl, tick_count

        ; Sync to a tick edge, then count loop passes until the low byte
        ; has advanced MEASURE_TICKS times. LOOP_T is the pass length.
        ld a, (hl)
; sync_ticks. Tick-edge sync. Spins until tick_count advances.
sync_ticks:

        cp (hl)
        jr z, sync_ticks
        ld a, (hl)
        add a, MEASURE_TICKS
        ld (tick_mark), a
        ld hl, tick_mark
        ld bc, 0
        ld de, 0
; meas_loop. Loop-pass counter. Counts 32-bit passes until tick_count has
; advanced MEASURE_TICKS. LOOP_T is the pass length in T-states.
; Call. tick_mark armed. Return. BCDE holds the pass count.
meas_loop:

        xor a
        ld a, e
        add a, 1
        ld e, a
        ld a, d
        adc a, 0
        ld d, a
        ld a, c
        adc a, 0
        ld c, a
        ld a, b
        adc a, 0
        ld b, a
        ld a, (tick_count)
        cp (hl)
        jr z, meas_done
        jp meas_loop
; meas_done. Measurement done. Stores the pass count in iter_save.
meas_done:

        ld a, e
        ld (iter_save), a
        ld a, d
        ld (iter_save+1), a
        ld a, c
        ld (iter_save+2), a
        ld a, b
        ld (iter_save+3), a

        ; dehl = iter_save, dehl' = LOOP_T. Product comes back in dehl.
        ld hl, (iter_save)
        ld de, (iter_save+2)
        exx
        ld hl, LOOP_T
        ld de, 0
        exx
        call l_mulu_32_32x32
        ld a, 6
        call l_lsr_dehl
        ; Divisor is in dehl. Park it, load the numerator, and swap so
        ; dehl is the divisor and dehl' is the dividend.
        push hl
        push de
        exx
        pop de
        pop hl
        ld hl, (hz_num)
        ld de, (hz_num+2)
        exx
        call l_divu_32_32x32
        ld (hz_quot), hl

        call print_banner

        ld a, (tick_count)
        add a, 32
        ld (flood_deadline), a
; flood_wait. 64-byte flood wait. Spins until rx_count reaches FLOOD_N.
; A multi-byte drain can step over 64; at or above is done.
flood_wait:

        ld a, (rx_count)
        cp FLOOD_N
        ; A multi-byte drain can step over 64. At or above is done.
        jr nc, flood_done
        ld a, (tick_count)
        ld hl, flood_deadline
        cp (hl)
        jr nz, flood_wait
; flood_done. Flood complete. Prints the result line and halts.
flood_done:

        call print_result
        jp smoke_done

; 100 / 3 = 33. A wrong divider prints MATH and stops before the banner.
; dehl = 3, dehl' = 100.
; math_self_check. Helper self-check. Verifies the linked multiply,
; shift, and divide helpers before the HZ math trusts them.
; Call. Helpers linked. Return. Checked; MATH printed and stopped on
; 100/3 /= 33. Clobber. AF, BC, DE, HL.
math_self_check:

        ld hl, 100
        ld de, 0
        exx
        ld hl, 3
        ld de, 0
        call l_divu_32_32x32
        ld a, d
        or e
        or h
        jr nz, math_bad
        ld a, l
        cp 33
        ret z
; math_bad. Self-check failed. Prints MATH and stops.
math_bad:

        ld hl, s_math
        call puts
        jp smoke_done

; print_banner. Print the two-line banner: CBAR/CBR/BBR/I/IL/HZ/FREE/
; LED/ITER then OVRN/RX/SUM. Call. rb_* and hz_quot ready. Return. Printed.
; Clobber. AF, BC, DE, HL.
print_banner:

        ld hl, s_cbar
        call puts
        ld a, (rb_cbar)
        call phex8
        ld hl, s_cbr
        call puts
        ld a, (rb_cbr)
        call phex8
        ld hl, s_bbr
        call puts
        ld a, (rb_bbr)
        call phex8
        ld hl, s_i
        call puts
        ld a, (rb_i)
        call phex8
        ld hl, s_il
        call puts
        ld a, (rb_il)
        call phex8
        ld hl, s_hz
        call puts
        ld hl, (hz_quot)
        call pdec16
        ld hl, s_free
        call puts
        ld hl, CA1_FREE
        call pdec16
        ld hl, s_led
        call puts
        ld a, (led_toggles)
        ld l, a
        ld h, 0
        call pdec16
        ld hl, s_iter
        call puts
        ld a, (iter_save+3)
        call phex8
        ld a, (iter_save+2)
        call phex8
        ld a, (iter_save+1)
        call phex8
        ld a, (iter_save)
        call phex8
        ld a, 10
        jp putc

; print_result. Print the flood result line. OVRN/RX/SUM after the drain.
print_result:

        ld hl, s_ovrn
        call puts
        ld hl, (ovrn_count)
        call pdec16
        ld hl, s_rx
        call puts
        ld a, (rx_count)
        ld l, a
        ld h, 0
        call pdec16
        ld hl, s_sum
        call puts
        ld hl, (rx_sum)
        call pdec16
        ld a, 10
        jp putc

; puts. Print a zero-terminated string via polled ASCI0.
; Call. HL holds the string. Return. Z, HL past the terminator.
; Clobber. AF.
puts:

        ld a, (hl)
        or a
        ret z
        push hl
        call putc
        pop hl
        inc hl
        jr puts

; putc. Polled ASCI0 byte out. Waits for TDRE, then writes TDR0.
; Call. A holds the byte. Return. Sent. Clobber. AF.
putc:

        push af
; putc_wait. TDRE wait. Spins until the transmitter is empty.
putc_wait:

        in0 a, (STAT0)
        and STAT0_TDRE
        jr z, putc_wait
        pop af
        out0 (TDR0), a
        ret

; phex8. Print A as two hex digits. Call. A set. Return. Printed.
phex8:

        push af
        rrca
        rrca
        rrca
        rrca
        call phex_nib
        pop af
; phex_nib. Print the low nibble of A. Call. A set. Return. Printed.
phex_nib:

        and 0x0f
        add a, '0'
        cp '9'+1
        jr c, phex_out
        add a, 7
; phex_out. Emit the hex digit in A.
phex_out:

        jp putc

; HL = value. Leading zeros suppressed. At least one digit.
; pdec16. Print HL as decimal. Call. HL holds the value. Return. Printed.
pdec16:

        ld c, 0
        ld de, 10000
        call pdec_dig
        ld de, 1000
        call pdec_dig
        ld de, 100
        call pdec_dig
        ld de, 10
        call pdec_dig
        ld a, l
        add a, '0'
        jp putc

; pdec_dig. Emit one decimal digit plus '0'.
pdec_dig:

        ld a, '0'-1
; pdec_loop. Decimal place loop. One failing subtract per place.
pdec_loop:

        inc a
        or a
        sbc hl, de
        jr nc, pdec_loop
        add hl, de
        cp '0'
        jr nz, pdec_emit
        ld b, a
        ld a, c
        or a
        ld a, b
        ret z
; pdec_emit. Emit the units digit. Always prints.
pdec_emit:

        ld c, 1
        push hl
        push de
        push bc
        call putc
        pop bc
        pop de
        pop hl
        ret

; prt0_isr. PRT0 tick stub. Counts the tick and toggles the LED every 128
; ticks, then ei/reti. Call. Hardware interrupt. Return. reti.
; Clobber. AF.
prt0_isr:

        push af
        push hl
        in0 a, (TCR)
        in0 a, (TMDR0L)
        ld hl, tick_count
        inc (hl)
        jr nz, prt_div
        inc hl
        inc (hl)
; prt_div. LED divide. Counts 128 ticks per toggle.
prt_div:

        ld hl, tick_div
        inc (hl)
        ld a, (hl)
        and 0x7f
        ld (hl), a
        jr nz, prt_out
        ld a, (led_image)
        xor LED_BIT
        ld (led_image), a
        out (LED_PORT), a
        ld hl, led_toggles
        inc (hl)
; prt_out. LED output. Toggles port 0x0E bit 2.
prt_out:

        pop hl
        pop af
        ei
        reti

; asci0_isr. ASCI0 receive stub. Stores the byte, counts RX, sums it, and
; counts a host-side overrun past the 4-deep FIFO.
; Call. Hardware interrupt. Return. reti. Clobber. AF, HL.
asci0_isr:

        push af
        push hl
        push bc
; asci_rx. Receive byte path. Stores the byte and updates RX/SUM.
asci_rx:

        in0 a, (STAT0)
        tst STAT0_RDRF
        jr z, asci_done
        ld c, a
        in0 a, (RDR0)
        bit 6, c
        jr z, asci_keep
        push af
        ld hl, ovrn_count
        inc (hl)
        jr nz, asci_ov_hi
        inc hl
        inc (hl)
; asci_ov_hi. Overrun path. Counts the dropped byte when the ring is full.
asci_ov_hi:

        in0 a, (CNTLA0)
        and ~CNTLA0_EFR
        out0 (CNTLA0), a
        pop af
        jr asci_rx
; asci_keep. Kept byte path. Stores the byte when room remains.
asci_keep:

        ld c, a
        ld b, 0
        ld hl, (rx_sum)
        add hl, bc
        ld (rx_sum), hl
        ld hl, rx_count
        inc (hl)
        jr asci_rx
; asci_done. Receive done. Common ISR exit.
asci_done:

        pop bc
        pop hl
        pop af
        ei
        reti

; spur_isr. Spurious vector stub. Returns at once. Call. Any unclaimed
; vector. Return. reti.
spur_isr:

        ei
        reti

; smoke_done. End of image. Disables interrupts and halts; the host proof
; stops at the banner. Call. Banner printed. Return. Never.
smoke_done:

        di
        halt

s_cbar: defm "CBAR="
        defb 0
s_cbr:  defm " CBR="
        defb 0
s_bbr:  defm " BBR="
        defb 0
s_i:    defm " I="
        defb 0
s_il:   defm " IL="
        defb 0
s_hz:   defm " HZ="
        defb 0
s_free: defm " FREE="
        defb 0
s_led:  defm " LED="
        defb 0
s_iter: defm " ITER="
        defb 0
s_ovrn: defm "OVRN="
        defb 0
s_rx:   defm " RX="
        defb 0
s_sum:  defm " SUM="
        defb 0
s_math: defm "MATH"
        defb 10, 0

hz_num: defb HZ_NUM_0, HZ_NUM_1, HZ_NUM_2, HZ_NUM_3

code_end:

        ; Helpers have no ORG. Introducing the sections here packs them
        ; after code_boot and before the common-area ORG.
        SECTION code_clib
        SECTION code_math
        SECTION code_l
        SECTION code_error
        SECTION bss_clib
        SECTION bss_error

        SECTION bss_common
        ORG CA1_ORIGIN

ca1_base:
tick_count:     defw 0
tick_div:       defb 0
led_image:      defb 0
led_toggles:    defb 0
ovrn_count:     defw 0
rx_count:       defb 0
rx_sum:         defw 0
rb_cbar:        defb 0
rb_cbr:         defb 0
rb_bbr:         defb 0
rb_i:           defb 0
rb_il:          defb 0
iter_save:      defs 4
tick_mark:      defb 0
flood_deadline: defb 0
hz_quot:        defw 0
ca1_data_end:

        SECTION code_vectors
        ORG VEC_BASE

vec_base:
        defw spur_isr
        defw spur_isr
        defw prt0_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw spur_isr
        defw asci0_isr
        defw spur_isr

defc CA1_FREE = STACK_TOP - STACK_BYTES - ca1_data_end
