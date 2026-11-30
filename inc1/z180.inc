; SC131 / Z8S180 constants for the increment-1 smoke image.
; Internal I/O is relocated to 0xC0. ICR itself is written at the reset
; address 0x3F before that move. These are the relocated addresses.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc CNTLA0             = 0xC0
defc CNTLB0             = 0xC2
defc STAT0              = 0xC4
defc TDR0               = 0xC6
defc RDR0               = 0xC8
defc TMDR0L             = 0xCC
defc RLDR0L             = 0xCE
defc RLDR0H             = 0xCF
defc TCR                = 0xD0
defc CMR                = 0xDE
defc CCR                = 0xDF
defc DCNTL              = 0xF2
defc IL                 = 0xF3
defc ITC                = 0xF4
defc RCR                = 0xF6
defc CBR                = 0xF8
defc BBR                = 0xF9
defc CBAR               = 0xFA
defc OMCR               = 0xFE

defc CNTLA0_RE          = 0x40
defc CNTLA0_TE          = 0x20
defc CNTLA0_MODE_8N1    = 0x04
defc CNTLA0_EFR         = 0x08

defc CNTLB0_SS_DIV_2    = 0x01

defc STAT0_RDRF         = 0x80
defc STAT0_OVRN         = 0x40
defc STAT0_RIE          = 0x08
defc STAT0_TDRE         = 0x02

defc TCR_TIE0           = 0x10
defc TCR_TDE0           = 0x01

defc DCNTL_MWI0         = 0x40
defc DCNTL_IWI1         = 0x20

defc CMR_X2             = 0x80
defc CCR_XTAL_X2        = 0x80
defc OMCR_M1E           = 0x80

; One memory wait (MWI = 01) and three I/O waits (IWI1, the SC131 preamble value).
defc DCNTL_SMOKE        = DCNTL_MWI0 | DCNTL_IWI1

; PHI = 36.864 MHz. PRT counts PHI/20. 7200 counts is 256 Hz.
; 115200 = 36864000 / 10 / 2 / 16, so CNTLB is PS=0, DR=0, SS_DIV_2.
defc PHI_HZ             = 36864000
defc PRT_RELOAD         = 7199
defc PRT_DIVIDE         = 20

defc LED_PORT           = 0x0E
defc LED_BIT            = 0x04

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
defc STACK_TOP          = 0xFFDE
defc STACK_BYTES        = 128

; T-states of one pass of meas_loop on this emulator's Z180 timing,
; from -pc meas_loop -start meas_loop -end meas_loop.
defc LOOP_T             = 93
defc MEASURE_TICKS      = 128

; hz = (MEASURE_TICKS * PHI_HZ) / elapsed_tstates
;    = (MEASURE_TICKS * 576000) / (elapsed >> 6)
; MEASURE_TICKS is 128, so the numerator is 73728000 = 0x04650000.
defc HZ_NUM_0           = 0x00
defc HZ_NUM_1           = 0x00
defc HZ_NUM_2           = 0x65
defc HZ_NUM_3           = 0x04

defc FLOOD_N            = 64
defc VEC_INT1           = 0x00
defc VEC_PRT0           = 0x04
defc VEC_ASCI0          = 0x0E
