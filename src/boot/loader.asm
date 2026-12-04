; src/boot/loader.asm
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
; Shipped flash-to-RAM bank loader for the SC131.
;
; The increment-1 smoke image is a separate binary and is not modified.
; Page zero is the z88dk Z180 template. The startup block is the SC131
; preamble (crt_preamble.asm) with CBAR = 0xF0 and BBR left at 0x00 until
; the checksums match (N2). The stock blocks are not linked. Gaps:
; docs/z88dk-additions.md preamble-mmu, preamble-timer,
; preamble-device-init, and page0-reset-push.
; Console output is asm_asci0_init, then a polled transmit.
; The CSI/O SD driver is not linked: this increment does not talk to the card.
;
; Flash (physical 0x00000) and the system bank (physical 0x80000) are never
; in the logical window together. The copier lives in Common Area 1, which
; CBR keeps mapped while BBR changes. Each chunk is read into the bounce
; buffer there, then written to the destination bank. There is no LDIR
; across 0xF000. Ticks does not model the DMA engine, so this bounce is the
; host proof. DMA with physical addresses remains a silicon step.
;
; After both checksum pairs match, bbr_commit writes BBR = 0x80 and jumps
; to sys_entry in the RAM copy. That routine runs a known sum, stores a
; probe byte, calls an application-bank routine, and reads the probes back
; through each bank so a flash byte and its SRAM copy can disagree.

        INCLUDE "z180.inc"

defc BBR_SYS            = 0x80
defc BBR_APP            = 0x90
defc BOUNCE_MAX         = 32
defc WINDOW_END         = 0xF000
defc MARK_SYS           = 0x51
defc MARK_APP           = 0xA1
defc APP_RET_VAL        = 0x3C
defc KEY_N              = 8
defc KEY_SUM            = 36
defc SYS_SENTINEL       = 0xA5
defc SYS_PROBE_ORIG     = 0x5A
defc APP_SENTINEL       = 0xC3
defc APP_PROBE_ORIG     = 0x42

; Page-zero template switches. RST and NMI and trap handlers stay the
; stock defaults (l_ret / l_ei_reti / __Unhandled_Trap). The vector table
; is the design's 0xFFE0, so the template does not pad one into page zero.
defc __IO_BASE_ADDRESS  = IO_BASE
defc __crt_enable_rst   = 0
defc __crt_enable_nmi   = 0
defc __crt_enable_trap  = 0
defc __crt_org_vector_table = 0xFFE0
defc __SDCC_IY          = 0
defc __crt_enable_eidi  = 1
defc REGISTER_SP        = 0
defc __ASCI0_RX_SIZE    = 0x100
defc __ASCI0_TX_SIZE    = 0x80
defc STAT0_TIE          = 0x01

        ; sys_image is the BANK_0 copy. app_image is the user-bank copy.
        ; Both start in the flash window. The copier is code_common.
        SECTION code_bank0
        ORG 0

sys_image:
        ; Falls into startup after the trap test accepts a reset.
        INCLUDE "page0.inc"

; startup. Reset entry. Programs the register block, copies Common Area 1
; to SRAM, inits polled ASCI0 with interrupts shut off, and enters
; loader_main. N2: the system-bank BBR value is not written in this
; preamble. Call. Hardware reset. Return. Never; ends in loader_done.
startup:

        ; ICR is already 0xC0. The rest of the register block matches
        ; crt_preamble.asm except the three deltas named in the header.
        xor a
        out0 (RCR), a
        out0 (ITC), a

        ld a, OMCR_M1E
        out0 (OMCR), a

        ld a, DCNTL_SMOKE
        out0 (DCNTL), a

        ; Doubler is on in this image. Do not burn it until the bench
        ; inventory (docs/bench/bench-inventory.md) has read the part marking.
        ; A 20 MHz part stays at the crystal.

        ld a, CMR_X2
        out0 (CMR), a
        ld a, CCR_XTAL_X2
        out0 (CCR), a

        ld a, 0xF0
        out0 (CBAR), a

        ld a, 0xE0
        out0 (IL), a

        ; PHI/20 at 36.864 MHz is reload 7199. TIE stays clear: no tick ISR.
        ld hl, PRT_RELOAD
        out0 (RLDR0L), l
        out0 (RLDR0H), h
        ld a, TCR_TDE0
        out0 (TCR), a

        ; N2 guard. Reset already leaves BBR at 0. The system-bank
        ; value is not written in this preamble.
        xor a
