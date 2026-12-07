# Small Computer Workshop targets

The product targets are Small Computer Workshop Z180 boards. YAZ180 is not a target. This file is the board list, the clock, and the disk split. The seated chip runs one kernel. The monitor is the highest priority task in that kernel.

## Clock

Every image runs at 36.864 MHz. The oscillator can is 18.432 MHz. The image writes `CMR_X2` and `CCR_XTAL_X2`.

The PRT divides PHI by 20. Reload 7199 is the 256 Hz tick. `DCNTL_SMOKE` is `0x60`. That value is one memory wait and three I/O waits.

A mis-fetch from the 70 ns flash keeps the doubler. The next image uses two memory waits. The doubler stays on.

Idle is `HALT`. `SLP` stays unused while the doubler is on. A 20 MHz part is not a target. Do not burn this image for that part.

## Memory map

Flash occupies physical `0x00000` to `0x7FFFF`. SRAM occupies `0x80000` to `0xFFFFF`. `CBAR` is `0xF0`. `CBR` is `0xF0`. Common Area 1 is physical `0xFF000` to `0xFFFFF`. There is no Common Area 0.

![Physical flash and SRAM, and the logical window](../diagrams/physical-map.svg)

The kernel has no RAM bank. The table is the client map. The shell is the first client.

| Bank | Role | `BBR` | Bank window physical |
| --- | --- | --- | --- |
| 0 | Shell client | `0x80` | `0x80000`–`0x8EFFF` |
| 1 | CP/M | `0x90` | `0x90000`–`0x9EFFF` |
| 2 | CP/M | `0xA0` | `0xA0000`–`0xAEFFF` |
| 3 | CP/M | `0xB0` | `0xB0000`–`0xBEFFF` |
| 4 | CP/M | `0xC0` | `0xC0000`–`0xCEFFF` |
| 5 | CP/M | `0xD0` | `0xD0000`–`0xDEFFF` |
| 6 | CP/M | `0xE0` | `0xE0000`–`0xEEFFF` |
| 7 | CP/M | `0xF0` | `0xF0000`–`0xFEFFF` |

Bank 7 ends at physical `0xFEFFF`. Common RAM starts at `0xFF000`. The two regions meet and do not overlap.

The microkernel lives in common RAM. It has no RAM bank. The shell is a client. It is the first client. The kernel restarts that task if it fails.

Bank 0 holds the shell client. Boot copies the ROM window into that bank. The bank holds the shell, the disk task, the disk buffer, and the serial buffers. The nucleus stays in common RAM.

The disk server and the mini-FAT do not fit in common RAM. Boot copies them into the shell bank. The disk task runs from that copy. A client reaches the disk through the common syscall.

The proof image keeps kernel data at `0x0200` and waiter code at `0x2F6B`. Its common tail is `0xFAB6`. The product image keeps the ready lists and the TCBs in the shell bank at `0x0200`. The product common tail is `0xFA4F`. The flash streamer occupies `0xFB00` through `0xFD9E`. 447 bytes remain under the canary at `0xFF5D`.

The disk thread is at `0x330C`. `fat_mount` is at `0xAECF`. Boot copies them into the shell bank. The shell command loop is at `0x4E0B`. That loop is the shell client. It is not kernel code.

The yash file uses a different numbering. That file is in the shell document. It is not this product map.

## Flash image

`make plan` runs `tools/pack_plan.py` and writes `build/images/plan/socket.bin`. The file is 524288 bytes. Sector 0 is the boot ROM. The payload header starts at `0x1000`. Its length field is `0x1FF7E` and its CRC is `0xC041`.

| Physical | Contents |
| --- | --- |
| `0x00000`–`0x00FFF` | Boot ROM. Cold boot. A payload burn does not replace this sector. |
| `0x01000`–`0x01FFF` | Payload header and start code. Product bank code does not live here. |
| `0x02000`–`0x0EFFF` | ROM services. The disk server and mini-FAT are stored here. |
| `0x0F000`–`0x0FFFF` | Microkernel image. Boot copies this page to common RAM at logical `0xF000`. |
| `0x10000`–`0x1FFFF` | Shell page. This is the linked image. Boot copies it to the shell bank, `BBR` `0x80`. The scheduler and the shell client are in that page. |
| `0x20000`–`0x2FFFF` | CP/M client slot. The image is `0x0F7E` bytes from `0x20000`. The rest of the slot is `0xFF`. |
| `0x30000`–`0x7FFFF` | Free. The packer leaves these bytes at `0xFF`. |

The linked product byte at `0x1000` is a jump to `proof_main`. `proof_main` is `0xF882`. Bank code begins at `0x2000`. The shell client in the ROM page runs from `0x4E0B` to `0xA39A`.

`cpm` copies `0x1000` bytes from logical `0xE000` into the asked bank. That span is the CCP and the BDOS stub. The task PC is the CCP. The task frame sits in the gap under `0xE91D`. The client bank has no BIOS. Console and disk calls use the common syscalls.

