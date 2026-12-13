# CP/M TPA handoff

The contract below is the CP/M 2.2 rule and the plan in `docs/design/microkernel-z180-design.md`. The seated image is the current tree. Its CRC is in `docs/architecture/targets.md`. CRC `0xD190` implemented the earlier function 27 refusal. The current tree builds the fixed 8 MB DPB/vector, the BIOS CONIN raw path for XMODEM `/X0`, and the reader device described below. This file is the record of what changed. Do not treat the earlier `0ef440d` image (CRC `0xF719`) as the plan.

A transient program knows `CALL 5` and the word at `0001`. The word at `0006` is the BDOS entry, `0xE906`. That address is the lowest byte the system owns. The TPA is `0x0100` up to that byte. The program sets its stack there and may store through the CCP. The kernel has no stack and no storage in that range. The kernel stack is the common stack at `0xFFDE`. The kernel canary is `0x5A` at `0xFF5D`.

The CCP is linked at `0xE000` and occupies the top of the TPA. It is copied back from bank 0 (`BBR` 0) before it is fetched again. The copy runs on a return from the program (the site after `CALL 0100`), on BDOS function 0, and on a warm boot (`JP 0` or BIOS WBOOT with ITC bit 7 clear). A TRAP still kills the client. Read the user and the drive before the copy. Those bytes live in the BDOS stub and the warm boot passes them to the CCP in C. Copy `0xE000` through the byte before `0xE900`. Leave the live stub in place.

The CP/M record buffer is `bdos_rec`, 128 bytes, inside the BDOS stub above `0xE906`. The host sector buffer is `secbuf`, 512 bytes. On the seated map it is `0xAB0E` in the shell bank (`code_bank0`, the disk server). A later link moves it; read `secbuf` in `build/images/product/system.map`. Common memory is the other legal place. The disk thread owns the transfer. A sector lands in `secbuf`. One DMA copies the 128-byte record from the shell `bdos_rec` to the caller's `bdos_dma`, which may sit in the TPA. The thread does not keep a CPU pointer into that bank. It passes the logical address and the bank nibble to DMA0.

Shell, disk, and idle are kernel tasks in the shell bank. Their stacks (`0xE900`, `0xE100`, `0xE500`) are not a client TPA. Leave those frames alone.

## 1. Client stack and canary

The `0ef440d` image planted a 128-byte stack and the byte `0xA5` in the client TPA, then stopped checking that byte. The built image plants neither: a client bank has no kernel canary and every byte below `0xE906` is the program's.

| Site | What it does |
| --- | --- |
| `src/kernel/system.asm` `build_frame` | Writes `CANARY_TASK` at `frame_top - STACK_BYTES - 1` and sets SP to `frame_top`. |
| `src/cpm/tasks.asm` `client_new` | Passes `CCP_ORG` (`0xE900`) as that top for a client. |
| `src/cpm/tasks.asm` `shell_bind` | Same top for the shell. The shell is not a client. |
| `src/kernel/z180.inc` | `STACK_BYTES` is 128. `CANARY_TASK` is `0xA5`. |
| `src/kernel/nucleus.asm` `task_canary_addr` | A client address is `CCP_ORG - STACK_BYTES - 1` (`0xE87F`). |
| `src/kernel/nucleus.asm` `task_canary_check` | Product path returns at once for a TCB from `TCB_A` up to `TCB_IDLE`. |
| `src/kernel/nucleus.asm` `task_entry` | Calls the check on every syscall and interrupt, before the switch to the kernel stack. |
| `src/kernel/nucleus.asm` `fail_canary_task` | Jumps to `fault_task`. |

The seated image does not plant that reservation. A canary at another address below `0xE906` would still be TPA. A save image pushed on the stack the program chose is the program's stack. The kernel does not own a fixed range under it. Shell, disk, and idle keep their checks. The client check returns at once because there is no byte to test.

`tests/storage/product/check.sh` F5 reads `0xE87F` and requires that byte is not `0xA5`. `DEEP` is a legal TPA stack and stays warm. A client that enters common RAM still dies in `fail_sp`.

## 2. CCP copy on return

`client_load` copies the image once, at create. Later exits jump at the bytes already in the bank.

