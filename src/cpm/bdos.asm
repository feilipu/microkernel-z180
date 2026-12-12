; src/cpm/bdos.asm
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
; Per-bank CP/M 2.2 stub for the shipped system.
;
; ccp is the BDOS base. The real link pins that base at 0xE900.
; The bytes from here through bdos_block_end are one copy in each
; bank, 0x700 bytes, so the tail is 0xF000. Layout matches CPM-IDE
; 3.0 (and classic BDOS): 6 serial bytes at +0, JP fbase at +6,
; 4 error vectors at +9, then fbase. Page zero CALL 5 enters at
; +6, which is 0xE906. CALL 0 enters via bios_wboot. Absolute
; loads in the extracted BDOS hit the bank that BBR currently maps.
; The disk thread DMA-copies disk_ctx and does not copy the stack
; below bdos_stack. A stub longer than 0x700 bytes fails the page
; pad below.
;
; Functions 13-24, 27, 28, 30, 31, 33-36, and 40 run on the disk thread.
; Function 27 builds the fixed 128-byte vector in bdos_rec; function 31
; builds the fixed 8 MB DPB in bdos_dpb. 25, 26, 29, 32, 37-39 stay in this
; bank. The included fragments are cpm22bdos.asm, unchanged.

; ccp. BDOS base. Equals _cpm_bdos_head/bdos; same offsets, jumps,
; and error bytes as CPM-IDE 3.0. Call. Never directly; page zero
; CALL 5 enters at +6, CALL 0 via bios_wboot. Return. N/A.
ccp:


defc NFUNCTS            = 41
IFNDEF CNTRLC
defc CNTRLC             = 0x03
ENDIF
IFNDEF CNTRLS
defc CNTRLS             = 0x13
ENDIF
IFNDEF BS
defc BS                 = 0x08
ENDIF
IFNDEF TAB
defc TAB                = 0x09
ENDIF
IFNDEF LF
defc LF                 = 0x0A
ENDIF
IFNDEF CR
defc CR                 = 0x0D
ENDIF
IFNDEF DEL
defc DEL                = 0x7F
ENDIF
defc VER                = 2
defc REL                = 2
defc REV                = 0
defc SNH                = 0
defc SNL                = 0
IFNDEF CNTRLE
defc CNTRLE             = 5
ENDIF
IFNDEF CNTRLP
defc CNTRLP             = 16
ENDIF
IFNDEF CNTRLR
defc CNTRLR             = 18
ENDIF
IFNDEF CNTRLU
defc CNTRLU             = 21
ENDIF
IFNDEF CNTRLX
defc CNTRLX             = 24
ENDIF
IFNDEF _cpm_iobyte
defc _cpm_iobyte        = 3
ENDIF

        INCLUDE "bdos_fbase.inc"

; Functions 0..40. 38 and 39 return the zero status fbase stored.
functns:
        defw wboot, getcon, outcon, getrdr, punch, list, dircio, getiob
        defw setiob, prtstr, go_line
        IF PRODUCT
        defw fn11
        ELSE
        defw getcsts
        ENDIF
        defw getver, disk_go, disk_go, disk_go
        defw disk_go, disk_go, disk_go, disk_go, disk_go, disk_go, disk_go, disk_go
        IF PRODUCT
        defw fn24
        ELSE
        defw disk_go
        ENDIF
        defw getcrnt, putdma
        IF PRODUCT
        defw disk_go
        ELSE
        defw not_ready
        ENDIF
        defw disk_go, disk_go, getrov
; The product answers function 31 from the stub. The block matches the
; fixed 8 MB disk. The proof keeps the older static block.
        IF PRODUCT
        defw fn31
        ELSE
        defw getdpb
        ENDIF
        defw getuser, disk_go, disk_go, disk_go, disk_go, not_ready, rtn, rtn
        defw disk_go