; bbr_reset. N2 guard. BBR stays the reset value 0; the write makes the
; value explicit for the host check. Call. Preamble. Return. BBR is 0.
bbr_reset:

        out0 (BBR), a

        ; Copy the initialised common area into SRAM at physical 0xFF000.
        ; The loop itself stays below 0xF000, so the CBR writes do not move
        ; the instruction stream. CBR is 0 while the byte is read (flash)
        ; and 0xF0 while it is stored (SRAM).
        ld hl, CA1_ORIGIN
        ld bc, ca1_end - CA1_ORIGIN
; copy_ca1. Common Area 1 copy loop. Bounce-copies to SRAM through CBR;
; the loop stays below 0xF000 so the CBR writes do not move the stream.
copy_ca1:

        ld a, (hl)
        ld e, a
        ld a, 0xF0
        out0 (CBR), a
        ld a, e
        ld (hl), a
        xor a
        out0 (CBR), a
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, copy_ca1

        ld a, 0xF0
        out0 (CBR), a

        ld sp, STACK_TOP

        ; asm_asci0_init enables RIE and returns with interrupts on.
        ; Page zero at 0x0038 is ei / reti and does not drain the
        ; transmitter, so a TIE from asm_asci0_putc sticks for good.
        ; This image only transmits. Shut the ASCI interrupts off and
        ; leave the CPU disabled. putc polls TDRE.
        call asm_asci0_init
        di
        xor a
        out0 (STAT0), a
        jp loader_main

; Body of z88dk libsrc/l/util/5-z80/l_ei_reti.asm.
; l_ei_reti. Page-zero trap landing body (z88dk l_ei_reti shape). Enables
; and returns from the interrupt. Call. TRAP vector. Return. reti.
l_ei_reti:

        ei
        reti

; Stock __Unhandled_Trap aliases asm_abort, which jumps to CRT __Exit.
; This image has no CRT exit. Reset leaves the TRAP bit clear, so the
; host proof does not reach here.
; __Unhandled_Trap. TRAP landing. The stock alias needs a CRT exit this
; image does not have; reset leaves TRAP clear so the proof never arrives.
; Call. Hardware TRAP. Return. Never; halts.
__Unhandled_Trap:

        di
        halt

; Executed from the SRAM system bank after bbr_commit. Not from flash.
; sys_entry. RAM system entry. Checksums the key, marks the probes, visits
; the app bank, reads the probes back through each bank, and prints the
; pass banner. Call. BBR is 0x80, RAM copy live. Return. Never; ends at
; loader_done.
sys_entry:

        call known_sum
        ld (run_sum), a
        ld a, SYS_SENTINEL
        ld (sys_probe), a
        call visit_app
        call readback
        in0 a, (BBR)
        ld (bbr_now), a
        ld a, MARK_SYS
        ld (sys_mark), a
        call print_pass
        jp loader_done

; known_sum. Key checksum. Sums the KEY_N bytes at sys_key.
; Call. sys_key set. Return. A holds the sum. Clobber. AF, BC, HL.
known_sum:

        ld hl, sys_key
        ld b, KEY_N
        xor a
; ks_loop. Key sum loop. Adds KEY_N bytes into A.
ks_loop:

        add a, (hl)
        inc hl
        djnz ks_loop
        ret

sys_key:
        defb 1, 2, 3, 4, 5, 6, 7, 8
sys_probe:
        defb SYS_PROBE_ORIG
