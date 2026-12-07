; tests/io/personality/image/page0.asm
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
; Stage page zero under proof. The shipped page is src/cpm/page0.asm.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Bank page zero targets for the console personality.
;
; (0001) is bios_wboot. JP 0 enters trap_dispatch. A set TRAP bit
; records the hit and returns. A clear bit falls into the CCP reload.
; z88dk-ticks does not raise TRAP or NMI. The host calls TRAP.
; NMI at 0x0066 is retn. The proof records that check.
; Killing the one task is the drives image. This increment reloads
; the bank on a warm boot, which is what function 0 already does.

bios_boot:
        jp wboot

bios_wboot:
        jp trap_dispatch

bios_const:
        jp bios_do_const

bios_conin:
        jp bios_do_conin

bios_conout:
        jp bios_do_conout

bios_list:
        jp bios_do_err

bios_punch:
        jp bios_do_err

bios_reader:
        jp bios_do_err

bios_home:
        jp bios_do_err

bios_seldsk:
        jp bios_do_err

bios_settrk:
        jp bios_do_err

bios_setsec:
        jp bios_do_err

bios_setdma:
        jp bios_do_err

bios_read:
        jp bios_do_err

bios_write:
        jp bios_do_err

trap_dispatch:
        in0 a, (ITC)
        bit 7, a
        jp nz, trap_kill
        jp wboot

trap_kill:
        di
        in0 a, (ITC)
        and 0x7F
        out0 (ITC), a
        ld hl, trap_ok
        inc (hl)
        ei
        ret

; Not the NMI vector. 0x0066 is retn. The body stays so later
; addresses in this fixture do not move.
nmi_land:
        push af
        ld hl, nmi_hits
        inc (hl)
        pop af
        retn

rst_land:
        push af
        ld hl, rst_hits
        inc (hl)
        pop af
        ret

bios_port:
        in0 a, (BBR)
        cp BBR_B
        ld b, 0
        ret nz
        ld b, 1
        ret

bios_do_const:
        call bios_port
        ld a, b
        or a
        jr nz, bios_const1
        ld a, (asci0RxCount)
        jr bios_constn

bios_const1:
        ld a, (asci1RxCount)
bios_constn:
        or a
        ld a, 0
        ret z
        dec a
        ret

bios_do_conin:
        call bios_port
        ld c, FN_CONIN
        jp syscall

bios_do_conout:
        ld e, c
        call bios_port
        ld c, FN_CONOUT
        jp syscall

bios_do_err:
        ld a, 1
        ret