; wboot. Warm boot. Exits a running COM via FN_KILL. With no COM,
; the product client re-enters the CCP. The other images stop with 'W'.
; Call. CALL 0 from a user program. Return. Never returns.
wboot:
        ld a, (com_mode)
        or a
        jr z, wboot_stop
        ld c, FN_KILL
        jp syscall

; wboot_stop. No COM running. Function 0 goes through the common BIOS
; entry, which keeps the TRAP split and reaches the CCP reloader.
wboot_stop:
        IF PRODUCT
        jp cpm_bios_wboot
        ELSE
        ld e, 'W'
        jp nu_fail
        ENDIF

; go_line. BDOS function 10, console line editor. Copies the caller buffer
; through bdos_line, runs the extracted ed_line, and copies it back.
; Function 10 stays in this bank. Call. params holds the caller address.
; Return. HL holds the edited length. Clobber. AF, BC, DE, HL.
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

; not_ready. Unimplemented function. Stores status 0x00FF.
; fbase cleared status, so the low byte is the whole value.
; Call. Any unready BDOS function. Return. HL holds 0x00FF. Clobber. AF, HL.
not_ready:
        ld a, 0xFF
        jp setstat

; getrov. BDOS 29, read-only vector. The two bytes live in this bank's
; disk context, so the answer needs no disk call. goback returns HL from
; status. Call. Function 29. Return. status holds the vector. Clobber. HL.
getrov:
        ld hl, (bdos_ro)
        jr set_hl

; getdpb. BDOS 31, disk parameter block. The proof table uses this
; static block. The product table uses fn31 and the 8 MB block below.
; SD reads BSH at byte 2 and shifts the free-block count left by BSH
; minus 3. Call. Function 31. Return. status holds bdos_dpb.
; Clobber. HL.
getdpb:
        ld hl, bdos_dpb
        jp set_hl

        IF PRODUCT
; fn11. BDOS 11. The status itself does not yield: outchar asks it on
; every byte. An empty console yields once here, then returns 0.
; Call. Function 11. Return. status is 00 or FF.
fn11:
        call ckconsol
        or a
        jr nz, fn11_set
        ld c, FN_YIELD
        call syscall
        xor a
fn11_set:
        jp setstat

; fn24. BDOS 24. The login vector lives in this bank. No disk call.
fn24:
        ld hl, (bdos_login)
        jp set_hl

; fn31. BDOS 31. The fixed 8 MB DPB lives in this bank. No disk call.
fn31:
        ld hl, bdos_dpb
        jp set_hl
        ENDIF

; set_hl. Store the word in HL as the result. Call. HL holds the word.
; Return. status holds it. Clobber. None.
set_hl:
        ld (status), hl
        ret

; punch. Punch device. Unimplemented; returns at once.
; list. List device. Unimplemented; returns at once.
; Call. BDOS 4 or 5. Return. Nothing. Clobber. None.
punch:
list:
        ret

; reader. Reader device. The product reads the console ring with the
; per-port raw flag set, so every byte is data and the read blocks until
; one arrives. The proof keeps EOF (0x1A). Call. BDOS 3.
; Return. A holds the byte. Clobber. AF, BC, DE, HL.
reader:
        IF PRODUCT
        jp cpm_bios_reader_body
        ELSE
        ld a, 0x1A
        ret
        ENDIF

; const. BDOS 11, console status. Binds the port and asks FN_CONST.
; Call. C holds the BDOS function. Return. A holds the status.
const:
        IF PRODUCT
        call cpm_bios_const_body
        or a
        ret z
        call cpm_bios_peek
        cp 0x0A
        jr nz, con_ready
        call cpm_bios_conin_body
        xor a
        ret
con_ready:
        ld a, 0xFF
        ret
        ELSE
        call bind_port
        ld c, FN_CONST
        jp syscall
        ENDIF

; conin. BDOS 1, console input. Binds the port and asks FN_CONIN.
; Call. C holds the BDOS function. Return. A holds the byte.
conin:
        IF PRODUCT
        jp cpm_bios_conin_body
        ELSE
        call bind_port
        ld c, FN_CONIN
        jp syscall
        ENDIF