The product disk thread mounts the card on the first request. Boot copies the ROM window into the shell bank. The disk task and the idle task run in that bank. A frame built in flash returns to address 0.

`disk_clear` zeros the FAT work area in that bank. `reap_tab` is at `0x37BE`. A store with `BBR` 0 hits the ROM copy. That store does not change the RAM copy.

The shell command `xget` receives an XMODEM-128 CRC file into the shell bank. The host check does not run that command. `flash` jumps to boot ROM address `0x0003`. That entry is the sector-0 burner. It is not a call into the shell.

Cold boot checks the payload header and the CRC. A valid payload continues at `0x1000`. Cold boot does not enter the burner. An invalid payload halts.

The payload sets `I` to `0xFF`, `IL` to `0xE0`, and interrupt mode 2 before `proof_main`. The kernel reset stub is not in sector 0. A mode 0 interrupt restarts at `0x0000`.

Do not burn `build/images/monitor/sc131-yash.bin` or `rom/sc131.bin` as this image. Those files are not this map.

A second flash socket is a select. It is not eight more banks. The shell requires ROM at the bottom of the address space and RAM at the top.

## Packed prototype

The SC131 is the pocket computer and the packed ROM. It has no expansion bus. It has one `SST39SF040` and one SD card. The SD card uses CSI/O. The select port is `0x0C`. `CNTR` is `0xCA`. `TRDR` is `0xCB`.

The product image is the kernel in `docs/architecture/method-of-operation.md`. `build/images/monitor/monitor.bin` is the yash file. `flash` writes a 64 KB image. `rom/sc131.bin` is the smoke file. It halts. SD is the only disk in this image.

The socket file for this map is `build/images/plan/socket.bin`. On 7 December 2026 the programmer wrote that file to the SST39SF040 and the verify step reported OK. The board ran that image. Cold boot entered the burner and repeated.

A later write put the rebuilt file on the chip and the verify step reported OK. The board ran that file and it still restarted. The payload now selects interrupt mode 2 before `proof_main`. The programmer wrote that file and the verify step reported OK. The board ran that file. After the shell prompt, resume returned to address 0.

The disk frame was in flash, so the return address was 0. The programmer wrote that file and the verify step reported OK. The board has not run it.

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

One disk thread is the only caller of mini-FAT.

The SC131 main disk is the SD card. The driver is the +scz180 CSI/O driver. A write of `0x0C` to port `0x0C` releases the card. A write of `0x08` selects socket 0. A write of `0x04` would select a second socket. That socket is empty on the SC131.

The planned main disk for the SC130 and the SC126 is PATA or IDE. The taskfile base is `0x10`. Copy the driver that CPM-IDE already links. The sources are z88dk `libsrc/target/rc2014/driver/ide/`. The CPM-IDE targets `z80-pata-sio`, `z80-cf-sio`, `z80-cf-acia`, and `z80-cf-uart` link that driver.

The public entry is `ide_read_sector`. LBA is `BCDE`. The buffer pointer is `HL`. Carry is set on success. `__IO_CF_PORT_BASE` is `0x10`. `__IO_CF_8_BIT` selects an 8-bit or a 16-bit transfer.

Do not copy the +yaz180 PPIDE driver. That driver talks to an 82C55. RomWBW on this family reports IDE at I/O `0x10` and PPIDE at I/O `0x20`. This image uses the IDE taskfile at `0x10`.

The PATA driver is not in this image yet. The secondary disk is not in this image. On the SC130 and the SC126 the secondary disk is the onboard SD card, or a second IDE unit.

## Page zero

Logical `0x0066` is in the bank. The Z180 starts an NMI there. `plant_page0` zeros the 36-byte default FCB at `0x005C`. It then writes `retn` at `0x0066`. The bytes are `ED 45`. `RETN` copies IFF2 to IFF1, as UM0050 specifies. A noise NMI returns with the interrupt state from before the NMI.

Those two bytes are the epilogue. They are not a jump to a counted handler. The FCB overlaps them. A program that fills the default FCB replaces the epilogue.

The monitor guest template carries the same two bytes at offset `0x66`. The word at `0x0035` stays `0xF000`. The loader page zero uses the same opcode. `tools/adapt/bank_loader.py` writes `retn` over the published `jp l_retn`. A `nop` follows so the rest of that template stays aligned.

TRAP still enters at `0x0000`. That entry is a jump. It splits a warm boot from an illegal opcode. NMI does not use that path.

## Left unchanged

`nu_decision`, the two scheduler `BBR` writes, and `CBAR` stay as the method of operation describes them. The proof common tail stays `0xFAB6`. The product serve path maps the shell bank before it reads or writes a serial ring. It then restores the previous bank.

The PATA copy waits. Empty ROM pages can hold a later ROM-resident CCP. That copy waits too.