| Site | What it does |
| --- | --- |
| `src/cpm/tasks.asm` `client_load` | The one copy. Source `BBR` 0, from `_cpm_ccp_head`, length `CA1_ORIGIN - _cpm_ccp_head`. |
| `src/kernel/system.asm` `cpm_bios_wboot_body` | Rebuilds C from `bdos_user` and `bdos_drive`, then `jp _cpm_ccp_head`. No copy. |
| `src/cpm/bdos.asm` `wboot` | Function 0. `com_mode` clear takes `wboot_stop`, which is `jp _cpm_ccp_head`. No copy. |
| `src/monitor/monitor.asm` `ccp_warm` | Product path is `jp ccp_client`. That starts or attaches a client. |
| `src/monitor/monitor.asm` `cpm_load` | The recopy. Assembled, and called only from the non-product `ccp_warm`. |
| `src/monitor/monitor.asm` `ccp_patch` | `CCP_RET` is `0xE75A`, the site after `CALL 0100`. The patch points that site at `ccp_warm`. Called only from the non-product path. |
| `src/monitor/ccpimage.asm` | Function 0 in the monitor table is `ccp_warm`. The product stub in `src/cpm/bdos.asm` is the table a client runs. |

The current image copies `0xE000`–`0xE8FF` from bank 0 on a return, on function 0, and on a warm boot, after the user and the drive have been read. The copy is one 2304-byte DMA in `ccp_reload`. The routine is register-only and parks SP on `bdos_stack`. It then enters `_cpm_ccp_head`. The table above is the `0ef440d` image, which jumped with no copy. The copy does not include the live stub. `disk_ctx`, `bdos_rec`, and the BDOS stack sit in it. The allocation cache sits past `0xE8FF`, so a program exit leaves it. `client_load` resets it. The BDOS stack in the product stub is 128 bytes.

## 3. Disk buffers

`bdos_rec` is the 128-byte record buffer in the stub (`src/cpm/bdos.asm`, `0xEF76` on this build map). A successful read or search ships one DMA from the shell `bdos_rec` to the caller's `bdos_dma`. A miss leaves that buffer alone. Function 27 uses the same logical address, so the vector lands in the caller's `bdos_rec`. The shell builds that vector in its own `bdos_rec`. Function 31 does not use the record.

| Site | What it does |
| --- | --- |
| `src/cpm/bdos.asm` `bdos_dpb` | 15-byte DPB in the stub (`0xED2B`). Product function 31 returns this address from the stub. A later function 27 does not disturb it. |
| `src/cpm/bdos.asm` `bdos_rec` | 128-byte record and the function 27 build buffer (`0xEF76`). A zero guard follows it. |
| `src/cpm/bdos.asm` `fn31` | Product function 31. Returns `bdos_dpb`. No disk call. |
| `src/disk/disk.asm` `alv_rom` | Function 27 miss. `alv_used_8k` rounds each file in the current drive's directory to whole 8 KB blocks, and the fixed 128-byte map is filled in the shell `bdos_rec`. |
| `src/disk/disk.asm` `fn_peek` | Two one-byte DMAs of the waiter's function and drive. The CPU bank stays the shell. |
| `src/disk/disk.asm` `rec_ship_in` | One DMA from the shell `bdos_rec` to the caller's `bdos_dma` after a hit, or to the caller's `bdos_rec` for function 27. A miss does not call it. |
| `src/disk/disk.asm` `xfer_to_waiter` | DMA of the function 27 status word and the two cache bytes into the waiter bank. The slim path never returns through `alv_note`, so this store is the hit. |
| `src/cpm/bdos.asm` `copy_dma_in`, `copy_dma_out` | Proof image only. The product disk thread does the record DMA. |
| `src/monitor/monitor.asm` `secbuf` | `defs 512` in the shell bank; the disk server's host sector buffer. |

Function 27 always returns the 128-byte vector for the fixed 8 MB disk. All 1024 bits start free; each file contributes `ceil(size / 8192)` blocks, so a file's last block is never shared with the next file. Function 31 ships the same fixed DPB for every letter: `BSH` 6, `BLM` 63, `DSM` 1023, so `128 * (BLM+1) = 8 KB` per block. STAT, SD, and SURVEY therefore report one free figure. `EXM` stays 0 because this BDOS builds 128-record extents. A zero guard byte after `bdos_rec` covers SURVEY 1.0, which computes `(DSM+1)/8` plus one when `DSM&3` is nonzero and reads one byte past the vector. There is no 512-byte window in a client bank and no page move: `FBASE` is `0xE906` and the TPA stays `0x0100`–`0xE905`, 59398 bytes.