sys_text:
        defm "SYS-BANK"
        defb 0
        ; The image crosses a 4 KB page so the bounce is checked with
        ; BBR + page, not only with a page-0 window.
        defs 0x1000 - $, 0
; sys_page1. Cross-page probe bytes. The image crosses a 4 KB page so the
; bounce is checked with BBR + page, not only a page-0 window.
sys_page1:

        defb 0x10, 0x01, 0x11, 0x21
; sys_image_end. End of the system payload marker for the pack slices.
sys_image_end:


        SECTION code_user

app_image:
; app_entry. Application payload entry. Marks the app bank, records the
; return value, and plants the app sentinel. Call. BBR is 0x90.
; Return. Marked. Clobber. AF.
app_entry:

        ld a, MARK_APP
        ld (app_mark), a
        ld a, APP_RET_VAL
        ld (app_ret), a
        ld a, APP_SENTINEL
        ld (app_probe), a
        ret
app_probe:
        defb APP_PROBE_ORIG
app_text:
        defm "APP-BANK-IMAGE-01"
        defb 0
        defs 16, 0x3B
; app_image_end. End of the application payload marker for the pack.
app_image_end:


        SECTION code_common
        ORG CA1_ORIGIN

; The rest of the image is Common Area 1. BBR writes below are fetched
; from this area, so the bank switch does not take the next opcode from
; the bank being selected.

; loader_main. Copy and verify. Bounce-copies both payloads to RAM,
; checksums flash against RAM for each, and commits BBR = 0x80 on match
; or fails the load. Call. Common area live. Return. Never; jumps to
; sys_entry or loader_done.
loader_main:

        ld hl, sys_image
        ld de, sys_image
        ld bc, sys_image_end - sys_image
        xor a
        ld (src_bbr), a
        ld a, BBR_SYS
        ld (dst_bbr), a
        call guarded_copy

        ld hl, app_image
        ld de, app_image
        ld bc, app_image_end - app_image
        xor a
        ld (src_bbr), a
        ld a, BBR_APP
        ld (dst_bbr), a
        call guarded_copy

        xor a
        out0 (BBR), a
        ld hl, sys_image
        ld bc, sys_image_end - sys_image
        call checksum
        ld (sys_flash_sum), de

        ld a, BBR_SYS
        out0 (BBR), a
        ld hl, sys_image
        ld bc, sys_image_end - sys_image
        call checksum
        ld (sys_ram_sum), de

        xor a
        out0 (BBR), a
        ld hl, app_image
        ld bc, app_image_end - app_image
        call checksum
        ld (app_flash_sum), de

        ld a, BBR_APP
        out0 (BBR), a
        ld hl, app_image
        ld bc, app_image_end - app_image
        call checksum
        ld (app_ram_sum), de

        xor a
        out0 (BBR), a

        ld hl, (sys_flash_sum)
        ld de, (sys_ram_sum)
        or a
        sbc hl, de
        jr nz, load_fail
        ld hl, (app_flash_sum)
        ld de, (app_ram_sum)
        or a
        sbc hl, de
        jr nz, load_fail

        ld a, BBR_SYS
bbr_commit:
        out0 (BBR), a
        jp sys_entry

; load_fail. Load failed. Prints FAIL with the pairs and halts.
; Call. Checksum mismatch or window refusal. Return. Never.
load_fail:

        xor a
        out0 (BBR), a
        call print_fail
        jp loader_done

; HL = source logical, DE = destination logical, BC = length.
; Both ranges must lie inside the bank window. src_bbr and dst_bbr select
; the physical banks. The logical addresses stay equal so the linked
; routine needs no relocation.
; guarded_copy. Guarded copy. Checks both ranges against the bank window
; then bounce-copies. Call. HL/DE hold source/dest logical, BC the length,
; src_bbr/dst_bbr the banks. Return. Copied. Clobber. AF, BC, DE, HL.
guarded_copy:

        push de
        push bc
        call require_window
        pop bc
        pop de
        push hl
        push bc
        ld h, d
        ld l, e
        call require_window
        pop bc
        pop hl
        ld (cp_src), hl
        ld (cp_dst), de
        ld (cp_left), bc
        jp bounce_copy

