; Monitor extras. The smoke register block is startup/z180.inc.
; CSI/O and the SC131 SD select are the z88dk SC131 ports.
; CNTR and TRDR sit in the relocated I/O block. Port 0x0C does not.

defc CNTR               = 0xCA
defc TRDR               = 0xCB
defc CNTR_RE            = 0x20
defc CNTR_TE            = 0x10
defc CNTR_SS_DIV_20     = 0x00
defc CNTR_SS_DIV_160    = 0x03

; asm_sd_cs_raise writes 0x0C. asm_sd_cs_lower(0) writes 0x08.
; Bit 2 is SD1 select, active low. Bit 3 stays high.
defc SD_CS_PORT         = 0x0C
defc SD_CS_OFF          = 0x0C
defc SD_CS_ON           = 0x08

defc SD_TICKS_4S        = 1024
defc SD_TICKS_1S        = 256

; YAZ180 yash keeps bank 0 as the shell. RAM banks are 1..7.
; BBR 0xF0 is the common-area page when CBR is 0xF0, so it is not a
; CP/M bank. Bank 7 uses the system RAM page instead.
defc BANK_MAX           = 7
defc BBR_NONE           = 0x00
