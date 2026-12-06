; src/monitor/disk.asm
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
; SDHC sector IO and a cold FAT32 volume. The command bytes follow
; diskio_sd.c. Waits are the 256 Hz PRT, not the unbounded CSI/O spins
; in the published driver. A sector call returns C on success. Functions:
;   bitrev - reverse the 8 bits of A. Same steps as z88dk l_mirror.
;   spi_tx / spi_rx - clock one byte out / in. Each wait is 256 polls.
;   sd_read / sd_write - a 512-byte move overlaps bitrev with the shift.
;   sd_cs_wait / sd_cs_off / sd_cs_on - chip-select windows.
;   sd_clock - 80 clocks with CS released.
;   arm_ticks / sd_ready - bounded card-ready wait.
;   sd_cmd / sd_acmd41 - command frames.
;   sd_init / sd_capacity - init sequence and CSD size.
;   disk_show / disk_fs - geometry report and cold FAT32 mount.
;   fmt_guard - protective-MBR retype gate ahead of format_go.

; bitrev. Reverse the 8 bits of A. 76543210 becomes 01234567.
; 18 bytes, 70 cycles. Same steps as z88dk l_mirror. Not that object.
; The sequence is the 2014 retroprogramming bit reversal.
; Call. A set. Return. A and L reversed. Clobber. AF, L.
bitrev:

        ld l, a
        rlca
        rlca
        xor l
        and 0xAA
        xor l
        ld l, a
        rlca
        rlca
        rlca
        rrc l
        xor l
        and 0x66
        xor l
        ld l, a
        ret

; 256 polls of CNTR. Z when the selected bits are clear. NZ on timeout.
; HL stays, so a reversed byte in L and a control image in H survive.
; The published driver spins without a limit. These waits do not.
; io_idle. Both shifters clear. io_te. Transmit done. io_re. Receive done.
; in0, not tstio. The host model executes in0. It does not execute tstio.
; Call. CSI/O live. Return. Z ready. Clobber. AF, BC.
io_idle:

        push bc
        ld b, 0
; io_idle_w. Idle poll. TE and RE both clear.
io_idle_w:

        in0 a, (CNTR)
        and CNTR_TE | CNTR_RE
        jr z, io_hit
        djnz io_idle_w
        jr io_miss
; io_te. Transmit poll. TE clear.
io_te:

        push bc
        ld b, 0
io_te_w:

        in0 a, (CNTR)
        and CNTR_TE
        jr z, io_hit
        djnz io_te_w
        jr io_miss
; io_re. Receive poll. RE clear.
io_re:

        push bc
        ld b, 0
io_re_w:

        in0 a, (CNTR)
        and CNTR_RE
        jr z, io_hit
        djnz io_re_w
; io_miss. Timeout. NZ, carry clear.
io_miss:

        pop bc
        or 1
        ret
; io_hit. Ready. Z from the and survives pop bc.
io_hit:

        pop bc
        ret

; Send A on MOSI. C if the shifter accepted it.
; TE alone clocks the byte out. RE is a second shift, used by spi_rx.
; Setting both at once does not capture MISO on this CSI/O.
; The reverse runs before the wait, so it overlaps the previous shift.
; spi_tx. Clock one byte out on MOSI. Call. A holds the byte. Return. C
; set when the shifter accepted it. Clobber. AF.
spi_tx:

        push hl
        call bitrev
        call io_idle
        jr nz, stx_fail
        in0 a, (CNTR)
        or CNTR_TE
        out0 (TRDR), l
        out0 (CNTR), a
        pop hl
        scf
        ret
; stx_fail. Transmit timeout. Carry clear.
stx_fail:

        pop hl
        or a
        ret

; Receive one byte into A. TXS is released while RE is set, and the
; socket pull-up holds MOSI high. C if the shift finished.
; spi_rx. Clock one byte in from MISO. TE alone clocks out; RE is a second
; shift, used here. Setting both at once does not capture MISO.
; Call. Bus idle. Return. A holds the byte. Clobber. AF.
spi_rx:

        push hl
        call io_idle
        jr nz, srx_fail
        in0 a, (CNTR)
        or CNTR_RE
        out0 (CNTR), a
        call io_re
        jr nz, srx_fail
        in0 a, (TRDR)
        call bitrev
        pop hl
        scf
        ret
; srx_fail. Receive timeout. Carry clear.
srx_fail:

        pop hl
        or a
        ret

; sd_cs_wait. Select with settle. Raises CS, clocks 8, lowers CS. Call.
; Card idle. Return. Selected. Clobber. AF.
sd_cs_wait:

        push bc
        ld b, 0
; scw. Select loop. Clocks until the settle count expires.
scw:

        in0 a, (CNTR)
        and CNTR_TE | CNTR_RE
        jr z, scw_ok
        djnz scw
; scw_ok. Settled. Lowers CS and returns.
scw_ok:

        pop bc
        ret

; sd_cs_off. Release CS. Writes SD_CS_OFF (0x0C). Call. Any state.
; Return. Released. Clobber. AF.
sd_cs_off:

        call sd_cs_wait
        ld a, SD_CS_OFF
        out (SD_CS_PORT), a
        ld a, 0xFF
        jp spi_tx

; sd_cs_on. Assert CS. Writes SD_CS_ON (0x08): bit 2 is SD1 select,
; active low; bit 3 stays high. Return. Asserted. Clobber. AF.
sd_cs_on:

        call sd_cs_wait
        ld a, SD_CS_ON
        out (SD_CS_PORT), a
        ret

; sd_clock. 80 clocks with CS released for power-on settle.
; Call. Card fresh. Return. Clocked. Clobber. AF, B.
sd_clock:

        in0 a, (CNTR)
        and 0xF8
        or l
        out0 (CNTR), a
        ret

; HL = start snapshot. DE = limit. C if elapsed >= limit.
; ticks_hit. Watchdog trip. The 4-second bound expired.
ticks_hit:

        di
        ld de, hl
        ld hl, (tick_count)
        ld (tick_now), hl
        ei
        ld hl, (tick_now)
        or a
        sbc hl, de
        ret

; DE = tick limit. Stores the start. Uses the word at tick_arm.
; arm_ticks. Arm the bounded wait. Snapshots prt_ticks and the deadline.
; Call. PRT running. Return. Armed. Clobber. AF, HL.
arm_ticks:

        di
        ld hl, (tick_count)
        ld (tick_arm), hl
        ei
        ld (tick_lim), de
        ret

