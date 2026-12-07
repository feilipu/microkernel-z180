; tests/consoles/bank-switch/image/page0.asm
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
; Frozen proof fixture for consoles-bank-switch.
; Stage page zero under proof.
; Byte-frozen: entry points are documented, nothing renames or moves.
;
; Bank page zero targets. Every user bank has this copy.
;
; (0001) is bios_wboot. The BIOS base is that address minus 3.
; JP 0 and a Z180 TRAP both enter here. The TRAP bit in ITC
; separates an illegal opcode from a warm boot.
; z88dk-ticks does not raise TRAP or NMI. The host calls TRAP.
; NMI at 0x0066 is retn. The pin and the illegal fetch
; are hardware-only.

bios_boot:
        jp bios_cold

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

bios_cold:
        ld e, 'C'
        jp nu_fail

trap_dispatch:
        in0 a, (ITC)
        bit 7, a
        jp nz, trap_kill
        jp wboot

; Clear the TRAP bit and stop only this task.
trap_kill:
        di
        in0 a, (ITC)
        and 0x7F
        out0 (ITC), a
        ld a, 1
        ld (trap_ok), a
        ld c, FN_KILL
        jp syscall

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

; A is 00 when the console has no byte and FF when one is waiting.
; bind_port returns 0xFF once the operator has moved the console, and
; FN_CONST then yields with A = 0. The ring is not peeked from here.
bios_do_const:
        call bind_port
        ld c, FN_CONST
        jp syscall

bios_do_conin:
        call bind_port
        ld c, FN_CONIN
        jp syscall

; CP/M CONOUT passes the character in C.
bios_do_conout:
        ld e, c
        call bind_port
        ld c, FN_CONOUT
        jp syscall

; Sector and list entries have no second disk path. A is the error.
bios_do_err:
        ld a, 1
        ret