; Carry or an exclusive end above 0xF000 is a failed copy. An end of
; exactly 0xF000 is the last byte of the bank window and is allowed.
; require_window. Window check. Refuses a zero length only by returning;
; a carry or an exclusive end above 0xF000 fails the load. An end of
; exactly 0xF000 is the last window byte and is allowed.
; Call. HL holds the base, BC the length. Return. Z when empty; else ok.
; Clobber. AF.
require_window:
        ld a, b

        or c
        ret z
        push hl
        add hl, bc
        jr c, rw_bad
        ld a, h
        cp WINDOW_END >> 8
        jr c, rw_ok
        jr nz, rw_bad
        ld a, l
        or a
        jr z, rw_ok
; rw_bad. Window refused. Fails the load.
rw_bad:

        pop hl
        jp load_fail
; rw_ok. Window accepted. Returns to the copier.
rw_ok:

        pop hl
        ret

; bounce_copy. Bounce copy. Moves cp_left bytes in BOUNCE_MAX chunks
; through the common-area bounce buffer, switching BBR per direction.
; Call. cp_src/cp_dst/cp_left/src_bbr/dst_bbr set. Return. Copied.
; Clobber. AF, BC, DE, HL.
bounce_copy:

; bc_loop. Chunk loop. Copies one chunk per pass until cp_left is zero.
bc_loop:

        ld hl, (cp_left)
        ld a, h
        or l
        ret z
        ld a, h
        or a
        jr nz, bc_cap
        ld a, l
        cp BOUNCE_MAX
        jr c, bc_set
; bc_cap. Cap the chunk. Takes BOUNCE_MAX when more remains.
bc_cap:

        ld a, BOUNCE_MAX
; bc_set. Chunk set. Stages cp_n for the read and the write.
bc_set:

        ld (cp_n), a

        ld a, (src_bbr)
        out0 (BBR), a
        ld hl, (cp_src)
        ld de, bounce
        ld a, (cp_n)
        ld b, a
; bc_rd. Chunk read. Copies cp_n bytes from the source bank to bounce.
bc_rd:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz bc_rd
        ld (cp_src), hl

        ld a, (dst_bbr)
        out0 (BBR), a
        ld hl, bounce
        ld de, (cp_dst)
        ld a, (cp_n)
        ld b, a
; bc_wr. Chunk write. Copies cp_n bytes from bounce to the dest bank.
bc_wr:

        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz bc_wr
        ld (cp_dst), de

        ld hl, (cp_left)
        ld a, (cp_n)
        ld c, a
        ld b, 0
        or a
        sbc hl, bc
        ld (cp_left), hl
        ld hl, chunk_count
        inc (hl)
        jp bc_loop

; HL = start, BC = length. BBR is already the bank to read.
; Returns the 16-bit sum in DE.
; checksum. 16-bit byte sum. Adds BC bytes from HL into DE.
; Call. HL holds the start, BC the length, BBR already the bank to read.
; Return. DE holds the sum. Clobber. AF, BC, DE, HL.
checksum:
        ld de, 0

; cs_loop. Sum loop. One byte per pass into the 16-bit total.
cs_loop:

        ld a, b
        or c
        ret z
        ld a, (hl)
        add a, e
        ld e, a
        ld a, 0
        adc a, d
        ld d, a
        inc hl
        dec bc
        jp cs_loop

; BBR is 0x80 on entry and on return. The application routine runs with
; BBR = 0x90. The return address of this call is in the system bank, so
; BBR is restored before the ret.
; visit_app. Run the app payload. Calls app_entry with BBR = 0x90 and
; restores BBR = 0x80 before returning; the return address of this call
; lives in the system bank. Call. System bank mapped. Return. Visited.
; Clobber. AF.
visit_app:

        ld a, BBR_APP
