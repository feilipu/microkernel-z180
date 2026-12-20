; src/boot/z180.inc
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
; SC131 / Z8S180 constants for sector 0 and the loader.
; Internal I/O is relocated to 0xC0. ICR itself is written at the reset
; address 0x3F before that move. These are the relocated addresses.

defc ICR_RESET          = 0x3F
defc IO_BASE            = 0xC0

defc CNTLA0             = 0xC0
defc CNTLA1             = 0xC1
defc CNTLB0             = 0xC2
defc CNTLB1             = 0xC3
defc STAT0              = 0xC4
defc STAT1              = 0xC5
defc TDR0               = 0xC6
defc TDR1               = 0xC7
defc RDR0               = 0xC8
defc RDR1               = 0xC9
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
defc CNTLA0_MODE_8N2    = 0x05
defc CNTLA0_EFR         = 0x08

defc CNTLB0_SS_DIV_2    = 0x01

defc STAT0_RDRF         = 0x80
defc STAT0_OVRN         = 0x40
defc STAT0_PE           = 0x20
defc STAT0_FE           = 0x10
defc STAT0_RIE          = 0x08
defc STAT0_TDRE         = 0x02
defc STAT0_ERR          = STAT0_OVRN | STAT0_PE | STAT0_FE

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
; 115200 8N2: CNTLB SS_DIV_2 is 36864000 / 10 / 2 / 16. 11 bits is 3520 T.
defc PHI_HZ             = 36864000
defc PRT_RELOAD         = 7199
defc PRT_DIVIDE         = 20

defc LED_PORT           = 0x0E
defc LED_BIT            = 0x04

defc CA1_ORIGIN         = 0xF000
defc VEC_BASE           = 0xFFE0
; Initial SP. push writes the two bytes below SP, so the vector table stays put.
defc STACK_TOP          = VEC_BASE
defc STACK_BYTES        = 128

; Host-model only. T-states of one pass of meas_loop under z88dk-ticks,
; from -pc meas_loop -start meas_loop -end meas_loop. The board's
; memory waits are not this number, so HZ is a host diagnostic.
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