The rows in earlier revisions that name `CPM_ALV` `0xDE00` are the `0ef440d` image. The `ALV.COM` proof now fills a TPA sentinel at `0x8000`, calls functions 31 and 27 for A and B, and checks that the DPB pointer is `bdos_dpb`, the vector pointer is `bdos_rec`, the vector length is `(DSM>>3)+1`, and the sentinel is untouched. It does not fill `0xE6FE`/`0xE6FF`; those are the CCP stack top. The proof previously failed because the fill reached them.

The real `STAT.COM`, `SD.COM`, and `SURVEY.COM` read the same DPB and vector. On the tool fixture all three print `8152K` free: `STAT Space: 8152k`, `SD Free: 8152k`, and `SURVEY ... with 8152K bytes remaining`. The ALV row on that fixture is `USED=0005`, so `8152 + 5*8 = 8192K`. SURVEY's "bytes in" line is its directory walk; its remaining line now uses the fixed DPB and vector. Its TPA figure is `59654`, which pins the unaffected TPA.

Do not add a 512-byte buffer in a client bank. `secbuf` is the host buffer. Common memory is the other place the plan allows. `BBR` 0 is the flash window and is not a write buffer. `disk_ctx` does not carry the record.


## Docs and the seated chip

The architecture pages state this contract. The built image gets its CRC from `pack_plan`; do not invent one. The current tree packs to CRC `0xD7A7` with length `0x1FF7E`. That image is not seated yet. CRC `0xC57B` is the seated image. It carries the fixed DPB/vector, the per-file 8 KB map, the `/X0` raw path, and the reader device. CRC `0xA1DC` was the seat before that. CRC `0xDAE7` was the seat before that. CRC `0xEA45` and CRC `0xD190` were the two seats before that. `tests/storage/product/check.sh` requires `0x1ff7e` and `0xd7a7` in `docs/architecture/targets.md`; update the current-tree CRC there from the packer's own output after any further change.

## Deviations recorded by the build