; bbr_app. Map the app bank for the visit.
bbr_app:

        out0 (BBR), a
        call app_entry
        ld a, BBR_SYS
; bbr_back. Map the system bank back for the return.
bbr_back:

        out0 (BBR), a
        ret

; Read each probe through its SRAM bank and through flash. Flash must keep
; the original byte. The SRAM copy must keep the sentinel.
; readback. Probe readback. Reads each probe through its SRAM bank and
; through flash: flash must keep the original byte, SRAM the sentinel.
; Call. Both payloads copied. Return. Saws recorded. Clobber. AF, HL.
readback:

        ld a, BBR_SYS
        out0 (BBR), a
        ld hl, sys_probe
        ld a, (hl)
        ld (sys_saw_ram), a
        xor a
        out0 (BBR), a
        ld a, (hl)
        ld (sys_saw_flash), a
        ld a, BBR_SYS
        out0 (BBR), a
        ld a, (hl)
        ld (sys_saw_ram2), a

        ld a, BBR_APP
        out0 (BBR), a
        ld hl, app_probe
        ld a, (hl)
        ld (app_saw_ram), a
        xor a
        out0 (BBR), a
        ld a, (hl)
        ld (app_saw_flash), a
        ld a, BBR_APP
        out0 (BBR), a
        ld a, (hl)
        ld (app_saw_ram2), a
        ld a, BBR_SYS
        out0 (BBR), a
        ret

; print_pass. Print the COPY banner: SYS/APP flash-vs-RAM sums, CHUNKS,
; BBR, AT, SUM, MARK, AMARK, ARET, PROBE, APROBE, BACK.
; Call. Sums and saws recorded. Return. Printed.
print_pass:

        ld hl, s_copy
        call puts
        call print_pairs
        ld hl, s_sum
        call puts
        ld a, (run_sum)
        call phex8
        ld hl, s_mark
        call puts
        ld a, (sys_mark)
        call phex8
        ld hl, s_amark
        call puts
        ld a, (app_mark)
        call phex8
        ld hl, s_aret
        call puts
        ld a, (app_ret)
        call phex8
        ld hl, s_probe
        call puts
        ld a, (sys_saw_ram)
        call phex8
        ld a, '/'
        call putc
        ld a, (sys_saw_flash)
        call phex8
        ld a, '/'
        call putc
        ld a, (sys_saw_ram2)
        call phex8
        ld hl, s_aprobe
        call puts
        ld a, (app_saw_ram)
        call phex8
        ld a, '/'
        call putc
        ld a, (app_saw_flash)
        call phex8
        ld a, '/'
        call putc
        ld a, (app_saw_ram2)
        call phex8
        ld hl, s_back
        call puts
        ld a, (bbr_now)
        call phex8
        ld a, 10
        jp putc

; print_fail. Print the FAIL banner with the checksum pairs.
print_fail:

        ld hl, s_fail
        call puts
        call print_pairs
        ld a, 10
        jp putc

; print_pairs. Print the SYS and APP flash/RAM pairs, CHUNKS, BBR, and AT.
print_pairs:

        ld hl, s_sys
        call puts
        ld hl, sys_flash_sum
        call print_word
        ld a, '/'
        call putc
        ld hl, sys_ram_sum
        call print_word
        ld hl, s_app
        call puts
        ld hl, app_flash_sum
        call print_word
        ld a, '/'
        call putc
        ld hl, app_ram_sum
        call print_word
        ld hl, s_chunks
        call puts
        ld a, (chunk_count)
        call phex8
        ld hl, s_bbr
        call puts
        in0 a, (BBR)
        call phex8
        ld hl, s_at
        call puts
        ld a, bbr_commit >> 8
        call phex8
        ld a, bbr_commit & 0xFF
        jp phex8

; print_word. Print the big-endian word at HL as four hex digits.
; Call. HL names the word. Return. Printed. Clobber. AF, HL.
print_word:

        push hl
        inc hl
        ld a, (hl)
        call phex8
        pop hl
        ld a, (hl)
        jp phex8

