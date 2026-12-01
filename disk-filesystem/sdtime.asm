; Rescaled card-ready wait. Gap: docs/z88dk-additions.md
; diskio-bounded-wait. diskio_sd.c counts 20 ms HBIOS ticks: +200 is
; 4 seconds and +50 is 1 second, and wait_ready is "while (true)"
; with no deadline. The nucleus tick is 256 Hz (3.90625 ms). The same
; waits are SD_TICKS_4S (1024) and SD_TICKS_1S (256). A pulled card
; returns when elapsed ticks reach the limit. asm_sd_read_byte is the
; shipped CSI/O routine; this file does not replace it.
; Callers of the C driver treat a zero return as failure and 0xFF as
; ready. The defined error is sd_stat = ERR_CARD_REMOVED (STA_NODISK).
;
; prt_ticks is a 16-bit word. load_ticks and store_ticks read and write
; it with interrupts off. The wait compares elapsed = now - start in
; modular arithmetic, so a wrap of the counter does not expire early
; and does not extend the wait. The caller stores the one snapshot in
; wait_base before the call. wait_ready does not take a second start.

EXTERN asm_sd_read_byte

; HL = value stored into prt_ticks. Interrupts off across both bytes.
store_ticks:
        di
        ld (prt_ticks), hl
        ei
        ret

; HL = prt_ticks. Interrupts off across both bytes.
load_ticks:
        di
        ld hl, (prt_ticks)
        ei
        ret

wait_ready:
        xor a
        ld (sd_stat), a
wait_loop:
        call asm_sd_read_byte
        ld a, l
        cp 0xFF
        jr z, wait_ready_ok
        call load_ticks
        ld de, (wait_base)
        or a
        sbc hl, de
        ld de, SD_TICKS_4S
        or a
        sbc hl, de
        jr c, wait_loop
        ld a, ERR_CARD_REMOVED
        ld (sd_stat), a
        xor a
        ret

wait_ready_ok:
        ld a, 0xFF
        ld l, a
        ret
