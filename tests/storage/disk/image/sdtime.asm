; tests/storage/disk/image/sdtime.asm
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
; Frozen proof fixture for storage-disk.
; Bounded card-ready wait under proof. Enter at wait_ready.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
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
