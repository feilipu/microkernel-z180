; src/monitor/z180.inc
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
; Monitor extras. The halt-image register block is src/boot/z180.inc.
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

; The shell is bank 0. RAM banks are 1..7.
; BBR 0xF0 is the common-area page when CBR is 0xF0, so it is not a
; CP/M bank. Bank 7 uses the system RAM page instead.
defc BANK_MAX           = 7
defc BBR_NONE           = 0x00

; Orange LED on external port 0x0E bit 2 (LED_PORT / LED_BIT in the
; boot register block). The bit is active low: 0 is on, LED_BIT is off.
; The 256 Hz tick applies the mode. HOLD is the shell. BANK is a guest.
; SLOW toggles every 32 ticks (disk read). FAST toggles every 8 (disk write).
defc LED_HOLD           = 0
defc LED_BANK           = 1
defc LED_SLOW           = 2
defc LED_FAST           = 3

; DMA0 in the relocated block (ICR 0xC0). DMODE 0 is cycle steal.
; DSTAT bit 6 starts channel 0. A count of 0 in BCR0 means 65536.
defc SAR0L              = 0xE0
defc SAR0H              = 0xE1
defc SAR0B              = 0xE2
defc DAR0L              = 0xE3
defc DAR0H              = 0xE4
defc DAR0B              = 0xE5
defc BCR0L              = 0xE6
defc BCR0H              = 0xE7
defc DSTAT              = 0xF0
defc DMODE              = 0xF1
defc DMODE_MMOD         = 0x02
defc DSTAT_DE0          = 0x40
