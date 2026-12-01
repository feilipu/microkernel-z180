; Rescaled card-ready wait. Gap: docs/z88dk-additions.md
; diskio-bounded-wait. diskio_sd.c counts 20 ms HBIOS ticks: +200 is
; 4 seconds and +50 is 1 second, and wait_ready is "while (true)"
; with no deadline. The nucleus tick is 256 Hz (3.90625 ms). The same
; waits are SD_TICKS_4S (1024) and SD_TICKS_1S (256). A pulled card
; returns when the deadline hits. asm_sd_read_byte is the shipped
; CSI/O routine; this file does not replace it.
; Callers of the C driver treat a zero return as failure and 0xFF as
; ready. The defined error is sd_stat = ERR_CARD_REMOVED (STA_NODISK).

EXTERN asm_sd_read_byte

wait_ready:
        xor a
        ld (sd_stat), a
        ld hl, (prt_ticks)
        ld de, SD_TICKS_4S
        add hl, de
        ld (wait_deadline), hl
wait_loop:
        call asm_sd_read_byte
        ld a, l
        cp 0xFF
        jr z, wait_ready_ok
        ld hl, (prt_ticks)
        ld de, (wait_deadline)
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
