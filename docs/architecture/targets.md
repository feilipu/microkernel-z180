# Small Computer Workshop targets

The product targets are Small Computer Workshop Z180 boards. YAZ180 is not a target. This file is the board list, the clock, and the disk split. The seated chip runs one kernel. The monitor is the highest priority task in that kernel.

## Clock

Every image runs at 36.864 MHz. The oscillator can is 18.432 MHz. The image writes `CMR_X2` and `CCR_XTAL_X2`.

The PRT divides PHI by 20. Reload 7199 is the 256 Hz tick. `DCNTL_SMOKE` is `0x60`. That value is one memory wait and three I/O waits.

The doubler stays on.

Idle is `HALT`. `SLP` stays unused while the doubler is on. A 20 MHz part is not a target. Do not burn this image for that part.

## Memory map

Flash occupies physical `0x00000` to `0x7FFFF`. SRAM occupies `0x80000` to `0xFFFFF`. `CBAR` is `0xF0`. `CBR` is `0xF0`. Common Area 1 is physical `0xFF000` to `0xFFFFF`. There is no Common Area 0.

![Physical flash and SRAM, and the logical window](../diagrams/physical-map.svg)

The kernel has no RAM bank. The table is the client map. The shell is the high bank.

| Bank | Role | `BBR` | Bank window physical |
| --- | --- | --- | --- |
| 1 | CP/M | `0x80` | `0x80000`–`0x8EFFF` |
| 2 | CP/M | `0x90` | `0x90000`–`0x9EFFF` |
| 3 | CP/M | `0xA0` | `0xA0000`–`0xAEFFF` |
| 4 | CP/M | `0xB0` | `0xB0000`–`0xBEFFF` |
| 5 | CP/M | `0xC0` | `0xC0000`–`0xCEFFF` |
| 6 | CP/M | `0xD0` | `0xD0000`–`0xDEFFF` |
| 7 | CP/M | `0xE0` | `0xE0000`–`0xEEFFF` |
| shell | Shell client | `0xF0` | `0xF0000`–`0xFEFFF` |

The shell window ends at physical `0xFEFFF`. Common RAM starts at `0xFF000`. The two regions meet and do not overlap.

Common RAM holds interrupt entry, `serve`, and `task_resume`. The kernel has no RAM bank. The shell is a client. The disk thread and idle share the shell bank's page zero. A TRAP kills the current task. A TRAP in the disk thread kills the disk thread. A TRAP in the shell kills the shell. There is no recovery task when the shell is killed. `JP 0` while the shell is current reloads the shell stack and restarts the command loop. `JP 0` in the disk thread or idle kills that task.

The shell uses `BBR` `0xF0`. `proof_main` copies physical `0x00000` for `0xF000` bytes into that bank, then clears `0x0200` through `0x03FF`. The bank holds the shell, the disk task, idle, and `nu_decision`. The ASCI rings are in common RAM. Interrupt entry, `serve`, and `task_resume` stay in common RAM. ASCI service does not write `BBR`. The product PRT path in `serve` maps the shell bank, drives the orange lamp, and restores `BBR`.

The disk code and mini-FAT are in that bank copy. The disk task runs there. A client reaches the disk through the common syscall.

The ready lists and the TCBs sit in the shell bank at `0x0200`. The ASCI rings occupy `0xFB80` through `0xFE7F`. The BIOS jump table occupies `0xFF00` through `0xFF32`. WBOOT is `0xFF03`. The warm-boot tail follows the table, through the byte before the canary. Common code ends at or before `0xFB80`. Moving tails are the symbols in `build/images/product/system.map`.

The shell command loop is `shell_task` in that bank. It is not kernel code.

## Flash image

`make plan` runs `tools/pack_plan.py` and writes `build/images/plan/socket.bin` and `product.ihx`. `product.ihx` is that same image as Intel hex, in the repository root. The same build writes `build/images/plan/above-sector0.bin`, 520192 bytes, every byte above sector 0. `socket.bin` is 524288 bytes. Sector 0 is the boot ROM. The payload header starts at `0x1000`. The payload length is `0x1FF7E`. The seated CRC is `0xA46F`. The record is `docs/bench/board-test.md`.

The boot ROM and the burner accept a payload length below `0x7EB00`. The burner's 128-byte chunk and scratch sit at physical `0xFFB00` and `0xFFC00`, so a longer image would overwrite them. A longer header is refused before the first erase. The plan length `0x1FF7E` is below that limit.