; armed_up. Test the armed wait.
; Call. arm_ticks has stored the start and the limit.
; Return. Carry set when the wait has expired.
; Clobber. AF, DE, HL. BC stays.
armed_up:

        ld hl, (tick_arm)
        call ticks_hit
        push hl
        ld de, (tick_lim)
        or a
        sbc hl, de
        pop hl
        ccf
        ret

; Read until 0xFF or the armed limit. C means ready.
; sd_ready. Bounded card-ready wait. Polls asm_sd_read_byte until 0xFF or
; the 1024-tick bound; a miss stores ERR_CARD_REMOVED (0x02). Elapsed time
; is modular so a wrap neither expires early nor extends. Call. Command
; sent. Return. Carry set on ready. Clobber. AF, BC, HL.
sd_ready:

        ld de, SD_TICKS_1S
        call arm_ticks
; sdr_lp. Ready poll. One read per pass.
sdr_lp:

        call armed_up
        jr c, sdr_to
        call spi_rx
        jr nc, sdr_to
        cp 0xFF
        jr nz, sdr_lp
        scf
        ret
; sdr_to. Ready timeout. Stores the removed code and returns clear.
sdr_to:

        or a
        ret

; Data token 0xFE. A register read can answer in a few bytes. A sector
; can take milliseconds, so this waits one second. C if the token arrived.
; sd_token. Data token wait. Waits for the 0xFE start token, bounded the
; same way. Call. Read command sent. Return. Carry set on token.
sd_token:

        ld de, SD_TICKS_1S
        call arm_ticks
; sdt_lp. Token poll. One read per pass.
sdt_lp:

        call armed_up
        jr c, sdt_to
        call spi_rx
        jr nc, sdt_to
        cp 0xFE
        jr nz, sdt_lp
        scf
        ret
; sdt_to. Token timeout. Returns clear.
sdt_to:

        or a
        ret

; B = command 0..63. cmd_arg is little-endian. C and A = R1 on success.
; sd_cmd. Command frame. Sends the 6-byte frame with CRC and returns R1.
; Call. A holds the command, HL the argument. Return. A holds R1.
; Clobber. AF, HL.
sd_cmd:

        ld a, b
        or a
        jr z, sdc_go
        call sd_ready
        jr nc, sdc_fail
; sdc_go. Frame send. Clocks the bytes and the CRC.
sdc_go:

        ld a, b
        or 0x40
        call spi_tx
        jr nc, sdc_fail
        ld a, (cmd_arg+3)
        call spi_tx
        jr nc, sdc_fail
        ld a, (cmd_arg+2)
        call spi_tx
        jr nc, sdc_fail
        ld a, (cmd_arg+1)
        call spi_tx
        jr nc, sdc_fail
        ld a, (cmd_arg)
        call spi_tx
        jr nc, sdc_fail
        ld a, b
        or a
        jr z, sdc_crc0
        cp 8
        jr z, sdc_crc8
        ld a, 0xA5
        jr sdc_crc
; sdc_crc0. Fixed CRC path. CMD0/CMD8 use their baked CRCs.
sdc_crc0:

        ld a, 0x95
        jr sdc_crc
; sdc_crc8. CRC7 path. Computes the frame CRC for other commands.
sdc_crc8:

        ld a, 0x87
; sdc_crc. CRC byte out. Clocks the CRC7 plus stop bit.
sdc_crc:

        call spi_tx
        jr nc, sdc_fail
        call spi_rx
        jr nc, sdc_fail
        ld c, 8
; sdc_r1. R1 read. Clocks until the busy bits clear.
sdc_r1:

        call spi_rx
        jr nc, sdc_fail
        bit 7, a
        jr z, sdc_ok
        dec c
        jr nz, sdc_r1
; sdc_fail. Command failed. Returns the R1 code.
sdc_fail:

        or a
        ret
; sdc_ok. Command accepted. Returns R1.
sdc_ok:

        scf
        ret

; sd_arg0. Zero-argument command. Sends with HL = 0.
sd_arg0:

        xor a
        ld (cmd_arg), a
        ld (cmd_arg+1), a
        ld (cmd_arg+2), a
        ld (cmd_arg+3), a
        ret

; sd_acmd41. ACMD41 init loop. Sends CMD55+CMD41 until the card leaves
; idle or the try count expires. Call. Card reset. Return. Carry set when
; ready. Clobber. AF, BC, HL.
sd_acmd41:

        call sd_arg0
        ld b, 55
        call sd_cmd
        ret nc
        cp 0x02
        jr nc, sdc_fail
        ld hl, cmd_arg+3
        ld (hl), 0x40
        dec hl
        ld (hl), 0
        dec hl
        ld (hl), 0
        dec hl
        ld (hl), 0
        ld b, 41
        jp sd_cmd

; sd_read4. Four-byte read. Reads a big-endian word (CSD/CID field).
; Call. Data phase. Return. HLDE holds the bytes. Clobber. AF.
sd_read4:

        ld hl, secbuf
        ld b, 4
; sdr4. Word byte loop. Four bytes, MSB first.
sdr4:

        call spi_rx
        ret nc
        ld (hl), a
        inc hl
        djnz sdr4
        scf
        ret

; C on an SDHC card. Card sector count is left in totsec.
; sd_init. Card init sequence. 80 clocks, CMD0, CMD8, ACMD41 loop, CMD58.
; SDSC is refused; the capacity comes from a version-2 CSD.
; Call. Shell boot. Return. Carry set on an SDHC card. Clobber. AF, BC, HL.
sd_init:

        call fsi_flush
        xor a
        ld (card_ok), a
        ld (vol_ok), a
        ld (ls_fok), a
        ld (fsi_dirty), a
        ld l, CNTR_SS_DIV_160
        call sd_clock
        call sd_cs_off
        ld b, 10
; sdi_clk. Init clocks. 80 with CS released.
sdi_clk:

        ld a, 0xFF
        call spi_tx
        jp nc, sdi_fail
        djnz sdi_clk
        call sd_cs_on
        ld de, SD_TICKS_4S
        call arm_ticks
; sdi_cmd0. Software reset. CMD0 to idle state.
sdi_cmd0:

        call armed_up
        jp c, sdi_fail
        call sd_arg0
        ld b, 0
        call sd_cmd
        jr nc, sdi_drain
        cp 0x01
        jr z, sdi_cmd8
; sdi_drain. Drain to idle. Spins until R1 is 0x01.
sdi_drain:

        ld a, 0xFD
        call spi_tx
        jr nc, sdi_fail
        ld hl, 520
