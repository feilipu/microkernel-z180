; src/cpm/spawn.asm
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
; spawn_image. Place an image at 0x0100 in a user bank. Refuses a zero
; length, a length past the BDOS entry - 0x0100, the system bank, and any bank
; that is not a user bank or the spare; refusal returns A = 0xFF and
; writes nothing. A fitting image is DMA-copied and returns A = 0, and
; plant_page0 runs in the destination including the spare. The system
; bank is refused so the filesystem is not overwritten.
; Call. C holds the destination BBR. HL is the source in the shell
; bank. The proof source bank is the system bank. DE is the length.
; Return. A holds 0x00 placed or 0xFF refused.
; Clobber. AF, BC, DE, HL.
spawn_image:
        ld a, d
        or e
        jr z, spawn_no
        push hl
        ld hl, _cpm_bdos_fbase - 0x0100
        or a
        sbc hl, de
        pop hl
        jr c, spawn_no
        ld a, c
        cp BBR_A
        jr z, spawn_yes
        cp BBR_B
        jr z, spawn_yes
        cp BBR_C
        jr z, spawn_yes
        cp BBR_SPARE
        jr z, spawn_yes

; spawn_no. Refusal. Returns A = 0xFF with nothing written.
spawn_no:
        ld a, 0xFF
        ret

; spawn_yes. Accepted. DMA-copies the image, plants page zero, returns 0.
spawn_yes:
        IF PRODUCT
        ld a, BBR_SHELL
        ELSE
        ld a, BBR_SYSTEM
        ENDIF
        ld (dma_src_bbr), a
        ld a, c
        ld (dma_dst_bbr), a
        ld (dma_src), hl
        ld hl, 0x0100
        ld (dma_dst), hl
        ld hl, de
        ld (dma_len), hl
        call dma_span
        ld a, (dma_dst_bbr)
        call plant_page0
        xor a
        ret

; spawn_prove. Prove the spawn rules. Called from proof_main after the banks
; exist. Refuses the system bank and an oversize image (spare page and stub
; canary unchanged), then lands a one-byte image at spare 0x0100 with the
; canary still 0xC3. Proof failures stop with 'X', 'F', or 'G'.
; Call. Banks installed. Return. Rules proved. Clobber. AF, BC, DE, HL.
spawn_prove:
        ld c, BBR_SYSTEM
        ld hl, fit_byte
        ld de, 1
        call spawn_image
        cp 0xFF
        jr nz, spawn_bad_x
        ld a, BBR_SYSTEM
        ld hl, 0x0100
        call probe_bank
        or a
        jr nz, spawn_bad_x
        ld c, BBR_SPARE
        ld hl, fit_byte
        ld de, _cpm_bdos_fbase - 0x0100 + 1
        call spawn_image
        ld (spawn_over), a
        cp 0xFF
        jr nz, spawn_bad_x
        ld a, BBR_SPARE
        ld hl, 0x0100
        call probe_bank
        or a
        jr nz, spawn_bad_x
        ld a, BBR_SPARE
        ld hl, stub_canary
        call probe_bank
        cp 0xC3
        jr nz, spawn_bad_g
        ld c, BBR_SPARE
        ld hl, fit_byte
        ld de, 1
        call spawn_image
        ld (spawn_fit), a
        or a
        jr nz, spawn_bad_f
        ld a, BBR_SPARE
        ld hl, 0x0100
        call probe_bank
        ld (spare_byte), a
        cp 0x5A
        jr nz, spawn_bad_f
        ld a, BBR_SPARE
        ld hl, stub_canary
        call probe_bank
        ld (canary_byte), a
        cp 0xC3
        jr nz, spawn_bad_g
        ret

spawn_bad_x:
        ; Oversize or system-bank placement was wrongly accepted.
        ld e, 'X'
        jp nu_fail

spawn_bad_f:
        ; A fitting image was refused or landed wrong.
        ld e, 'F'
        jp nu_fail

spawn_bad_g:
        ; The stub canary moved. The plant overwrote it.
        ld e, 'G'
        jp nu_fail

; probe_bank. Read one byte of another bank. DMA-copies the byte at the
; logical address into probe_byte and returns it.
; Call. A holds the bank BBR, HL the logical byte address.
; Return. A holds the byte. Clobber. AF, DE, HL.
probe_bank:
        ld (dma_src_bbr), a
        ld a, 0xF0
        ld (dma_dst_bbr), a
        ld (dma_src), hl
        ld hl, probe_byte
        ld (dma_dst), hl
        ld hl, 1
        ld (dma_len), hl
        call dma_span
        ld a, (probe_byte)
        ret

fit_byte:       defb 0x5A