; conout. BDOS 2, console output. Binds the port, moves C to E, and asks
; FN_CONOUT. Call. C holds the byte. Return. Sent. Clobber. AF, BC, DE.
conout:
        IF PRODUCT
        jp cpm_bios_conout_body
        ELSE
        ld e, c
        call bind_port
        ld c, FN_CONOUT
        jp syscall
        ENDIF

; bind_port. Port select for the proof image. The product console
; functions jump straight to the common bodies, so the product does
; not link this.
; The proof reads BBR: bank 0xA0 is ASCI1; every other bank is ASCI0.
; Call. Any console syscall. Return. B holds the port. Clobber. AF, B.
        IF !PRODUCT
bind_port:
        in0 a, (BBR)
        cp BBR_B
        ld b, 0
        ret nz
        ld b, 1
        ret
        ENDIF

; A is the function. C is the original E. DE is the caller's parameter.
; Stage into disk_ctx, then let the disk thread run rom_go. Function 18
; does not stage DE and does not copy an FCB back. Search 17 and 18
; leave srch_on alone. Other calls clear it. Product function 27 has
; no FCB: the disk thread builds the drive's vector and ships it in
; bdos_rec. Product function 31 has no FCB either: the disk thread
; builds the drive's DPB and ships it straight into bdos_dpb.
disk_go:
        ; Interrupts stay enabled. The disk thread is blocked in
        ; FN_ACCEPT until this syscall queues the caller, so it does
        ; not read disk_ctx during the copy. A disabled copy of the
        ; 128-byte record is longer than one ASCI character.
        ld (fn_save), a
        cp 18
        jr z, dg_call
        cp 17
        jr z, dg_stage
        push af
        xor a
        ld (srch_on), a
        pop af
        IF PRODUCT
        cp 15
        jr c, dg_call
        ELSE
        cp 13
        jr z, dg_call
        cp 14
        jr z, dg_call
        ENDIF
        cp 24
        jr z, dg_call
        IF PRODUCT
        cp 27
        jr z, dg_alv
        cp 31
        jr z, dg_call
        ENDIF
        cp 21
        jr z, dg_write
        cp 34
        jr z, dg_write
        cp 40
        jr z, dg_write
        jr dg_stage

        IF PRODUCT
; dg_alv. Function 27 cache. A hit returns bdos_rec. A miss enters the
; disk thread with no FCB. Only the function 27 branch reaches here.
; dg_stage falls into dg_call; an open or a read must not answer from
; this cache.
dg_alv:
        call alv_try
        jr nz, dg_call
        jp set_hl
        ENDIF

; dg_write. Stage a 128-byte DMA record in before the call. Covers
; functions 21, 34, and 40. Call. Interrupts stay enabled. Return.
; Record in bdos_rec. Clobber. AF, BC, DE, HL.
dg_write:
        IF !PRODUCT
        call copy_dma_in
        ENDIF
; dg_stage. Stage the 36-byte FCB into bdos_fcb. Covers the staged calls.
; Falls into dg_call. Function 27 does not.
dg_stage:
        ld hl, (params)
        ld de, bdos_fcb
        ld bc, 36
        ldir
; dg_call. Enter the kernel. Issues FN_DISK and sorts the return by
; function: search, open, read, or plain return. Call. disk_ctx staged.
; Return. HL/A hold the BDOS status per function. Clobber. AF, BC, DE, HL.
dg_call:
        ld c, FN_DISK
        call syscall
        cp 0xFF
        jr nz, dg_sorted
        ld c, FN_YIELD
        call syscall
        jr dg_call