; sdi_dr. Drain read. One R1 poll.
sdi_dr:

        call spi_rx
        jr nc, sdi_fail
        dec hl
        ld a, h
        or l
        jr nz, sdi_dr
        jr sdi_cmd0
; sdi_cmd8. Voltage check. CMD8 with the 0x1AA pattern.
sdi_cmd8:

        ld b, 8
        ld hl, cmd_arg
        ld (hl), 0xAA
        inc hl
        ld (hl), 0x01
        inc hl
        ld (hl), 0
        inc hl
        ld (hl), 0
        call sd_cmd
        jr nc, sdi_fail
        cp 0x01
        jr nz, sdi_fail
        call sd_read4
        jr nc, sdi_fail
        ld a, (secbuf+2)
        cp 0x01
        jr nz, sdi_fail
        ld a, (secbuf+3)
        cp 0xAA
        jr nz, sdi_fail
        ld de, SD_TICKS_4S
        call arm_ticks
; sdi_41. ACMD41 loop. Until ready or tries expire.
sdi_41:

        call armed_up
        jr c, sdi_fail
        call sd_acmd41
        jr nc, sdi_41
        or a
        jr nz, sdi_41
        call sd_arg0
        ld b, 58
        call sd_cmd
        jr nc, sdi_fail
        or a
        jr nz, sdi_fail
        call sd_read4
        jr nc, sdi_fail
        ld a, (secbuf)
        and 0x40
        jr z, sdi_fail
        ld l, CNTR_SS_DIV_20
        call sd_clock
        ld a, 1
        ld (card_ok), a
        call sd_cs_off
        scf
        ret
; sdi_fail. Init failed. Returns clear.
sdi_fail:

        call sd_cs_off
        or a
        ret

; CMD9. totsec = (C_SIZE+1) << 10 for CSD version 2.
; sd_capacity. Read capacity. CMD9 + CMD10, C_SIZE from CSD bits 5-0 of
; byte 7. Call. Initialised. Return. totsec/fatsz staged. Clobber. AF, HL.
sd_capacity:

        call sd_cs_on
        call sd_arg0
        ld b, 9
        call sd_cmd
        jr nc, sdc_capx
        or a
        jr nz, sdc_capx
        call sd_token
        jr nc, sdc_capx
; sdc_body. CSD body read. Collects the register bytes.
sdc_body:

        ld hl, secbuf
        ld b, 16
; sdc_b. CSD byte. One byte per pass.
sdc_b:

        call spi_rx
        jr nc, sdc_capx
        ld (hl), a
        inc hl
        djnz sdc_b
        call spi_rx
        call spi_rx
        ld a, (secbuf)
        and 0xC0
        cp 0x40
        jr nz, sdc_capx
        ld a, (secbuf+7)
        and 0x3F
        ld (totsec+2), a
        ld a, (secbuf+8)
        ld (totsec+1), a
        ld a, (secbuf+9)
        ld (totsec), a
        xor a
        ld (totsec+3), a
        ld hl, totsec
        call u32_inc
        ld b, 10
; sdc_sh. Capacity shift. Extracts C_SIZE from the CSD bits.
sdc_sh:

        ld hl, totsec
        call u32_shl1
        djnz sdc_sh
        call sd_cs_off
        scf
        ret
; sdc_capx. Capacity store. Writes totsec and fatsz.
sdc_capx:

        call sd_cs_off
        or a
        ret

; Print the CSD size, then FAT32 if sector 0 or its first MBR partition is one.
; A SanDisk 16 GB card is 31116288 sectors, 15931539456 bytes.
; disk_show. Geometry report. Prints the sector and byte counts after a
; successful mount. Call. Mounted. Return. Reported.
disk_show:

        call put_sectors
        ld hl, s_sectors
        call put_str
        call put_bytes
        ld hl, s_bytes
        call put_str
        call disk_fs
        ld hl, s_fmt
        jr c, dsh_p
        ld hl, s_nofat
; dsh_p. Geometry print. Emits one count line.
dsh_p:

        jp put_str

; C if secbuf is a FAT32 boot sector.
; vbr_fat32. FAT32 VBR check. Verifies the signature, the sector size,
; the cluster size, the reserved count, and the FAT count against the
; same BPB rules the linked minifat mount enforces, then the name.
; A display hit therefore implies the walker would also mount.
; Call. Sector 0 staged. Return. Carry set on a valid volume.
vbr_fat32:

        ld a, (secbuf+510)
        cp 0x55
        jr nz, vf_no
        ld a, (secbuf+511)
        cp 0xAA
        jr nz, vf_no
        ld a, (secbuf+11)
        or a
        jr nz, vf_no
        ld a, (secbuf+12)
        cp 2
        jr nz, vf_no
        ld a, (secbuf+13)
        or a
        jr z, vf_no
        cp 65
        jr nc, vf_no
        ld b, a
        dec b
        and b
        jr nz, vf_no
        ld a, (secbuf+14)
        ld b, a
        ld a, (secbuf+15)
        or b
        jr z, vf_no
        ld a, (secbuf+16)
        cp 1
        jr c, vf_no
        cp 3
        jr nc, vf_no
        ld hl, secbuf+82
        ld de, fat_name
        ld b, 8
; vf_l. VBR field loop. Checks each header field.
vf_l:

        ld a, (de)
        cp (hl)
        jr nz, vf_no
        inc hl
        inc de
        djnz vf_l
        scf
        ret
; vf_no. VBR mismatch. Returns clear.
vf_no:

        or a
        ret

; C if the card has a FAT32 volume at LBA 0, behind MBR type 0x0B or 0x0C,
; or in the first 16 GPT entries of a protective MBR (type 0xEE).
; disk_fs. Cold FAT32 mount. Formats the checks above into the mount;
; the card is SC131 SD on the clocked serial port. Chip select is external
; port 0x0C: 0x08 selects, 0x0C releases. Call. Card ready. Return. Carry
; set on mount. Clobber. AF, BC, DE, HL.
disk_fs:

        ld hl, const0
        call lba_load
        call sd_read
        jr nc, dfs_no
        call vbr_fat32
        jp c, vol_mount
        ld a, (secbuf+510)
        cp 0x55
        jr nz, dfs_no
        ld a, (secbuf+511)
        cp 0xAA
        jr nz, dfs_no