- **BDOS function 1 console checks.** The copied DRI entry echoed a byte and returned it. CP/M 2.2 manual 5-11 says function 1 checks `CTRL-S` and `CTRL-P`. The generated fragment now consumes both: `CTRL-P` toggles the list echo, `CTRL-S` takes its resume key (`CTRL-S CTRL-C` warm-boots), and the read repeats. Function 2 and function 9 gain the same `CTRL-P` case in `ckconsol`; `CTRL-S` was already there. Function 6 stays uncooked. Product function 6 calls `const` and does not yield inside that check. An empty function 11 yields once. The BDOS stub stack is 128 bytes instead of 160 to fund the added code; 128 is still 2.6 times the DRI 48-byte stack and no product path nests deeper. `tools/adapt/drives_consoles.py` `port_input_check` applies the two anchored edits, so the CPM-IDE source is still the origin. The personality test image keeps its own 160-byte copy.
- **Function 27 and function 31 (fixed 8 MB DPB).** Function 31 runs in the stub and returns the fixed `bdos_dpb`: SPT 128, BSH 6, BLM 63, EXM 0, DSM 1023, DRM 512, and zero AL0/AL1/CKS/OFF. `BSH` 6 is the standard block shift for `128 * (BLM+1) = 8 KB`; the earlier `BSH` 5 draft would make STAT, SD, and SURVEY scale by 4 KB and disagree with the 8192K DPB. Function 27's first call for a drive runs on the disk thread. It peeks two bytes, zeroes all 128 bytes, rounds each file to `ceil(size / 8192)` blocks, and sets only those bits. All 1024 bits therefore start free. The returned HL is `bdos_rec`. A repeat call with the same drive and the same generation hits in the client and does not enter the disk thread. The generation is one byte at `alv_gen` in common RAM. A wrap stores 0xFF in every bank's `alv_cache_drv`, so the next function 27 walks. Function 13 still pulls and pushes its context and does not bump the generation. The zero guard after `bdos_rec` keeps SURVEY 1.0's one-byte over-read free. There is no 512-byte window, no page move, and no TPA loss.
- **Reader device and BIOS CONIN.** BDOS function 3 and BIOS READER are one blocking, prefix-free device. `cpm_bios_reader_body` sets one `con_rdr` byte for the caller's port, enters `FN_CONIN`, and `port_turn` delivers every byte unchanged and clears the flag. BIOS CONIN also takes `cpm_bios_reader_body`, so XMODEM `/X0` receives its packet from the console with `0x1C`, `0x1B`, and `0x1D` as data. BDOS 1, BDOS 6, and the CCP keep `cpm_bios_conin_body`, so the cooked `Ctrl-\` prefix still steps a normal program. The trade is the one the raw-key study measured: a `/X0` transfer cannot be stepped with the prefix, and its abort poll is raw. BIOS PUNCH writes the byte to the console, so XMODEM's `/X1` "RDR/PUN" selection also receives raw data and sends its ACK/NAK on the same serial port. The failed function-6 gate stays out.
- **CCP COM-load cap (F1).** The vendored CCP compares the load end against `CBASE` (`0xE000`), so the largest accepted COM ends at `0xDF00`; the contract top is `0xE806`. The deviation is the safe direction. The fix is a CPM-IDE change, not a post-link patch.
- **Console CR LF, and a 1Ah read tail.** A terminal that sends `CR LF` left the LF as a pending key. The CCP `TYPE` loop saw it through BDOS 11 after the first byte and stopped, so a text file printed one byte or nothing. Function 11 now peeks the receive ring through `cpm_bios_peek`; a head byte of `0Ah` is consumed and reports no key. The BIOS entry still sees binary data: XMODEM uses BIOS console calls, not BDOS 11. The copied CPM-IDE read fill used `00h` for a short tail and a zero record; the product build fills both with `1Ah`, the CP/M text EOF mark, so `TYPE` stops at the last byte instead of printing NULs. `tools/adapt/drives_consoles.py` `port_read_pad` applies the two anchored edits to the product image only; the proof image keeps the old fill.
- **BIOS disk entries (F4).** Disk I/O stays on BDOS. HOME/SELDSK/SETTRK/SETSEC/SETDMA/READ/WRITE return `A = 1`.
- **ASCI0 receive ring.** The product shrinks the ring from 256 to 128 bytes (96-byte `/RTS` threshold, 9.2 ms) to fund the common CCP reloader and `dma_rec`. ASCI1 stays at 256/128 because it has no `/RTS`. The proof images keep 256.

## Frame slot (rebuild after `0xB9FE`, seated as `0xD190`)

The STAT hang showed that the kernel's 22-byte entry image cannot live on
the program's stack: STAT keeps its saved caller SP at `0x1532`, 34 bytes
below its stack top, and the frame overwrote it. The rebuild moves the
image into a kernel-owned slot.

| Site | What it does |
| --- | --- |
| `src/kernel/z180.inc` `TCB_FRAME` | 22 bytes at `TCB + 18`, after the list item. `TCB_BYTES` is 40. |
| `src/kernel/system.asm` `build_frame` | Builds the initial image once, copies it to the slot, writes the PC at `frame_top - 2`, and stores that PC address in `TCB_SP`. |
| `src/kernel/nucleus.asm` `prt0_isr`/`asci0_isr`/`asci1_isr`/`syscall` | Save the interrupted SP in `entry_sp` and AF in the `ENTRY_AF_TOP` scratch. |
| `src/kernel/nucleus.asm` `isr_mode` | A task image goes to the empty kernel stack; a kernel-mode image goes below the interrupted SP. |
| `src/kernel/nucleus.asm` `task_frame_store` | Copies the 22-byte image to `TCB_FRAME` and stores `TCB_SP`, BBR, and I. |
| `src/kernel/nucleus.asm` `task_resume` | Restores the image from the slot, sets `SP = TCB_SP`, and RETs or RETIs to the return PC. |

The task stack keeps only the 2-byte hardware or `CALL` return PC. The
initial 24-byte image is still built inside the CCP's 32-byte stack
reserve at creation, which is the same allocation the F5 check pins.