dg_sorted:
        IF PRODUCT
        call alv_note
        ENDIF
        ld a, (fn_save)
        cp 17
        jr z, dg_srch
        cp 18
        jr z, dg_srch
        cp 15
        jr z, dg_open
        cp 16
        jr c, dg_ret
        cp 24
        jr c, dg_tail
        cp 33
        jr c, dg_ret
        ; 33-40 all need the FCB copied back. Functions 36 and 40 stop
        ; after that; 33/34/35 continue to the read/write tail.
        cp 41
        jr c, dg_tail

; dg_ret. Plain return. The ROM status already sits in HL.
dg_ret:
        ret

; dg_srch. Search return. Copies the record out when the search hit.
dg_srch:
        ld a, (status)
        inc a
        ret z
        IF !PRODUCT
        jp copy_dma_out
        ENDIF
        ret

; dg_open. Open return. Copies the FCB back on a hit. A miss returns with
; Z set (status 0xFFFF incremented to zero).
dg_open:
        call fcb_copyback
        ld a, (status)
        inc a
        ret z
        ld hl, (params)
        ex de, hl
        ld hl, bdos_fcb
        ld bc, 32
        ldir
        ret

; dg_tail. Read/write tail. Copies the FCB back, then the record on reads.
dg_tail:
        call fcb_copyback
        ld a, (fn_save)
        cp 20
        jr z, dg_read
        cp 33
        jr z, dg_read
        ret

; dg_read. Read return. Copies the record out when status is zero.
dg_read:
        ld a, (status)
        or a
        ret nz
        IF !PRODUCT
        jp copy_dma_out
        ENDIF
        ret

        IF !PRODUCT
; copy_dma_in. Stage the caller's 128-byte DMA record into bdos_rec.
; The product uses the common burst helper for a client-bank address.
; A DMA address in common memory (0xF000 and above) keeps the ldir path,
; because the helper's bank byte assumes the current bank.
; Call. bdos_dma holds the caller address. Return. Staged.
; Clobber. A, BC, DE, HL (the burst helper keeps BC/DE/HL).
copy_dma_in:
        IF PRODUCT
        ld hl, (bdos_dma)
        ld a, h
        cp 0xF0
        ld de, bdos_rec
        jr nc, cdi_ldir
        jp dma_rec
cdi_ldir:
        ld bc, 128
        ldir
        ret
        ELSE
        ld hl, (bdos_dma)
        ld de, bdos_rec
        ld bc, 128
        ldir
        ret
        ENDIF

; copy_dma_out. Copy bdos_rec back to the caller's DMA address.
; Return. Copied. Clobber. A, BC, DE, HL (the burst helper keeps the rest).
copy_dma_out:
        IF PRODUCT
        ld de, (bdos_dma)
        ld a, d
        cp 0xF0
        ld hl, bdos_rec
        jr nc, cdo_ldir
        jp dma_rec
cdo_ldir:
        ld bc, 128
        ldir
        ret
        ELSE
        ld hl, (bdos_dma)
        ex de, hl
        ld hl, bdos_rec
        ld bc, 128
        ldir
        ret
        ENDIF
        ENDIF

; fcb_copyback. Copy the opened FCB fields back to the caller. Copies the
; drive byte, EX, S2, and RC, then CR and r0 to r2. S1 is left alone.
; Call. params holds the caller FCB. Return. Copied. Clobber. AF, BC, DE, HL.
fcb_copyback:
        ld hl, (params)
        ld a, (bdos_fcb)
        ld (hl), a
        ld de, 12
        add hl, de
        ex de, hl
        ld hl, bdos_fcb+12
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        inc de
        inc hl
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        ld a, (hl)
        ld (de), a
        ld hl, (params)
        ld de, 32
        add hl, de
        ex de, hl
        ld hl, bdos_fcb+32
        ld bc, 4
        ldir
        ret

        INCLUDE "bdos_char.inc"
        INCLUDE "bdos_edit.inc"