; dfs_ee. Protective-MBR gate. Any of the four primary slots holding $EE
; wins the GPT walk, matching the linked minifat walker (four-slot loop
; over MBR_PTE, normative in mini-fat.md). Slot 0 $0B/$0C below is only
; the legacy probe for cards with no protective entry at all.
        ld hl, secbuf+450
        ld b, 4
dfs_ee:
        ld a, (hl)
        cp 0xEE
        jp z, disk_gpt
        ld de, 16
        add hl, de
        djnz dfs_ee
        ld a, (secbuf+450)
        cp 0x0B
        jr z, dfs_p
        cp 0x0C
        jr z, dfs_p
        jr dfs_no
; dfs_p. Mount print. Emits the volume line.
dfs_p:

        ld hl, secbuf+454
        call lba_load
        call sd_read
        jr nc, dfs_no
        call vbr_fat32
        jp c, vol_mount
        jr dfs_no
; dfs_no. Mount failed. Prints 'no FAT'.
dfs_no:

        or a
        ret

; vbr_fat32 already matched. lba is the volume start. secbuf is the VBR.
; A FAT32 size of zero, or a root cluster below 2, stays a display hit
; and does not set vol_ok. Otherwise fatbase, database, rootlba, fatsz,
; vol_csize, vol_res, and vol_nfats match the BPB. Call. VBR in secbuf.
; Return. Carry set. vol_ok set only for a usable BPB. Clobber. AF, BC, HL.
vol_mount:

        xor a
        ld (vol_ok), a
        ld hl, fatsz
        ld de, secbuf+36
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (fatsz)
        ld hl, fatsz+1
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jp z, vm_keep
        ld hl, work
        ld de, secbuf+44
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld de, const2
        call u32_cmp
        jp c, vm_keep
        ld a, (secbuf+13)
        ld (vol_csize), a
        ld a, (secbuf+16)
        ld (vol_nfats), a
        ld hl, (secbuf+14)
        ld (vol_res), hl
        ld hl, fatbase
        ld de, lba
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld de, const0
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, (vol_res)
        ld (work), hl
        ld hl, fatbase
        ld de, work
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, database
        ld de, fatbase
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (vol_nfats)
vm_fats:

        or a
        jr z, vm_root
        push af
        ld hl, database
        ld de, fatsz
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        pop af
        dec a
        jr vm_fats
vm_root:

        ld hl, work
        ld de, secbuf+44
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, rootclus
        ld de, work
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld de, const2
        call u32_sub
        jp c, vm_keep
        ld a, (vol_csize)
; vm_sh. Root shift. u32_shl1 loads A, so the count is pushed.
vm_sh:

        srl a
        jr z, vm_add
        push af
        ld hl, work
        call u32_shl1
        pop af
        jr vm_sh
vm_add:

        ld hl, rootlba
        ld de, database
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, rootlba
        ld de, work
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, nclst
        ld de, secbuf+32
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (nclst)
        ld hl, nclst+1
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, vm_set
        ld hl, work
        call u32_zero
        ld hl, (vol_res)
        ld (work), hl
        ld hl, nclst
        ld de, work
        call u32_sub
        ld a, (vol_nfats)
vm_nf:

        or a
        jr z, vm_div
        push af
        ld hl, nclst
        ld de, fatsz
        call u32_sub
        pop af
        dec a
        jr vm_nf
vm_div:

        ld a, (vol_csize)
vm_cs:

        srl a
        jr z, vm_set
        push af
        ld hl, nclst
        call u32_shr1
        pop af
        jr vm_cs
vm_set:

        ld hl, part_lba
        ld de, lba
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        xor a
        ld (ls_fok), a
        ld (fsi_dirty), a
        ld a, 1
        ld (vol_ok), a
vm_keep:

        scf
        ret

; C when a usable FAT32 BPB is mounted. Does not init the card again
; when vol_ok is already set. The first mount calls sd_init. HL stays.
; Call. Shell. Return. Carry set on a mount. Clobber. AF, BC, DE.
ensure_vol:

        push hl
        ld a, (vol_ok)
        or a
        jr nz, ev_yes
        call sd_init
        jr nc, ev_fail
        call disk_fs
        ld a, (vol_ok)
        or a
        jr z, ev_fail
ev_yes:

        pop hl
        scf
        ret
; ev_fail. Mount failed. HL is restored. Carry is clear.
ev_fail:

        pop hl
        or a
        ret

; Protective MBR. Header is LBA 1. work keeps the entry-array LBA.
; The first FAT32 boot sector among 16 entries wins.
disk_gpt:
        ld hl, const1
        call lba_load
        call sd_read
        jp nc, dfs_no
        ld hl, secbuf
        ld de, efi_sig
        ld b, 8
dg_sig:
        ld a, (de)
        cp (hl)
        jp nz, dfs_no
        inc hl
        inc de
        djnz dg_sig
; dg_hdr. Header validation. HeaderSize must be 92 with high bytes zero,
; the entry count must be nonzero (the fixed 16-entry walk below is the
; clamp for counts above 16, mirroring the walker), the array LBA must be
; nonzero and below $10000000, and the entry size must be 128.
; All exits rejoin the common dfs_no miss path.
        ld a, (secbuf+12)
        cp 92
        jp nz, dfs_no
        ld hl, secbuf+13
        ld b, 3
        xor a
dg_hsz:
        or (hl)
        inc hl
        djnz dg_hsz
        or a
        jp nz, dfs_no
        ld hl, secbuf+80
        ld b, 4
        xor a
dg_cnt:
        or (hl)
        inc hl
        djnz dg_cnt
        or a
        jp z, dfs_no
        ld hl, secbuf+72
        ld b, 8
        xor a
dg_alz:
        or (hl)
        inc hl
        djnz dg_alz
        or a
        jp z, dfs_no
        ld hl, secbuf+76
        ld b, 4
dg_hi:
        ld a, (hl)
        or a
        jp nz, dfs_no
        inc hl
        djnz dg_hi
; dg_ab. Array-LBA 28-bit bound. Byte 3 at or above $10 is outside the
; walker range, so the display refuses it too.
        ld a, (secbuf+75)
        cp 0x10
        jp nc, dfs_no
        ld a, (secbuf+84)
        cp 128
        jp nz, dfs_no
        ld a, (secbuf+85)
        or a
        jp nz, dfs_no
        ld a, (secbuf+86)
        or a
        jp nz, dfs_no
        ld a, (secbuf+87)
        or a
        jp nz, dfs_no
        ld hl, work
        ld de, secbuf+72
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
; try_cs here counts walked GPT entries 0-15. The byte is phase-shared
; (geometry fit and the format root loop reuse it); only one phase runs
; at a time, so no live value crosses into this walk.
        xor a
        ld (try_cs), a
