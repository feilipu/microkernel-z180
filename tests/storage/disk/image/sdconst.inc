; Card-wait constants for sdtime.asm.
; The published diskio_sd wait_ready spins, and its deadlines are HBIOS
; ticks. This image uses the 256 Hz PRT instead. The gap is
; diskio-bounded-wait in docs/z88dk-additions.md.
; 4 seconds is 1024 ticks. 1 second is 256 ticks.
; ERR_CARD_REMOVED is STA_NODISK (0x02).

defc SD_TICKS_4S        = 1024
defc SD_TICKS_1S        = 256
defc ERR_CARD_REMOVED   = 0x02
; Measured wait_delta may sit this far under or over SD_TICKS_4S.
; The timeout is a bound. The proof accepts the band, not one phase.
defc WAIT_SLACK         = 2
defc PRESET_NATURAL     = 0
defc PRESET_WRAP        = 1
defc PRESET_EDGE        = 2
; Forced snapshots. 0xFF00 + 1024 wraps the 16-bit tick.
; 0x00FF is the byte boundary a torn read would corrupt.
defc TICK_WRAP          = 0xFF00
defc TICK_EDGE          = 0x00FF
