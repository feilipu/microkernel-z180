; User-bank client. It enqueues one named read, checks the bytes
; against the known pattern, then enqueues the card-removed wait.
; The disk thread is the only code that calls mini-FAT.

client_task:
        ld hl, wanted_name
        ld de, submit_name
        ld bc, 11
        ldir
        ld c, FN_SUBMIT
        ld e, REQ_READ
        call syscall
        or a
        jp nz, client_read_bad
        call client_match
        or a
        jp nz, client_read_bad
        ld c, FN_SUBMIT
        ld e, REQ_TIMEOUT
        call syscall
        cp ERR_CARD_REMOVED
        jp nz, client_time_bad
        ld a, (sd_stat)
        cp ERR_CARD_REMOVED
        jp nz, client_time_bad
        ld hl, (wait_delta)
        ld de, SD_TICKS_4S
        or a
        sbc hl, de
        jp nz, client_time_bad
        ld a, (write_hits)
        or a
        jp nz, client_write_bad
        call client_report
        ld hl, s_pass
        call puts
        ld a, 1
        out (PORT_STOP), a
        jp proof_done

client_read_bad:
        call client_report
        ld e, 'R'
        jp nu_fail

client_time_bad:
        call client_report
        ld e, 'T'
        jp nu_fail

client_write_bad:
        call client_report
        ld e, 'W'
        jp nu_fail

; A = 0 when file_buf is the 64-byte pattern.
client_match:
        ld a, (file_n)
        cp FILE_BYTES
        jr nz, match_bad
        ld b, FILE_BYTES
        ld hl, file_buf
        ld c, PATTERN0
match_loop:
        ld a, (hl)
        cp c
        jr nz, match_bad
        inc hl
        inc c
        djnz match_loop
        xor a
        ld (match_ok), a
        ret
match_bad:
        ld a, 1
        ld (match_ok), a
        ret

client_report:
        ld a, 1
        out (PORT_BANNER), a
        ld hl, s_t4
        call puts
        ld hl, SD_TICKS_4S
        call putdec
        ld hl, s_t1
        call puts
        ld hl, SD_TICKS_1S
        call putdec
        ld hl, s_wait
        call puts
        ld hl, (wait_delta)
        call putdec
        ld hl, s_sec
        call puts
        ld a, (wait_delta+1)
        call putdec8
        ld hl, s_err
        call puts
        ld a, (sd_stat)
        call puthex8
        ld hl, s_wr
        call puts
        ld a, (write_hits)
        call putdec8
        ld hl, s_fs
        call puts
        ld a, (vol_type)
        call puthex8
        ld hl, s_n
        call puts
        ld a, (file_n)
        call putdec8
        ld hl, s_match
        call puts
        ld a, (match_ok)
        or a
        ld a, '0'
        jr nz, report_match
        ld a, '1'
report_match:
        call putc
        ld a, 10
        call putc
        ld hl, s_hex
        call puts
        ld b, FILE_BYTES
        ld hl, file_buf
report_hex:
        ld a, (hl)
        call puthex8
        inc hl
        djnz report_hex
        ld a, 10
        call putc
        ret

wanted_name:    defm "HELLO   TXT"
match_ok:       defb 1

s_t4:           defm "T4="
                defb 0
s_t1:           defm " T1="
                defb 0
s_wait:         defm " WAIT="
                defb 0
s_sec:          defm " SEC="
                defb 0
s_err:          defm " ERR="
                defb 0
s_wr:           defm " WR="
                defb 0
s_fs:           defm " FS="
                defb 0
s_n:            defm " N="
                defb 0
s_match:        defm " MATCH="
                defb 0
s_hex:          defm "HEX="
                defb 0
s_pass:         defm "PASS"
                defb 10, 0
s_fail:         defm "FAIL "
                defb 0