; puts. Print a zero-terminated string via polled ASCI0.
; Call. HL holds the string. Return. Z. Clobber. AF, HL.
puts:

        ld a, (hl)
        or a
        ret z
        push hl
        call putc
        pop hl
        inc hl
        jr puts

; Polled. asm_asci0_putc sets TIE, and this image has no TX ISR.
; putc. Polled ASCI0 byte out. TIE is never armed: no TX ISR exists, so
; putc polls TDRE itself. Call. A holds the byte. Return. Sent.
; Clobber. AF.
putc:
        push af

; putc_wait. TDRE wait. Spins until the transmitter is empty.
putc_wait:

        in0 a, (STAT0)
        and STAT0_TDRE
        jr z, putc_wait
        pop af
        out0 (TDR0), a
        ret

; phex8. Print A as two hex digits. Call. A set. Return. Printed.
phex8:

        push af
        rrca
        rrca
        rrca
        rrca
        call phex_nib
        pop af
; phex_nib. Print the low nibble of A. Call. A set. Return. Printed.
phex_nib:

        and 0x0F
        add a, '0'
        cp '9'+1
        jr c, phex_out
        add a, 7
; phex_out. Emit the hex digit in A.
phex_out:

        jp putc

; loader_done. End of image. Disables interrupts and halts. Call. Banner
; printed. Return. Never.
loader_done:

        di
        halt

s_copy:         defm "COPY"
                defb 0
s_fail:         defm "FAIL"
                defb 0
s_sys:          defm " SYS="
                defb 0
s_app:          defm " APP="
                defb 0
s_chunks:       defm " CHUNKS="
                defb 0
s_bbr:          defm " BBR="
                defb 0
s_at:           defm " AT="
                defb 0
s_sum:          defm " SUM="
                defb 0
s_mark:         defm " MARK="
                defb 0
s_amark:        defm " AMARK="
                defb 0
s_aret:         defm " ARET="
                defb 0
s_probe:        defm " PROBE="
                defb 0
s_aprobe:       defm " APROBE="
                defb 0
s_back:         defm " BACK="
                defb 0

bounce:
                defs BOUNCE_MAX, 0
bounce_end:

src_bbr:        defb 0
dst_bbr:        defb 0
cp_n:           defb 0
chunk_count:    defb 0
cp_src:         defw 0
cp_dst:         defw 0
cp_left:        defw 0
sys_flash_sum:  defw 0
sys_ram_sum:    defw 0
app_flash_sum:  defw 0
app_ram_sum:    defw 0
run_sum:        defb 0
bbr_now:        defb 0
sys_mark:       defb 0
app_mark:       defb 0
app_ret:        defb 0
sys_saw_ram:    defb 0
sys_saw_flash:  defb 0
sys_saw_ram2:   defb 0
app_saw_ram:    defb 0
app_saw_flash:  defb 0
app_saw_ram2:   defb 0

; z88dk ASCI0 init, putc, and the receive/transmit buffers.
PUBLIC asm_asci0_need
defc asm_asci0_need = asm_asci0_init
        INCLUDE "asci_ca1.inc"

ca1_end:

        ; Same-section checks. An ASSERT sees a label as the section
        ; offset, so a common-area label is not yet CA1_ORIGIN plus
        ; that offset. The host proof checks those absolute addresses
        ; from the map, including app_image at the end of code_bank0.
        ASSERT (sys_image == 0)
        ASSERT (sys_image_end <= WINDOW_END)
        ASSERT (app_image_end - app_image > BOUNCE_MAX)
        ASSERT (sys_image_end - sys_image > BOUNCE_MAX)
        ASSERT (bounce_end == bounce + BOUNCE_MAX)
        ASSERT (ca1_end <= (STACK_TOP - STACK_BYTES) - CA1_ORIGIN)
        ASSERT (bbr_reset < CA1_ORIGIN)
        ASSERT (KEY_SUM == 1 + 2 + 3 + 4 + 5 + 6 + 7 + 8)