dg_ent:
        ld hl, lba
        ld de, work
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (try_cs)
        srl a
        srl a
        or a
        jr z, dg_sec
        ld b, a
dg_add:
        ld hl, lba
        call u32_inc
        djnz dg_add
dg_sec:
        call sd_read
        jp nc, dfs_no
        ld a, (try_cs)
        and 3
        ld hl, secbuf
        jr z, dg_guid
        ld de, 128
dg_off:
        add hl, de
        dec a
        jr nz, dg_off
dg_guid:
        push hl
        ld b, 16
        ld c, 0
dg_z:
        ld a, (hl)
        or c
        ld c, a
        inc hl
        djnz dg_z
        pop hl
        ld a, c
        or a
        jr z, dg_next
        push hl
        ld de, 36
        add hl, de
        ld b, 4
dg_sh:
        ld a, (hl)
        or a
        jr nz, dg_skip
        inc hl
        djnz dg_sh
; dg_fb. Entry FirstLBA 28-bit bound. hl is entry+40; byte 3 of the LBA
; is five back. At or above $10 the walker would reject the entry, so the
; display skips it the same way. An all-zero FirstLBA falls through to a
; harmless VBR miss on LBA 0 instead.
        dec hl
        dec hl
        dec hl
        dec hl
        dec hl
        ld a, (hl)
        cp 0x10
        pop hl
        jr nc, dg_next
        ld de, 32
        add hl, de
        call lba_load
        call sd_read
        jp nc, dfs_no
        call vbr_fat32
        jp c, vol_mount
        jr dg_next
dg_skip:
        pop hl
dg_next:
        ld a, (try_cs)
        inc a
        ld (try_cs), a
; Fixed 16-entry walk: the cap the walker clamps large counts to.
        cp 16
        jp c, dg_ent
        jp dfs_no

; sd_read. Read the sector at lba into secbuf.
; Call. lba set. Return. Carry set when the sector is stored.
; Carry clear when the card refuses. Clobber. AF, BC, DE, HL.
sd_read:
        ld a, LED_SLOW
        call led_enter
        ld hl, cmd_arg
        ld de, lba
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        call sd_cs_on
        ld b, 17
        call sd_cmd
        jr nc, sdr_x
        or a
        jr nz, sdr_x
        call sd_token
        jr nc, sdr_x
; 512 bytes. Start the next RE, then reverse the byte just read.
; H holds CNTR with RE set. B counts 256 words. The last read leaves
; the shifter idle, so the two CRC bytes use spi_rx.
sdr_body:
        ld hl, secbuf
        ex de, hl
        in0 a, (CNTR)
        or CNTR_RE
        ld h, a
        out0 (CNTR), a
        ld b, 0
        jr srb_lo
; srb_hi. Even byte of the pair. The raw odd byte is still in A.
srb_hi:
        out0 (CNTR), h
        call bitrev
        ld (de), a
        inc de
; srb_lo. Odd byte. Start the following byte before the reverse.
srb_lo:
        call io_re
        jr nz, sdr_x
        in0 a, (TRDR)
        out0 (CNTR), h
        call bitrev
        ld (de), a
        inc de
        call io_re
        jr nz, sdr_x
        in0 a, (TRDR)
        djnz srb_hi
        call bitrev
        ld (de), a
        call spi_rx
        call spi_rx
        call sd_cs_off
        call led_leave
        scf
        ret
sdr_x:
        call sd_cs_off
        call led_leave
        or a
        ret

; sd_write. Write secbuf to the sector at lba.
; Call. lba set. secbuf holds the sector.
; Return. Carry set when the card accepts the sector.
; Carry clear when the card refuses. Clobber. AF, BC, DE, HL.
sd_write:
        ld a, LED_FAST
        call led_enter
        ld hl, cmd_arg
        ld de, lba
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        call sd_cs_on
        ld b, 24
        call sd_cmd
        jr nc, sdw_x
        or a
        jr nz, sdw_x
        call sd_ready
        jr nc, sdw_x
        ld a, 0xFE
        call spi_tx
        jr nc, sdw_x
; 512 bytes. Reverse the next byte while the previous TE runs.
; The token shift is still in flight here. Drain the last TE before CRC.
        ld hl, secbuf
        ex de, hl
        in0 a, (CNTR)
        or CNTR_TE
        ld h, a
        ld b, 0
sdw_b:
        ld a, (de)
        call bitrev
        call io_te
        jr nz, sdw_x
        out0 (TRDR), l
        out0 (CNTR), h
        inc de
        ld a, (de)
        call bitrev
        call io_te
        jr nz, sdw_x
        out0 (TRDR), l
        out0 (CNTR), h
        inc de
        djnz sdw_b
        call io_te
        jr nz, sdw_x
        ld a, 0xFF
        call spi_tx
        jr nc, sdw_x
        ld a, 0xFF
        call spi_tx
        jr nc, sdw_x
        call spi_rx
        jr nc, sdw_x
        and 0x1F
        cp 0x05
        jr nz, sdw_x
        call sd_cs_off
        call led_leave
        scf
        ret
sdw_x:
        call sd_cs_off
        call led_leave
        or a
        ret

; u32_* helpers. The monitor links no minifat (reuse.md), so the
; display path carries its own dword arithmetic beside the walker's.
; Load-bearing duplication by architecture; do not unify.
; u32_inc. Add 1 to the dword at HL.
; Call. HL points at the low byte. Return. Value plus 1.
; Clobber. AF, HL. BC and DE stay.
u32_inc:
        push bc
        ld b, 4
        scf
u32i:
        ld a, (hl)
        adc a, 0
        ld (hl), a
        inc hl
        djnz u32i
        pop bc
        ret

; u32_shl1. Shift the dword at HL left one bit.
; Call. HL points at the low byte. Return. Shifted.
; Clobber. AF, HL. BC and DE stay.
u32_shl1:
        push bc
        or a
        ld b, 4
u32s:
        ld a, (hl)
        rl a
        ld (hl), a
        inc hl
        djnz u32s
        pop bc
        ret

; u32_shr1. Shift the dword at HL right one bit.
; Call. HL points at the low byte. Return. Shifted.
; Clobber. AF, HL. BC and DE stay.
u32_shr1:
        push bc
        inc hl
        inc hl
        inc hl
        or a
        ld b, 4
