; src/cpm/page0.asm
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
; Bank page zero targets. Every user bank has this copy. The table below is
; what plant_page0 writes into each bank.
;
; (0001) is bios_wboot. The BIOS base is that address minus 3.
; JP 0 and a Z180 TRAP both enter here. The TRAP bit in ITC
; separates an illegal opcode from a warm boot.
; z88dk-ticks does not raise TRAP or NMI. The host calls these
; handlers. The pin and the illegal fetch are hardware-only.

; bios_boot. Cold entry. Stops the proof with 'C'; a cold boot never
; continues in this image. Call. JP 0. Return. Never.
bios_boot:

        jp bios_cold
; bios_wboot. Warm entry. JP 0 and a Z180 TRAP both enter trap_dispatch;
; the TRAP bit in ITC separates an illegal opcode from a warm boot.
; Call. JP 0 / TRAP. Return. Never (warm boot or kill).
bios_wboot:

        jp trap_dispatch
; bios_const. BIOS CONST dispatch. Jumps to bios_do_const. Call. BIOS call.
; Return. A holds 00 empty / FF waiting.
bios_const:

        jp bios_do_const
; bios_conin. BIOS CONIN dispatch. Call. BIOS call. Return. A holds byte.
bios_conin:

        jp bios_do_conin
; bios_conout. BIOS CONOUT dispatch. Call. BIOS call. Return. Sent.
bios_conout:

        jp bios_do_conout
; bios_list. BIOS LIST dispatch. No second disk path; errors. Call. BIOS.
; Return. A holds 1. The same tail serves punch, reader, home, seldsk,
; settrk, setsec, setdma, read, write.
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

; bios_cold. Cold-boot stop. Stops the proof with 'C'. Call. JP 0.
; Return. Never.
bios_cold:

        ld e, 'C'
        jp nu_fail

; trap_dispatch. TRAP vs warm-boot split. Reads ITC bit 7: an illegal
; opcode goes to trap_kill, a warm boot to wboot. Call. TRAP or JP 0.
; Return. Never. Clobber. AF.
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

; nmi_land. NMI landing. Counts the hit and returns. Call. NMI pin or
; host call. Return. retn. Clobber. AF, HL.
nmi_land:

        push af
        ld hl, nmi_hits
        inc (hl)
        pop af
        retn

; rst_land. RST landing. Counts the hit and returns. Call. RST n.
; Return. ret. Clobber. AF, HL.
rst_land:

        push af
        ld hl, rst_hits
        inc (hl)
        pop af
        ret

; bios_port. Console select. B = 1 on console B (bank 0xA0); every other
; bank is console A. Call. Any BIOS console call. Return. B holds the port.
; Clobber. AF, B.
bios_port:

        in0 a, (BBR)
        cp BBR_B
        ld b, 0
        ret nz
        ld b, 1
        ret

; A is 00 when the ring is empty and FF when a byte is waiting.
bios_do_const:
        call bios_port
        ld a, b
        or a
        jr nz, bios_const1
        ld a, (asci0RxCount)
        jr bios_constn
; bios_const1. Port 1 count path for BIOS CONST.
bios_const1:

        ld a, (asci1RxCount)
; bios_constn. CONST result. Empty returns 00, waiting returns FF.
; Call. A holds the ring count. Return. A holds the status. Clobber. AF.
bios_constn:

        or a
        ld a, 0
        ret z
        dec a
        ret

; bios_do_conin. BIOS console input. Binds the port and asks FN_CONIN.
; Call. BIOS call. Return. A holds the byte.
bios_do_conin:

        call bios_port
        ld c, FN_CONIN
        jp syscall

; bios_do_conout. BIOS console output. CP/M passes the character in C;
; moves it to E, binds the port, and asks FN_CONOUT.
; Call. C holds the byte. Return. Sent.
bios_do_conout:

        ld e, c
        call bios_port
        ld c, FN_CONOUT
        jp syscall

; bios_do_err. Unimplemented BIOS disk entry. Sector and list entries have
; no second disk path. Call. Any unready BIOS disk function. Return.
; A holds 1. Clobber. AF.
bios_do_err:

        ld a, 1
        ret
