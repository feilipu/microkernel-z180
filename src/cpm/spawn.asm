; Place an image at 0x0100 in a user bank.
;
; C is the destination BBR. HL is the source in the system bank.
; DE is the length. The TPA runs from 0x0100 up to CCP_ORG.
; A length of 0, a length past that window, or a bank that is not a
; user bank returns A = FFh and writes nothing. A fitting image
; returns A = 0 and is DMA-copied. The system bank is refused so the
; filesystem is not overwritten. The spare bank 0xC0 is a legal dest.

spawn_image:
        ld a, d
        or e
        jr z, spawn_no
        push hl
        push de
        ld hl, CCP_ORG - 0x0100
        or a
        sbc hl, de
        pop de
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
spawn_no:
        ld a, 0xFF
        ret

spawn_yes:
        ld a, BBR_SYSTEM
        ld (dma_src_bbr), a
        ld a, c
        ld (dma_dst_bbr), a
        ld (dma_src), hl
        ld hl, 0x0100
        ld (dma_dst), hl
        ld h, d
        ld l, e
        ld (dma_len), hl
        call dma_span
        ld a, (dma_dst_bbr)
        call plant_page0
        xor a
        ret

; Called from proof_main after the banks exist. Oversize is refused
; with the spare page and the stub canary unchanged. A one-byte image
; then lands at spare 0x0100 and the canary stays 0xC3.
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
        ld de, CCP_ORG - 0x0100 + 1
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
        ld e, 'X'
        jp nu_fail
spawn_bad_f:
        ld e, 'F'
        jp nu_fail
spawn_bad_g:
        ld e, 'G'
        jp nu_fail

; A = bank, HL = logical byte. Returns that byte in A.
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