u32r:
        ld a, (hl)
        rr a
        ld (hl), a
        dec hl
        djnz u32r
        pop bc
        ret

; u32_sub. Subtract the dword at DE from the dword at HL.
; Call. HL and DE point at the low bytes. Return. Carry set on borrow.
; HL stays. DE moves past the dword.
; Clobber. AF, DE. BC and HL stay.
u32_sub:
        push bc
        push hl
        ld b, 4
        or a
u32sb:
        ld a, (de)
        ld c, a
        ld a, (hl)
        sbc a, c
        ld (hl), a
        inc hl
        inc de
        djnz u32sb
        pop hl
        pop bc
        ret

; u32_copy is inlined at each site. HL is the destination and DE is
; the source. Both advance four bytes. BC stays. The last inc de
; sets the flags and leaves carry unchanged.

; u32_cmp. Compare the dword at HL with the dword at DE.
; Call. Both point at the low byte.
; Return. Carry set when (HL) < (DE). Z when equal.
; Clobber. AF. BC, DE, and HL stay.
u32_cmp:
        push bc
        push hl
        push de
        ld bc, 3
        add hl, bc
        ex de, hl
        add hl, bc
        ex de, hl
        ld b, 4
u32k:
        ld a, (de)
        cp (hl)
        jr nz, u32kd
        dec hl
        dec de
        djnz u32k
        pop de
        pop hl
        pop bc
        xor a
        ret
u32kd:
        ccf
        pop de
        pop hl
        pop bc
        ret

; u32_zero. Store 0 in the dword at HL.
; Call. HL points at the low byte. Return. Cleared. HL stays.
; Clobber. AF. BC, DE, and HL stay.
u32_zero:
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        dec hl
        dec hl
        dec hl
        ret

; Largest cluster size that is still FAT32, else NC.
; totsec is already set. Fills csize, fatsz, nclst, database.
geom_pick:
        ld a, 64
        ld (try_cs), a
geom_sz:
        ld hl, fatsz
        ld (hl), 1
        inc hl
        ld (hl), 0
        inc hl
        ld (hl), 0
        inc hl
        ld (hl), 0
        ld b, 8
geom_it:
        push bc
        call geom_step
        pop bc
        jr nc, geom_next
        djnz geom_it
        call geom_ok
        ret c
geom_next:
        ld a, (try_cs)
        srl a
        ld (try_cs), a
        or a
        jr nz, geom_sz
        or a
        ret

; One fatsz estimate. C if the arithmetic fitted.
geom_step:
        ld hl, work
        ld de, totsec
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld de, fatsz
        call u32_sub
        ret c
        ld hl, work
        ld de, fatsz
        call u32_sub
        ret c
        ld hl, work
        ld de, const32
        call u32_sub
        ret c
        ld a, (try_cs)
        ld b, a
geom_div:
        srl b
        jr z, geom_nd
        ld hl, work
        call u32_shr1
        jr geom_div
geom_nd:
        ld hl, nclst
        ld de, work
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld de, nclst
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld de, const2
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, work
        ld de, const127
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld b, 7
geom_need:
        ld hl, work
        call u32_shr1
        djnz geom_need
        ld hl, fatsz
        ld de, work
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        scf
        ret

; C if this csize is a stable FAT32.
geom_ok:
        ld hl, nclst
        ld de, fat32_min
        call u32_cmp
        jr c, geom_bad
        ld hl, nclst
        ld de, fat32_max
        call u32_cmp
        jr c, geom_fit
        ret nz
geom_fit:
        ld hl, fatsz
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, geom_bad
        ld a, (fatsz+2)
        cp 0x20
        jr nc, geom_bad
        ld a, (fatsz+3)
        or a
        jr z, geom_take
geom_bad:
        or a
        ret
geom_take:
        ld a, (try_cs)
        ld (vol_csize), a
        ld hl, 32
        ld (vol_res), hl
        ld hl, database
        ld (hl), 32
        inc hl
        xor a
        ld (hl), a
        inc hl
        ld (hl), a
        inc hl
        ld (hl), a
        dec hl
        dec hl
        dec hl
        ld de, fatsz
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, database
        ld de, fatsz
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, fatbase
        ld de, const32
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, rootlba
        ld de, database
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, 2
        ld (vol_nfats), a
        scf
        ret

; u32_add is inlined at each site. The dword at DE is added into HL.
; HL stays. DE advances. Carry is the high-byte overflow.
; The four dec hl leave Z from the last dec, not from the sum.

sec_zero:
        ld hl, secbuf
        ld de, secbuf+1
        ld bc, 511
        ld (hl), 0
        ldir
        ret

; Write secbuf to the LBA in lba.
put_lba:
        call sd_write
        ret

get_lba:
        call sd_read
        ret

; lba = the 32-bit value at HL.
lba_load:
        ld de, lba
        ld b, 4
llb:
        ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz llb
        ret

vbr_store:
        call sec_zero
        ld hl, secbuf
        ld (hl), 0xEB
        inc hl
        ld (hl), 0x3C
        inc hl
        ld (hl), 0x90
        ld hl, oem_name
        ld de, secbuf+3
        ld bc, 8
        ldir
        ld hl, secbuf+11
        ld (hl), 0
        inc hl
        ld (hl), 2
        ld a, (vol_csize)
        ld (secbuf+13), a
        ld hl, (vol_res)
        ld (secbuf+14), hl
        ld a, 2
        ld (secbuf+16), a
        ld a, 0xF8
        ld (secbuf+21), a
        ld hl, totsec
        ld de, secbuf+32
        ld bc, 4
        ldir
        ld hl, fatsz
        ld de, secbuf+36
        ld bc, 4
        ldir
        ld hl, 2
        ld (secbuf+44), hl
        ld hl, 1
        ld (secbuf+48), hl
        ld hl, 6
        ld (secbuf+50), hl
        ld a, 0x80
        ld (secbuf+64), a
        ld a, 0x29
        ld (secbuf+66), a
        ld hl, vol_name
        ld de, secbuf+71
        ld bc, 11
        ldir
        ld hl, fat_name
        ld de, secbuf+82
        ld bc, 8
        ldir
        ld a, 0x55
        ld (secbuf+510), a
        ld a, 0xAA
        ld (secbuf+511), a
        ret

