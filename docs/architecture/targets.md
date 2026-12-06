# Small Computer Workshop targets

The product targets are Small Computer Workshop Z180 boards. YAZ180 is not a target. This file is the board list, the clock, and the disk split. The operating image is the shell in `docs/architecture/monitor.md`. The nucleus document describes a different machine.

## Clock

Every image runs at 36.864 MHz. The oscillator can is 18.432 MHz. The image writes `CMR_X2` and `CCR_XTAL_X2`.

The PRT divides PHI by 20. Reload 7199 is the 256 Hz tick. `DCNTL_SMOKE` is `0x60`. That value is one memory wait and three I/O waits.

A mis-fetch from the 70 ns flash keeps the doubler. The next image uses two memory waits. The doubler stays on.

Idle is `HALT`. `SLP` stays unused while the doubler is on. A 20 MHz part is not a target. Do not burn this image for that part.

## Memory map

The Z180 supplies the 20-bit address. Flash occupies physical `0x00000`–`0x7FFFF`. SRAM occupies `0x80000`–`0xFFFFF`.

`CBAR` is `0xF0`. `CBR` is `0xF0`. Common Area 1 is physical `0xFF000`–`0xFFFFF`. There is no Common Area 0.

![Physical flash and SRAM, and the logical window](../diagrams/physical-map.svg)

The shell banks are in the shell document. Bank 0 is `BBR` `0x00` and stays the shell in flash. Banks 1 to 6 are `BBR` `0x90` through `0xE0`. Bank 7 is `BBR` `0x80`.

`BBR` `0xF0` aliases common RAM. It is not a CP/M bank. `CBAR` stays `0xF0`.

The nucleus document names a different set. There the system bank is `BBR` `0x80`, and the user banks stop at `0xC0`. Do not apply that set to the shell.

A second flash socket is a select. It is not eight more banks. The shell requires ROM at the bottom of the address space and RAM at the top.

## Packed prototype

The SC131 is the pocket computer and the packed ROM. It has no expansion bus. It has one `SST39SF040` and one SD card. The SD card uses CSI/O. The select port is `0x0C`. `CNTR` is `0xCA`. `TRDR` is `0xCB`.

The operating file is `build/images/monitor/monitor.bin`. `flash` writes that file. `rom/sc131.bin` is the smoke file. It halts. SD is the only disk in this image.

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

`nu_decision`, the two `BBR` writes, `CBAR`, and the common size stay as the method of operation describes them. The PATA copy waits. Empty ROM pages can hold a later ROM-resident CCP. That copy waits too.
