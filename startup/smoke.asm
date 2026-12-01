; Increment 1 smoke image for the SC131.
;
; Custom startup. The stock +scz180 block is not linked: that block writes
; CBAR = 0xE0 (8 KB common). The +yaz180 block writes CBAR = 0xF0 and
; then CBR = 0. Neither is linked. Gaps: docs/z88dk-additions.md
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
;   ca1_base .. ca1_data_end-1   counters, read-back, math workspace
;   ca1_data_end .. STACK_TOP-STACK_BYTES-1
;                                free bytes printed in the banner
;   STACK_TOP-STACK_BYTES .. STACK_TOP-1
;                                stack, SP = 0xFFDE
;   0xFFDE .. 0xFFDF             guard in front of the vector table
;   0xFFE0 .. 0xFFFF             IM2 table, I = 0xFF, IL = 0xE0

        INCLUDE "z180.inc"

        ; Flash-resident program. BBR stays 0. This is not BANK_0.
        SECTION code_boot
        ORG 0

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

        ; Doubler is on in this image. Do not burn it until increment 0
        ; has read the part marking. A 20 MHz part stays at the crystal.
        ld a, CMR_X2
        out0 (CMR), a
        ld a, CCR_XTAL_X2
        out0 (CCR), a

        ld a, 0xF0
        out0 (CBAR), a

        xor a
        out0 (BBR), a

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

        xor a
        out0 (TCR), a
        ld hl, PRT_RELOAD
        out0 (RLDR0L), l
        out0 (RLDR0H), h
        ld a, TCR_TIE0 | TCR_TDE0
        out0 (TCR), a

        ld a, CNTLA0_RE | CNTLA0_TE | CNTLA0_MODE_8N1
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

        ei

        ; Sync to a tick edge, then count loop passes until the low byte
        ; has advanced MEASURE_TICKS times. LOOP_T is the pass length.
        ld hl, tick_count
        ld a, (hl)
sync_ticks:
        cp (hl)
        jr z, sync_ticks
        ld a, (hl)
        add a, MEASURE_TICKS
        ld (tick_mark), a
        ld hl, tick_mark
        ld bc, 0
        ld de, 0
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
meas_done:
        ld a, e
        ld (iter_save), a
        ld a, d
        ld (iter_save+1), a
        ld a, c
        ld (iter_save+2), a
        ld a, b
        ld (iter_save+3), a

        ld hl, iter_save
        ld de, mplicand
        ld bc, 4
        ldir
        ld hl, LOOP_T
        call mul32_16
        ld hl, prod
        ld de, sh_src
        ld bc, 4
        ldir
        ld b, 6
shr_elapsed:
        call shr32_sh
        djnz shr_elapsed
        ld hl, hz_num
        ld de, dividend
        ld bc, 4
        ldir
        ld hl, sh_src
        ld de, divisor
        ld bc, 4
        ldir
        call div32

        call print_banner

        ld a, (tick_count)
        add a, 32
        ld (flood_deadline), a
flood_wait:
        ld a, (rx_count)
        cp FLOOD_N
        jr z, flood_done
        ld a, (tick_count)
        ld hl, flood_deadline
        cp (hl)
        jr nz, flood_wait
flood_done:
        call print_result
        jp smoke_done

; 100 / 3 = 33. A wrong divider prints MATH and stops before the banner.
math_self_check:
        ld hl, math_n
        ld de, dividend
        ld bc, 4
        ldir
        ld hl, math_d
        ld de, divisor
        ld bc, 4
        ldir
        call div32
        ld a, (quot+1)
        or a
        jr nz, math_bad
        ld a, (quot+2)
        or a
        jr nz, math_bad
        ld a, (quot+3)
        or a
        jr nz, math_bad
        ld a, (quot)
        cp 33
        ret z
math_bad:
        ld hl, s_math
        call puts
        jp smoke_done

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
        ld hl, (quot)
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

puts:
        ld a, (hl)
        or a
        ret z
        push hl
        call putc
        pop hl
        inc hl
        jr puts

putc:
        push af
putc_wait:
        in0 a, (STAT0)
        and STAT0_TDRE
        jr z, putc_wait
        pop af
        out0 (TDR0), a
        ret

phex8:
        push af
        rrca
        rrca
        rrca
        rrca
        call phex_nib
        pop af
phex_nib:
        and 0x0f
        add a, '0'
        cp '9'+1
        jr c, phex_out
        add a, 7
phex_out:
        jp putc

; HL = value. Leading zeros suppressed. At least one digit.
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

pdec_dig:
        ld a, '0'-1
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

; mplicand[4] * HL -> prod[4]
mul32_16:
        xor a
        ld (prod), a
        ld (prod+1), a
        ld (prod+2), a
        ld (prod+3), a
        ld b, 16
mul_bit:
        srl h
        rr l
        push bc
        push hl
        jr nc, mul_shift
        ld hl, prod
        ld de, mplicand
        ld b, 4
        and a
mul_add:
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        djnz mul_add
mul_shift:
        ld hl, mplicand
        sla (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        pop hl
        pop bc
        djnz mul_bit
        ret

shr32_sh:
        ld hl, sh_src+3
        srl (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        dec hl
        rr (hl)
        ret

div32:
        xor a
        ld (quot), a
        ld (quot+1), a
        ld (quot+2), a
        ld (quot+3), a
        ld (rem), a
        ld (rem+1), a
        ld (rem+2), a
        ld (rem+3), a
        ld b, 32
div_bit:
        push bc
        ld hl, dividend
        sla (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        ld hl, rem
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        ld hl, quot
        sla (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        inc hl
        rl (hl)
        call rem_lt_div
        jr c, div_skip
        ld hl, rem
        ld de, divisor
        ld b, 4
        and a
div_sub:
        ld a, (de)
        ld c, a
        ld a, (hl)
        sbc a, c
        ld (hl), a
        inc hl
        inc de
        djnz div_sub
        ld a, (quot)
        or 1
        ld (quot), a
div_skip:
        pop bc
        djnz div_bit
        ret

rem_lt_div:
        ld hl, rem+3
        ld de, divisor+3
        ld b, 4
rlt_loop:
        ld a, (de)
        cp (hl)
        jr nz, rlt_diff
        dec hl
        dec de
        djnz rlt_loop
        and a
        ret
rlt_diff:
        ccf
        ret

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
prt_out:
        pop hl
        pop af
        ei
        reti

asci0_isr:
        push af
        push hl
        push bc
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
asci_ov_hi:
        in0 a, (CNTLA0)
        and ~CNTLA0_EFR
        out0 (CNTLA0), a
        pop af
        jr asci_rx
asci_keep:
        ld c, a
        ld b, 0
        ld hl, (rx_sum)
        add hl, bc
        ld (rx_sum), hl
        ld hl, rx_count
        inc (hl)
        jr asci_rx
asci_done:
        pop bc
        pop hl
        pop af
        ei
        reti

spur_isr:
        ei
        reti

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

math_n: defb 100, 0, 0, 0
math_d: defb 3, 0, 0, 0
hz_num: defb HZ_NUM_0, HZ_NUM_1, HZ_NUM_2, HZ_NUM_3

code_end:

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
dividend:       defs 4
divisor:        defs 4
quot:           defs 4
rem:            defs 4
prod:           defs 4
mplicand:       defs 4
sh_src:         defs 4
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