fsinfo_store:
        call sec_zero
        ld hl, secbuf
        ld (hl), 0x52
        inc hl
        ld (hl), 0x52
        inc hl
        ld (hl), 0x61
        inc hl
        ld (hl), 0x41
        ld hl, secbuf+484
        ld (hl), 0x72
        inc hl
        ld (hl), 0x72
        inc hl
        ld (hl), 0x41
        inc hl
        ld (hl), 0x61
        ld hl, work
        ld de, nclst
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        call u32_dec
        jr c, fsi_none
        ld hl, secbuf+488
        ld de, work
        ld b, 4
fsi_cnt:
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz fsi_cnt
        jr fsi_nxt
fsi_none:
        ld hl, secbuf+488
        ld b, 4
        ld a, 0xFF
fsi_cu:
        ld (hl), a
        inc hl
        djnz fsi_cu
fsi_nxt:
        ld hl, secbuf+492
        ld b, 4
        ld a, 0xFF
fsi_nx:
        ld (hl), a
        inc hl
        djnz fsi_nx
        ld a, 0x55
        ld (secbuf+510), a
        ld a, 0xAA
        ld (secbuf+511), a
        ret

fat_head:
        call sec_zero
        ld hl, secbuf
        ld (hl), 0xF8
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0x0F
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0x0F
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0xFF
        inc hl
        ld (hl), 0x0F
        ret

; fmt_guard. GPT format gate. format_go replaces LBA 0 with an MBR, so a
; card with a protective MBR loses its partition table. Read
; LBA 0 first and scan the four primary slots for $EE, the same any-slot
; rule as the dfs_ee mount gate. A hit prints the hazard and demands the
; volunteered word retyped on the console; an empty or mismatched line
; aborts with no write run. No protective entry formats without asking.
; An unreadable sector 0 also aborts; the layout stayed unproven.
; Call. card_ok set, totsec filled. Return. C to format, NC when refused
; and the reason line is already printed. Clobber. AF, BC, DE, HL.
fmt_guard:
        ld hl, const0
        call lba_load
        call sd_read
        jr nc, fg_nod
        ld hl, secbuf+450
        ld b, 4
fg_ee:
        ld a, (hl)
        cp 0xEE
        jr z, fg_haz
        ld de, 16
        add hl, de
        djnz fg_ee
        scf
        ret
; fg_haz. Hazard print. Ask once; the retyped line decides.
fg_haz:
        ld hl, s_gpthaz
        call put_str
        ld hl, s_gptask
        call put_str
        call getline
        ld hl, line
        call skip_sp
        ld de, s_yes
        call cmd_is
        jr nz, fg_no
        scf
        ret
; fg_no. Retype refused. Aborts with the card untouched.
fg_no:
        ld hl, s_fmtno
        call put_str
        or a
        ret
; fg_nod. Sector 0 unreadable. Refuses for want of a layout verdict.
fg_nod:
        ld hl, s_nodisk
        call put_str
        or a
        ret

; Format entry. The first instruction is a jump. The bytes under it
; keep the seated routine's length, so every later address stays put.
; flash compares sector 0 and will not program this image if it moved.
format_go:
        jp fmt_mbr
        or a
        ret z
        call geom_pick
        ret nc
        call vbr_store
        ld hl, const0
        call lba_load
        call put_lba
        ret nc
        ld hl, const6
        call lba_load
        call put_lba
        ret nc
        call fsinfo_store
        ld hl, const1
        call lba_load
        call put_lba
        ret nc
        ld hl, const7
        call lba_load
        call put_lba
        ret nc
        call fat_head
        ld hl, lba
        ld de, const32
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        call put_lba
        ret nc
        ld hl, lba
        ld de, fatsz
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        call put_lba
        ret nc
        call sec_zero
        ld hl, work
        ld de, fatsz
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        call u32_dec
        ret c
fmt_z:
        ld hl, work
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jp z, fmt_root
        ld hl, lba
        ld de, const1
        call u32_sub
        ; lba was fat1 end. Walk both FATs by a counted loop instead.
        jr fmt_rest
fmt_rest:
        ld hl, lba
        ld de, const32
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, lba
        call u32_inc
        ld hl, work
        ld de, fatsz
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        call u32_dec
fmt_loop:
        ld hl, work
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jr z, fmt_second
        call put_lba
        ret nc
        ld hl, lba
        call u32_inc
        ld hl, work
        call u32_dec
        jr fmt_loop