Moving that scratch below `0x81000` is not a drop-in change: cold boot runs the same check from flash with `BBR` 0, so a low scratch address would be flash, not RAM. The cap keeps the shared check correct for both paths and loses only the top `0x500` bytes of the address space. The reserved slots at `0x10000` to `0x40000` are below the cap.

| Physical | Contents |
| --- | --- |
| `0x00000`–`0x00FFF` | Boot ROM. Cold boot. A payload burn does not replace this sector. |
| `0x01000`–`0x01FFF` | `planload`. It copies the kernel page and the shell page, sets interrupt mode 2, and jumps to `proof_main`. |
| `0x02000`–`0x0EFFF` | Linked image from logical `0x2000` through `0xEFFF`. Shell, disk, mini-FAT, the CCP, and the BDOS stub. |
| `0x0F000`–`0x0FFFF` | Linked common page. `planload` copies these `0x1000` bytes to common RAM. |
| `0x10000`–`0x1FFFF` | Linked 64 KB image. `planload` copies the first `0xF000` bytes into the shell bank. `proof_main` then copies physical `0x00000` over that bank. |
| `0x20000`–`0x20F7D` | `0x0F7E` bytes of the linked image from logical `0xE000`. The payload CRC ends at `0x20F7E`. `cpm` does not read this slot. |
| `0x20F7E`–`0x7FFFF` | `0xFF`. |

In the linked image, address `0x1000` is `shell_main`, a jump to `proof_main`. Bank code begins at `0x2000`. After `proof_main` copies the low ROM window, the shell bank does not keep that jump. Address 0 becomes `JP shell_trap`. `proof_main`, `shell_task`, and `shell_end` are symbols in `build/images/product/system.map`.

`cpm` copies `0x1000` bytes from the flash window at `BBR` 0, logical `0xE000`, into the asked bank. That span is the CCP and the BDOS stub. The CCP is linked at `0xE000`. The BDOS base is `0xE900`. Six CP/M serial-number bytes sit there. The standard entry is `JP fbase` at `0xE906`. The word at `0x0006` is `0xE906`. That address is the lowest byte the system owns. The TPA is `0x0100` up to it. A program may set its stack there and may store through the CCP. The kernel has no stack and no storage in that range. The task PC is `_cpm_ccp_head`. The word at `0x0001` is `0xFF03`, the BIOS warm slot. A console program replaces the low byte of that word and jumps. Disk calls use the BDOS.

A return from the program, BDOS function 0, and a warm boot take one path. It releases this bank's write claims, clears the login vector, the read-only vector, and the open file, sets the DMA address to `0080h`, keeps the user and drive at `0004`, and logs that drive in. It does not call function 13. It copies the CCP (`0xE000`–`0xE8FF`) back from the flash window at `BBR` 0 in one 2304-byte DMA, waits until that copy finishes, replants page zero, and enters `CMMND1` with C holding the user and drive from `0004`. The prompt is printed before any later disk call. Function 31 returns the fixed 8 MB `bdos_dpb` for every letter, from the stub, with no disk call: BSH 6, BLM 63, DSM 1023, EXM 0, DRM 511 (512 directory entries). Function 27 returns the 128-byte vector in `bdos_rec`; all bits start free and each file's whole 8 KB blocks are set. A repeat call for that drive hits until a write bumps the generation. The zero guard after `bdos_rec` is read by SURVEY 1.0, which over-reads one byte at DSM 1023. The CP/M record buffer is `bdos_rec`, 128 bytes, inside the stub. The host sector buffer is `secbuf`, 512 bytes, at `0xADE4` in the seated shell bank. Read the symbol in `build/images/product/system.map`. The disk thread owns it. A sector lands there. DMA0 copies one 128-byte record from the shell `bdos_rec` to the caller's `bdos_dma`. The allocation vector is built in the shell `bdos_rec` and shipped to the caller's `bdos_rec`; no 512-byte client window exists.

The built image implements this contract: it plants no client canary, reloads the CCP on a return, function 0, and warm boot, and keeps the allocation vector in `bdos_rec`. Each extent stores one allocation word for 1 to 64 records and two words for 65 to 128 records. The first word is `1 + extent*2`. STAT counts each word as 8 KB. The seated image is CRC `0xA46F`. It was programmed in place on 29 December 2026. CRC `0x93CF` was the previous seat, programmed in place on 22 December 2026 from the working tree at `67ba8d9`. CRC `0xE367` was the seat before that, programmed in place on 20 December 2026 from HEAD `f712d9b`. It carries the fixed DPB/vector, the per-file block accounting, the BIOS CONIN raw path for XMODEM `/X0`, the reader device, and `*` and `?` on `cp`, `mv`, and `rm`. A directory destination keeps the raw 11-byte name. A pattern stops at the first refused entry. A read-only destination is refused. The leaf walk takes each byte with `(hl+)` and leaves DE on the leaf. CRC `0x3C91` was the previous seat, programmed in place on 14 December 2026 from HEAD `fe14942`. CRC `0x215B` was the seat before that, programmed in place on 14 December 2026 from HEAD `4bfec06`. CRC `0xA6EE` was the seat before that, programmed in place on 14 December 2026 from HEAD `46d56de`. CRC `0xD7A7` was the seat before that, programmed in place on 13 December 2026 from HEAD `fb99ea4`. CRC `0xC57B` was the seat before that, programmed in place on 13 December 2026 from HEAD `d6e9a3c`. CRC `0xA1DC` was the seat before that, programmed in place on 12 December 2026 from HEAD `c185e77`. CRC `0xDAE7` was the seat before that. CRC `0xEA45` and CRC `0xD190` were the two seats before that. The record is `docs/bench/board-test.md`. The earlier seat was CRC `0xB9FE` from HEAD `16830ea`. The `0ef440d` image (CRC `0xF719`) planted a client canary at `0xE87F`, skipped that check, jumped to the resident CCP without a copy, and wrote the allocation bitmap at `0xDE00`.

The disk thread starts the card and mounts it on the first request. It counts free clusters into the volume record and does not write that count back. A sector transfer uses the shell CSI/O driver through `secbuf`. The letter clusters are the shell drive row for that client. The disk task and idle run in the shell bank. The disk stack is `0xE100`. The idle stack is `0xE500`. The shell stack is `0xE900`. Those three stacks are kernel tasks in the shell bank. They are not a client TPA.

`disk_clear` zeros the FAT work area in that bank. `reap_tab` is the symbol of that name in `build/images/product/system.map`. A store with `BBR` 0 hits the ROM copy. That store does not change the RAM copy.

`xget` receives one file into the working directory by XMODEM-128 CRC. The host check does not run that command. A CP/M client's `XMODEM` uses `/X0` (BIOS CONIN/CONOUT) or `/X1` (BIOS READER/PUNCH). CONIN and READER are blocking prefix-free reads on the client's port, so `/X0` file bytes are data; PUNCH and CONOUT write to the console. `flash` jumps to boot ROM address `0x0003`. That entry programs from chip `0x1000` and does not erase sector 0.

Cold boot checks the payload header and the CRC. A valid payload continues at `0x1000`. Cold boot does not enter the burner. An invalid payload halts.

`planload` sets `I` to `0xFF`, `IL` to `0xE0`, and interrupt mode 2, then jumps to `proof_main`. Sector 0 is the boot ROM.

The socket file is `build/images/plan/socket.bin`. Do not burn `build/images/monitor/sc131-yash.bin`.

A second flash socket is a select. It is not eight more banks. The shell requires ROM at the bottom of the address space and RAM at the top.

## SC131

The SC131 is the pocket computer. It has no expansion bus. It has one `SST39SF040` and one SD card. The SD card uses CSI/O. The select port is `0x0C`. `CNTR` is `0xCA`. `TRDR` is `0xCB`.

`flash` writes the plan payload. SD is the only disk in this image.

## Bus boards

The SC130 uses the RCBus 40-pin bus. It has one 512 KB flash socket and one onboard SD card. CompactFlash is an optional module. The planned disk split is below.

The SC126 uses the BP80 bus. It has two 512 KB flash sockets. One socket is mapped at a time. It has two hardware SPI ports. CompactFlash is an optional module. The planned disk split is below.

## Also suitable

These boards keep the same linear map. A longer bus, or a small device change, is a board file. It is not a new MMU.

- SC140. Z180 card on the Z50Bus. Flash and RAM sit in the same places. One SPI or SD port. CompactFlash is an expansion card. The IDE taskfile base is `0x10`.
- SC503, the CPU card in kit SC591. Flash is selected when A19 is low. RAM is selected when A19 is high. Two ASCI ports. SPI or SD. A write to I/O `0x0C` enables the SD card. The status LED latch is `0x0E`. The bus is Z50Bus.
- SC111 with SC119, in native mode, on a backplane that carries A19. Those backplanes are the SC112 and the SC116. The later modules of this pair are the SC722 and the SC721.
- SC722 with SC721, on the RCBus 80-pin. The SC722 is the CPU module. It has two serial ports and an SD port. It has no RAM and no ROM on the module. The SC721 is the memory module. It has 512 KB RAM and two 512 KB flash devices. A switch selects one flash device. The SC721 has no paging and no MMU. Jumpers must place ROM low and RAM high. Kit SC792 is this pair plus an RCBus 80-pin backplane.

RomWBW on the SC140 reports the same CSI/O ports as the SC131 when an SD card is fitted. The mode is SC. `OPR` is `0x0C`. `CNTR` is `0xCA`. `TRDR` is `0xCB`.

## Not a target

These products do not run this kernel.

- Z80 boards. That list is the SC706, SC707, SC708, SC714, SC720, and SC730.
- The official RC2014 module that pairs 512 KB ROM with 512 KB RAM and has its own memory manager.
- The SC111 in Z80-replacement mode. That mode cannot be paired with the SC119.
- The SC721 or the SC119 with RAM at the bottom and ROM at the top.
- A second flash socket counted as extra `BBR` banks.
- PPIDE at I/O `0x20` as the main disk.
- YAZ180.

An expansion UART, a real-time clock, and I2C stay out of this image.

## Disk

The disk thread is the only caller of the mini-FAT. A product shell file command submits one job and the disk thread runs it. There is no card hold. Open (function 15) and read (function 20) refuse when another bank already holds that file. They do not take a claim. A write can still start during a read that is already in progress.

The SC131 main disk is the SD card. The driver is the +scz180 CSI/O driver. A write of `0x0C` to port `0x0C` releases the card. A write of `0x08` selects socket 0. A write of `0x04` would select a second socket. That socket is empty on the SC131.

The planned main disk for the SC130 and the SC126 is PATA or IDE. The taskfile base is `0x10`. Copy the driver that CPM-IDE already links. The sources are z88dk `libsrc/target/rc2014/driver/ide/`. The CPM-IDE targets `z80-pata-sio`, `z80-cf-sio`, `z80-cf-acia`, and `z80-cf-uart` link that driver.

The public entry is `ide_read_sector`. LBA is `BCDE`. The buffer pointer is `HL`. Carry is set on success. `__IO_CF_PORT_BASE` is `0x10`. `__IO_CF_8_BIT` selects an 8-bit or a 16-bit transfer.

Do not copy the +yaz180 PPIDE driver. That driver talks to an 82C55. RomWBW on this family reports IDE at I/O `0x10` and PPIDE at I/O `0x20`. This image uses the IDE taskfile at `0x10`.

The PATA driver is not in this image yet. The secondary disk is not in this image. On the SC130 and the SC126 the secondary disk is the onboard SD card, or a second IDE unit.

## Page zero

Logical `0x0066` is in the bank. The Z180 starts an NMI there. This image does not handle NMI. `plant_page0` zeros the 36-byte default FCB at `0x005C`. It does not write `retn` at `0x0066`.

In a CP/M bank, `plant_page0` writes `JP` at 0 to `cpm_bios_wboot` (`0xFF03`). The word at `0x0006` is `_cpm_bdos_fbase` (`0xE906`). The word at `0x0035` is `_cpm_ccp_data_tail`. In this image that value is `0xE900`. The product does not load `SP` from `0x0035`.

TRAP enters at logical `0x0000` of the bank that is mapped. The client entry is the BIOS warm slot at `0xFF03`. That body reads ITC bit 7. A set bit clears the bit and kills that client. A clear bit rebuilds `C` and enters the CCP. The shell bank jumps to `shell_trap`. A set bit kills the current task. The disk thread and idle share that page zero, so a TRAP in the disk thread kills the disk thread. A clear bit while the shell is current reloads the shell stack and restarts the command loop. A clear bit in the disk thread or idle kills that task. There is no recovery task when the shell itself is killed. NMI does not use that path.
