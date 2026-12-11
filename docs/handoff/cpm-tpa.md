# CP/M TPA handoff

The contract below is the CP/M 2.2 rule and the plan in `docs/design/microkernel-z180-design.md`. The built image (CRC `0xD190`) implements it, and that image is seated. This file is the record of what changed. Do not treat the earlier `0ef440d` image (CRC `0xF719`) as the plan.

A transient program knows `CALL 5` and the word at `0001`. The word at `0006` is the BDOS entry, `0xE906`. That address is the lowest byte the system owns. The TPA is `0x0100` up to that byte. The program sets its stack there and may store through the CCP. The kernel has no stack and no storage in that range. The kernel stack is the common stack at `0xFFDE`. The kernel canary is `0x5A` at `0xFF5D`.

The CCP is linked at `0xE000` and occupies the top of the TPA. It is copied back from bank 0 (`BBR` 0) before it is fetched again. The copy runs on a return from the program (the site after `CALL 0100`), on BDOS function 0, and on a warm boot (`JP 0` or BIOS WBOOT with ITC bit 7 clear). A TRAP still kills the client. Read the user and the drive before the copy. Those bytes live in the BDOS stub and the warm boot passes them to the CCP in C. Copy `0xE000` through the byte before `0xE900`. Leave the live stub in place.

The CP/M record buffer is `bdos_rec`, 128 bytes, inside the BDOS stub above `0xE906`. The host sector buffer is `secbuf`, 512 bytes. On the seated map it is `0xA7C7` in the shell bank (`code_bank0`, the disk server). Common memory is the other legal place. The disk thread owns the transfer. DMA0 copies one 128-byte record out of `secbuf`. The disk thread does not hold a pointer into the TPA, and it does not write a buffer there.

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

The seated image copies `0xE000`–`0xE8FF` from bank 0 on a return, on function 0, and on a warm boot, after the user and the drive have been read. It then enters `_cpm_ccp_head`. The table above is the `0ef440d` image, which jumped with no copy. The copy does not include the live stub. `disk_ctx`, `bdos_rec`, and the BDOS stack sit in it. The BDOS stack in the product stub is 128 bytes.

## 3. Disk buffers

`bdos_rec` is already the 128-byte buffer in the stub (`src/cpm/bdos.asm`). Keep it. The illegal store is the allocation bitmap in the TPA.

| Site | What it does |
| --- | --- |
| `src/disk/disk.asm` `CPM_ALV` | `0xDE00`. The comment says a program loses its own data there on function 27. |
| `src/disk/disk.asm` `vec_ship` | DMA-copies 512 bytes from `fatwin` to `CPM_ALV` and returns that address. |
| `src/monitor/bdosdisk.asm` | Two stores of `_cpm_ccp_head - 512` (`0xDE00`) on the product path, then `copy_to_bank`. |
| `src/cpm/bdos.asm` `copy_dma_in`, `copy_dma_out` | `ldir` of 128 bytes between the caller's DMA address and `bdos_rec`. |
| `src/monitor/monitor.asm` `secbuf` | `defs 512` at line 6504. The seated map has `secbuf` at `0xA7C7`, section `code_bank0`. |
| `src/monitor/dma.asm` | Comment says `secbuf` is at `0xF200`. That comment is stale. |

The seated image does not write the bitmap at `0xDE00`. It refuses function 27 with `HL = 0xFFFF`: no readable 512-byte window exists above `0xE906` in a client bank, and the bitmap stays with the disk server. The rows above that still name `0xDE00` are the `0ef440d` image. The precondition is that no in-tree caller depends on the vector; the `ALV.COM` proof asserts the refusal and the kept TPA. Supporting the call is the separate BDOS page-growth decision recorded below. The seated image moves the 128-byte record between `secbuf` and the client with DMA0. `src/monitor/dma.asm` `dma_run` is the cycle-steal path. Counts below 64 stay on `ldir` today (`DMA_MIN`). A 128-byte record is above that floor.

Do not add a 512-byte buffer in a client bank. `secbuf` is the host buffer. Common memory is the other place the plan allows. `BBR` 0 is the flash window and is not a write buffer. The built image ships the record in `bdos_rec` and moves it across the bank boundary once per call with a 128-byte DMA0 burst; `disk_ctx` no longer carries the record.

## Docs and the seated chip

The architecture pages state this contract. The built image gets its CRC from `pack_plan`; do not invent one. CRC `0xD190` is seated. `tests/storage/product/check.sh` requires `0x1ff7e` and the built CRC in `docs/architecture/targets.md`; update both from the packer's own output after any further change. CRC `0xB9FE` was the previous seat.

## Deviations recorded by the build

- **BDOS function 1 console checks.** The copied DRI entry echoed a byte and returned it. CP/M 2.2 manual 5-11 says function 1 checks `CTRL-S` and `CTRL-P`. The generated fragment now consumes both: `CTRL-P` toggles the list echo, `CTRL-S` takes its resume key (`CTRL-S CTRL-C` warm-boots), and the read repeats. Function 2 and function 9 gain the same `CTRL-P` case in `ckconsol`; `CTRL-S` was already there. Function 6 stays uncooked. The BDOS stub stack is 128 bytes instead of 160 to fund the added code; 128 is still 2.6 times the DRI 48-byte stack and no product path nests deeper. `tools/adapt/drives_consoles.py` `port_input_check` applies the two anchored edits, so the CPM-IDE source is still the origin. The personality test image keeps its own 160-byte copy.
- **Function 27 (HL = 0xFFFF).** No in-tree caller depends on the allocation vector. The full rework is the BDOS page growth: CCP `0xD000`, BDOS `0xD900`, entry `0xD906`, TPA `0x0100`–`0xD905`, with the 512-byte window in the client stub. The captain's standing cost acceptance covers the one-page TPA shrink. This change does not take it.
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