fmt_second:
        ld hl, lba
        ld de, const32
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, lba
        ld de, fatsz
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        ld hl, lba
        call u32_inc
        ld hl, work
        ld de, fatsz
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        call u32_dec
fmt_loop2:
        ld hl, work
        ld a, (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        inc hl
        or (hl)
        jp z, fmt_root
        call put_lba
        ret nc
        ld hl, lba
        call u32_inc
        ld hl, work
        call u32_dec
        jr fmt_loop2
fmt_root:
        call sec_zero
        ld hl, database
        call lba_load
        ld a, (vol_csize)
        ld (try_cs), a
fmt_r:
        call put_lba
        ret nc
        ld hl, lba
        call u32_inc
        ld hl, try_cs
        dec (hl)
        jr nz, fmt_r
        ld hl, rootclus
        ld de, const2
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, 1
        ld (vol_ok), a
        scf
        ret
        defs 2

u32_dec:
        push bc
        ld b, 4
        or a
        scf
u32d:
        ld a, (hl)
        sbc a, 0
        ld (hl), a
        inc hl
        djnz u32d
        dec hl
        dec hl
        dec hl
        dec hl
        pop bc
        ret

const0:     defb 0, 0, 0, 0
const1:     defb 1, 0, 0, 0
const2:     defb 2, 0, 0, 0
const6:     defb 6, 0, 0, 0
const7:     defb 7, 0, 0, 0
const32:    defb 32, 0, 0, 0
const127:   defb 127, 0, 0, 0
fat32_min:  defb 0xF6, 0xFF, 0, 0
fat32_max:  defb 0xF5, 0xFF, 0xFF, 0x0F
oem_name:   defm "MSDOS5.0"
vol_name:   defm "SC131MKVOL "
fat_name:   defm "FAT32   "
efi_sig:    defm "EFI PART"

; fsi_seed. Read FSI_Free_Count. $FFFFFFFF is unknown.
; A count above nclst is refused. A kept count sets ls_fok.
; Call. Volume mounted, part_lba is the volume start.
; Return. Carry set when ls_free is valid. Clobber. AF, BC, DE, HL, work, lba, secbuf.
fsi_seed:

        ld a, (vol_ok)
        or a
        ret z
        ld hl, part_lba
        call lba_load
        call sd_read
        ret nc
        ld hl, (secbuf+48)
        ld a, h
        or l
        ret z
        ld a, h
        and l
        cp 0xFF
        ret z
        ld (work), hl
        xor a
        ld (work+2), a
        ld (work+3), a
        ld hl, lba
        ld de, part_lba
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, lba
        ld de, work
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        call sd_read
        ret nc
        call fsi_sig
        ret nc
        ld hl, work
        ld de, secbuf+488
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, work
        ld a, (hl)
        inc hl
        and (hl)
        inc hl
        and (hl)
        inc hl
        and (hl)
        cp 0xFF
        ret z
        ld hl, work
        ld de, nclst
        call u32_cmp
        jr c, fsi_keep
        ret nz
fsi_keep:

        ld hl, ls_free
        ld de, work
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, 1
        ld (ls_fok), a
        xor a
        ld (fsi_dirty), a
        scf
        ret

; fsi_sig. FSInfo signatures. RRaA, rrAa, and 55 AA.
; Call. Sector in secbuf. Return. Carry set when all three match.
; Clobber. AF, HL.
fsi_sig:

        ld hl, secbuf
        ld a, (hl)
        cp 0x52
        jr nz, fsi_no
        inc hl
        ld a, (hl)
        cp 0x52
        jr nz, fsi_no
        inc hl
        ld a, (hl)
        cp 0x61
        jr nz, fsi_no
        inc hl
        ld a, (hl)
        cp 0x41
        jr nz, fsi_no
        ld hl, secbuf+484
        ld a, (hl)
        cp 0x72
        jr nz, fsi_no
        inc hl
        ld a, (hl)
        cp 0x72
        jr nz, fsi_no
        inc hl
        ld a, (hl)
        cp 0x41
        jr nz, fsi_no
        inc hl
        ld a, (hl)
        cp 0x61
        jr nz, fsi_no
        ld a, (secbuf+510)
        cp 0x55
        jr nz, fsi_no
        ld a, (secbuf+511)
        cp 0xAA
        jr nz, fsi_no
        scf
        ret
fsi_no:

        or a
        ret

; fsi_one. Patch the free-count field and write that info sector.
; HL is the sector offset from part_lba. one_byte is 0 to store ls_free,
; or 1 to store $FFFFFFFF. The next-free field is left as it stands.
; Call. Offset in HL. Return. Written or skipped. Clobber. AF, DE, HL, work, lba, secbuf.
fsi_one:

        push bc
        ld (work), hl
        xor a
        ld (work+2), a
        ld (work+3), a
        ld hl, lba
        ld de, part_lba
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        ld hl, lba
        ld de, work
        or a
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        ld a, (de)
        adc a, (hl)
        ld (hl), a
        inc hl
        inc de
        dec hl
        dec hl
        dec hl
        dec hl
        call sd_read
        jr nc, fsi_one_x
        call fsi_sig
        jr nc, fsi_one_x
        ld hl, secbuf+488
        ld a, (one_byte)
        or a
        jr nz, fsi_ffff
        ld de, ls_free
        ld b, 4
fsi_clp:

        ld a, (de)
        ld (hl), a
        inc hl
        inc de
        djnz fsi_clp
        jr fsi_one_w
fsi_ffff:

        ld b, 4
        ld a, 0xFF
fsi_flp:

        ld (hl), a
        inc hl
        djnz fsi_flp
fsi_one_w:

        call sd_write
fsi_one_x:

        pop bc
        ret

; fsi_commit. Write the free-count field in both info sectors.
; one_byte selects the stored dword. work is restored.
; Call. part_lba set. Return. Both copies written, or neither when
; the boot sector has no info sector. Clobber. AF, BC, DE, HL, lba, secbuf.
fsi_commit:

        ld hl, (work)
        push hl
        ld hl, (work+2)
        push hl
        call fsi_cgo
        pop hl
        ld (work+2), hl
        pop hl
        ld (work), hl
        ret
fsi_cgo:

        ld a, (vol_ok)
        or a
        ret z
        ld hl, part_lba
        call lba_load
        call sd_read
        ret nc
        ld hl, (secbuf+48)
        ld a, h
        or l
        ret z
        ld a, h
        and l
        cp 0xFF
        ret z
        push hl
        ld hl, (secbuf+50)
        push hl
        ld hl, 2
        add hl, sp
        ld e, (hl)
        inc hl
        ld d, (hl)
        ex de, hl
        call fsi_one
        pop hl
        pop de
        ld a, h
        or l
        ret z
        ld a, h
        and l
        cp 0xFF
        ret z
        add hl, de
        ret c
        jp fsi_one

; fsi_kill. The on-disk count is now a lie. Write $FFFFFFFF once.
; Call. Shell. Return. fsi_dirty set. Clobber. AF, BC, DE, HL, lba, secbuf.
fsi_kill:

        ld a, (fsi_dirty)
        or a
        ret nz
        ld a, 1
        ld (fsi_dirty), a
        ld (one_byte), a
        jp fsi_commit

; fsi_take. One cluster left the free set.
; A live count is decremented and both info sectors store it.
; Call. After the FAT link is stored. Return. Count updated.
; Clobber. AF, BC, DE, HL, lba, secbuf. work is restored.
fsi_take:

        ld a, (ls_fok)
        or a
        jr z, fsi_kill
        ld hl, ls_free
        call u32_dec
        jr nc, fsi_store
        xor a
        ld (ls_fok), a
        ld (fsi_dirty), a
        jr fsi_kill
fsi_store:

        xor a
        ld (one_byte), a
        ld (fsi_dirty), a
        jp fsi_commit

; fsi_give. One cluster joined the free set.
; Call. After the FAT link is cleared. Return. Count updated.
; Clobber. AF, BC, DE, HL, lba, secbuf. work is restored.
fsi_give:

        ld a, (ls_fok)
        or a
        jr z, fsi_kill
        ld hl, ls_free
        call u32_inc
        jr fsi_store

; fsi_flush. Write ls_free back when the info sector was marked unknown.
; Call. Shell, card still mounted. Return. Disk matches RAM when the write lands.
; Clobber. AF, BC, DE, HL, lba, secbuf. work is restored.
fsi_flush:

        ld a, (ls_fok)
        or a
        ret z
        ld a, (fsi_dirty)
        or a
        ret z
        xor a
        ld (one_byte), a
        call fsi_commit
        xor a
        ld (fsi_dirty), a
        ret