; Console and stack. The 128 bytes under bdos_stack are the BDOS stack.
; disk_ctx starts above that label so a push cannot land in the DMA block.
; 128 bytes is 2.6 times the 48-byte stack of the DRI BDOS, and no path
; in this stub is deeper: a console call is fbase, one handler, the
; editor, getchar, and the common BIOS body, then the kernel switches
; to its own stack. The 32 bytes taken from the 160-byte reservation
; fund the function 1 input check.
bdos_dpb:
        defw 128
        IF PRODUCT
        defb 6, 63, 0
        defw 1023, 511
        ELSE
        defb 4, 15, 0
        defw 4095, 511
        ENDIF
        defb 0, 0
        defw 0, 0

bdos_line:      defs 257, 0
bdos_usrstack:  defs 2, 0
params:         defs 2, 0
autoflag:       defs 1, 0
auto:           defs 1, 0
curpos:         defs 1, 0
prtflag:        defs 1, 0
outflag:        defs 1, 0
starting:       defs 1, 0
charbuf:        defs 1, 0
                defs 128, 0
bdos_stack:

; Scratch for one disk call. The disk thread is the only reader.
ent_buf:        defs 32, 0
wild_on:        defs 1, 0
vec_free:       defs 4, 0
; Last fat_mount L seen on the disk_mount_bad path. Map-visible for the host.
mount_err:      defs 1, 0

; Per-task disk state. Field order of the search and io blocks matches
; the ROM. io_sclust is immediately followed by io_fptr.
disk_ctx:
fn_save:        defs 1, 0
eparam:         defs 1, 0
status:         defs 2, 0
bdos_dma:       defw 0x0080
bdos_user:      defs 1, 0
bdos_drive:     defs 1, 0
bdos_login:     defs 2, 0
bdos_ro:        defs 2, 0
srch_on:        defs 1, 0
srch_ofs:       defs 2, 0
srch_ext:       defs 2, 0
srch_idx:       defs 1, 0
srch_fcb:       defs 36, 0
io_sclust:      defs 4, 0
io_fptr:        defs 4, 0
io_size:        defs 4, 0
io_end:         defs 4, 0
io_mark:        defs 4, 0
io_ofs:         defs 2, 0
io_mode:        defs 1, 0
io_alloc:       defs 1, 0
io_new:         defs 1, 0
io_cr:          defs 1, 0
io_ex:          defs 1, 0
io_s2:          defs 1, 0
io_offb:        defs 2, 0
io_sec:         defs 1, 0
io_lba:         defs 4, 0
open_ok:        defs 1, 0
open_name:      defs 11, 0
open_drv:       defs 1, 0
bdos_fcb:       defs 36, 0
; The product record is not part of the context. The disk thread ships it
; separately with DMA0, so ctx_pull/ctx_push move 138 bytes, not 266.
; The proof image keeps the old context shape: its disk paths expect the
; record to ride with the context.
        IF PRODUCT
disk_ctx_end:
        ENDIF
bdos_rec:       defs 128, 0
        IF !PRODUCT
disk_ctx_end:
        ENDIF
; guard. SURVEY 1.0 computes its vector byte count as (DSM+1)/8 plus one
; when DSM&3 is nonzero. At DSM 1023 that reads one byte past the 128-byte
; vector. Keep that byte free so the tool reports the same space as STAT
; and SD. The canary moves one byte up; spawn.asm follows the symbol.
        defb 0
stub_canary:    defb 0xC3
        IF PRODUCT
; Outside disk_ctx, so a context push cannot clear a hit. client_load
; copies the ROM image and these come back as 0xFF. A program exit does
; not: ccp_reload stops at 0xE8FF.
alv_cache_drv:  defb 0xFF
alv_cache_gen:  defb 0xFF
        ENDIF

; Page pad. ccp is 0 in the size link and 0xE900 in the real link.
; The fill holds this stub at 0x700 bytes, so bdos_block_end is
; 0xF000 and the standard entry stays at ccp+6. The canary stays
; the byte before the pad. disk_ctx ends on that byte. A stub
; past the page makes this count negative and the assemble fails.
        defs (ccp + 0x700) - $, 0
bdos_block_end:
