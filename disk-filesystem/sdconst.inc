; Card-wait constants for sdtime.asm.
; The published diskio_sd wait_ready spins, and its deadlines are HBIOS
; ticks. This image uses the 256 Hz PRT instead. The gap is
; diskio-bounded-wait in docs/z88dk-additions.md.
; 4 seconds is 1024 ticks. 1 second is 256 ticks.
; ERR_CARD_REMOVED is STA_NODISK (0x02).

defc SD_TICKS_4S        = 1024
defc SD_TICKS_1S        = 256
defc ERR_CARD_REMOVED   = 0x02
