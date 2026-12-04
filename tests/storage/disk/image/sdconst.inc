; tests/storage/disk/image/sdconst.inc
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
; Card-wait constants: 1024 and 256 PRT ticks, ERR_CARD_REMOVED.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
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
