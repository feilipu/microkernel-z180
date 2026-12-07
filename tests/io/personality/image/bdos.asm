; tests/io/personality/image/bdos.asm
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
; Frozen proof fixture for io-personality.
; Stage BDOS stub under proof. The shipped stub is src/cpm/bdos.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Per-bank CP/M 2.2 console stub.
;
; ccp is the warm-boot entry. The bytes from here through bdos_block_end
; are one copy in each user bank. Absolute loads in the extracted BDOS
; therefore hit the bank that BBR currently maps. The 611-byte block is
; bdos_fcb through open_drv and is placed so it ends at 0xF000.
;
; The included fragments are cpm22bdos.asm, unchanged. New code is the
; dispatch for the slots this increment does not run, the line-editor
; call that stays in the bank, and the BIOS console glue.

ccp:
        jp report

defc NFUNCTS            = 41
defc CNTRLC             = 0x03
defc CNTRLS             = 0x13
defc BS                 = 0x08
defc TAB                = 0x09
defc LF                 = 0x0A
defc CR                 = 0x0D
defc DEL                = 0x7F
defc VER                = 2
defc REL                = 2
defc REV                = 0
defc SNH                = 0
defc SNL                = 0
defc CNTRLE             = 5
defc CNTRLP             = 16
defc CNTRLR             = 18
defc CNTRLU             = 21
defc CNTRLX             = 24
defc _cpm_iobyte        = 3

badsctr:
        ret

badslct:
        ret

rodisk:
        ret

rofile:
        ret

        INCLUDE "bdos_fbase.inc"

; Functions 0..40. Disk slots return not-ready and do not change the
; drive, the user, or the DMA. 38 and 39 return 0. Above 40, fbase
; returns before this table, and the status word is still 0.
functns:
        defw wboot, getcon, outcon, getrdr, punch, list, dircio, getiob
        defw setiob, prtstr, go_line, getcsts, getver, not_ready, not_ready, not_ready
        defw not_ready, not_ready, not_ready, not_ready, not_ready, not_ready, not_ready, not_ready
        defw not_ready, getcrnt, putdma, not_ready, not_ready, not_ready, not_ready, not_ready
        defw getuser, not_ready, not_ready, not_ready, not_ready, not_ready, rtn, rtn
        defw not_ready

; Function 10. Same mx+2 copy as cpm22bdos.asm go_line. ed_line is in
; this bank, so there is no ROM enter.
go_line:
        ld hl, (params)
        ld c, (hl)
        ld b, 0
        inc bc
        inc bc
        push bc
        ld de, bdos_line
        ldir
        pop bc
        push bc
        call ed_line
        pop bc
        ld hl, (params)
        ex de, hl
        ld hl, bdos_line
        ldir
        ret

; No disk thread yet. A is FFh. The current drive is left alone.
not_ready:
        ld hl, 0x00FF
        ld (status), hl
        ret

punch:
        ret

list:
        ret

reader:
        ld a, 0x1A
        ret

const:
        call bind_port
        ld c, FN_CONST
        jp syscall

conin:
        call bind_port
        ld c, FN_CONIN
        jp syscall

conout:
        ld e, c
        call bind_port
        ld c, FN_CONOUT
        jp syscall

; Bank 0xA0 is ASCI1. Every other bank, including task A, is ASCI0.
bind_port:
        in0 a, (BBR)
        cp BBR_B
        ld b, 0
        ret nz
        ld b, 1
        ret

        INCLUDE "bdos_char.inc"
        INCLUDE "bdos_edit.inc"

bdos_dma:       defw 0x0080

; Chapter 6 geometry: 2 KB blocks, 8 MB, EXM 0. One image, copied
; with the stub. It is not part of the 611-byte block.
bdos_dpb:
        defw 128
        defb 4, 15, 0
        defw 4095, 511
        defb 0, 0
        defw 0, 0

bdos_fcb:       defs 36
bdos_rec:       defs 128
bdos_line:      defs 258
bdos_usrstack:  defs 2
params:         defs 2
eparam:         defs 1
autoflag:       defs 1
auto:           defs 1
status:         defs 2
bdos_drive:     defs 1
bdos_user:      defs 1
curpos:         defs 1
prtflag:        defs 1
outflag:        defs 1
starting:       defs 1
charbuf:        defs 1
                defs 160
bdos_stack:
open_ok:        defs 1
open_name:      defs 11
open_drv:       defs 1
bdos_block_end:
