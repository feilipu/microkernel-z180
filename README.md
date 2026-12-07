# Z180 microkernel for CP/M 2.2

The SC131 shell in `src/monitor/` runs CP/M 2.2 in seven RAM banks. `flash` programs the 64 KB shell into U1. The shell file is `build/images/monitor/monitor.bin`.

Each bank is one CP/M machine. Page zero, the TPA, and BDOS at `CALL 5` belong to that bank. The TPA runs from `0x0100` to `0xE900`. Common RAM is 4 KB. The shell stays in flash at bank 0. Banks 1 to 7 hold the clients.

The program area is 59392 bytes. MP/M II keeps about 16 KB in common memory, so its program area is 48896 bytes.

The mapped bank runs. The other warm banks keep their programs. Ctrl-[ steps to the lower warm bank. Ctrl-] steps to the higher warm bank. The shell is in that ring. A game can wait in one bank while `xget` receives a file.

The CPM-IDE `ZORK.CPM` image holds the Zork programs. `SYS.CPM` holds `XMODEM.COM`. Start Zork in one bank. Return to the shell and receive a file with `xget`. A later step resumes Zork at the same place. `XMODEM.COM` can receive in a second bank.

`docs/architecture/monitor.md` describes the commands and the image. The boards are `docs/architecture/targets.md`.

## Commands

The prompt is `>`.

- `cd` sets the working directory. `.` is the current directory. `..` is the parent. `cd ../..` climbs two levels. A path may start with `/`.
- `pwd` prints the working directory.
- `ls` lists a directory. The line shows the attribute marks, the size, and the name. A footer shows the file count, the directory count, and the free bytes.
- `cpm` mounts `A` through `P` of the working directory on the next free bank and enters CP/M.
- `cpm n` enters bank `n` on its saved drives.
- `cpm path n` mounts that directory on bank `n` when the bank is cold. `.` is the working directory. `..` is the parent.
- `rm name` deletes one file. A directory or a read-only file is refused.
- `cp src dst` copies one file. The same name in the same directory does nothing.
- `mv src dst` moves one file. An existing destination is refused.
- `rmb n` clears the warm lock. A later `cpm` can mount a new directory on that bank.
- `mkcpm name` makes the drive tree `name/A` through `name/P`.
- `format yes` writes one MBR FAT32 partition. `xget` receives one file by XMODEM-128 CRC. `flash` programs a file into the chip.

The shell prints `Bank N` before CP/M starts. A warm bank keeps its drives.

Ctrl-[ steps to the lower warm bank. Ctrl-] steps to the higher warm bank. The shell is in that ring. The shell does not take Ctrl-^ as a break.

## How to build

Build on the Ubuntu container. From the repository root:

```
make -C src/monitor
make monitor-check
```

The first command writes the 64 KB shell file. The second command runs the host check. That check is not `make check`. `make check` builds the nucleus. `AGENTS.md` names the tools, the risks, and the later clients.

## Hardware

- SC131 is the prototype. It has 512 KB of flash, 512 KB of SRAM, and an SD card on CSI/O. ASCI0 is 115200 8N2. ASCI1 is 115200 8N2. The clock is 36.864 MHz.
- SC130 and SC126 use the same flash and RAM map. The IDE driver is not in this image.
- SC140, SC503, SC111 with SC119, and SC722 with SC721 use the same map. The board file is `docs/architecture/targets.md`.

## Documents

- `AGENTS.md` — how to build the shell, the limits, and the later clients.
- `tools/rc-screen` — the Mac console. `tools/rc-burn` — the programmer wrapper.
- `docs/architecture/monitor.md` — the shell, the image, and the disk calls.
- `docs/architecture/targets.md` — the Workshop boards.
- `docs/README.md` — the document index.
- [Wiki](https://github.com/feilipu/microkernel-z180/wiki) — the same pages, with an index and links back to these documents.
