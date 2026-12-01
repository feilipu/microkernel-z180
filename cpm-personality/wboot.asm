; Warm boot and the bank install share one DMA copy.
; Source is the loaded image at physical 0 (SAR0B = 0). Destination
; is the bank in A, at the same logical address. DMODE is 0: memory++
; to memory++, cycle-steal. Burst (MMOD) is not programmed.
;
; ticks calls interrupt() only while IFF is on, and the host model
; advances the copy from that poll. The wait stays enabled.

dma_copy:
        ld (dma_len), bc
        ld (dma_ptr), hl
        ld b, a
        xor a
        out0 (SAR0B), a
        ld hl, (dma_ptr)
        ld a, h
        out0 (SAR0H), a
        ld a, l
        out0 (SAR0L), a
        ld a, b
        rrca
        rrca
        rrca
        rrca
        and 0x0F
        out0 (DAR0B), a
        ld a, h
        out0 (DAR0H), a
        ld a, l
        out0 (DAR0L), a
        ld hl, (dma_len)
        ld a, h
        out0 (BCR0H), a
        ld a, l
        out0 (BCR0L), a
        xor a
        out0 (DMODE), a
        ld a, DSTAT_DE0
        out0 (DSTAT), a
        ret

dma_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, dma_wait
        ret

; Does not return. SP is the common stack, not bdos_stack, because the
; copy overwrites the bank's stub. in_kernel keeps the serial ISR from
; saving a task SP while the copy runs.
wboot:
        ld sp, STACK_TOP
        ld a, 1
        ld (in_kernel), a
        in0 a, (BBR)
        ld hl, ccp
        ld bc, CA1_ORIGIN - CCP_ORG
        ; Flag-plus-stack before enable (N1).
        ; UM0050 Table 47 note 7: this jr is the landing and still runs
        ; masked. BBR was captured while IFF was off. The copy and the
        ; wait run enabled, which is what lets the host model advance
        ; the DMA from its interrupt poll.
wboot_ei:
        ei
        jr wboot_copy
wboot_copy:
        call dma_copy
wboot_wait:
        in0 a, (DSTAT)
        and DSTAT_DE0
        jr nz, wboot_wait
        jp ccp

dma_len:        defw 0
dma_ptr:        defw 0
