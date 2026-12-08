# Z180 microkernel for CP/M 2.2

The product is the kernel in `src/kernel/`. The shell is one task. Seven CP/M clients can run with it. The shell bank is `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. Client banks 1 to 7 are `BBR` `0x80` through `0xE0`. Those values are in `src/kernel/z180.inc`. Link addresses are in `build/images/product/system.map`.

`cpm n` starts bank `n` and returns to the shell prompt. `rmb n` clears that bank. Ctrl-[ and Ctrl-] move the port that received the key across the shell and the started clients. The shell may be left with no port. A step back onto the shell prints `Returned`. There is no `con` command.

Each client bank is one CP/M machine. Page zero, the TPA, and the BDOS belong to that bank. The CCP is linked at `0xE000` and meets the BDOS at `0xE900`. The BDOS base is that page. The six serial bytes sit at `0xE900`. The standard entry is `JP fbase` at `0xE906`. `CALL 5` jumps to `0xE906`. The TPA runs from `0x0100` to `0xE900`. The BIOS jump table is at `0xFF00` and `WBOOT` is at `0xFF03`. Common RAM is 4 KB. The ASCI rings sit in that window at `0xFB00` to `0xFE7F`.

The socket file is `build/images/plan/socket.bin`. `make -C src/kernel plan` builds it. Do not burn `build/images/monitor/sc131-yash.bin` as this kernel.

The program area is 59392 bytes. MP/M II keeps about 16 KB in common memory, so its program area is 48896 bytes.

The CPM-IDE `ZORK.CPM` image holds the Zork programs. `SYS.CPM` holds `XMODEM.COM`. Start Zork in one bank. The shell prompt is still there. `xget` receives a file while that bank runs.

`docs/architecture/targets.md` is the board file. `docs/architecture/monitor.md` describes the shell commands and the standalone image.

## Standalone yash file

`build/images/monitor/monitor.bin` is the standalone shell. `make -C src/monitor` builds it. In that file the shell stays in flash at bank 0. Ctrl-[ steps to the lower warm bank. Ctrl-] steps to the higher warm bank. The shell is in that ring. That file is not the product map.

## Commands

The prompt is `>`.

- `cd` sets the working directory. `.` is the current directory. `..` is the parent. `cd ../..` climbs two levels. A path may start with `/`.
- `pwd` prints the working directory.
- `ls` lists a directory. The line shows the attribute marks, the size, and the name. A footer shows the file count, the directory count, and the free bytes.
- `cpm` mounts `A` through `P` of the working directory on the next free bank and starts CP/M. On the product the shell stays at the prompt.
- `cpm n` starts bank `n`. On the product the shell stays at the prompt. In the yash file this enters that bank.
- `cpm path n` mounts that directory on bank `n` when the bank is cold. `.` is the working directory. `..` is the parent.
- Ctrl-[ moves the port that received the key to the next lower started client. Ctrl-] moves it to the next higher one. The shell is in that ring. The key is not delivered. The yash file steps warm banks with the same keys. `md` and Ctrl-\ stay in that file.
- `rm name` deletes one file. A directory or a read-only file is refused.
- `cp src dst` copies one file. The same name in the same directory does nothing.
- `mv src dst` moves one file. An existing destination is refused.
- `rmb n` clears the warm lock. A later `cpm` can mount a new directory on that bank.
- `mkcpm name` makes the drive tree `name/A` through `name/P`.
- `format yes` writes one MBR FAT32 partition. `xget` receives one file by XMODEM-128 CRC. On the product, `flash` jumps to the ROM burner at `0x0003` and takes no filename. Start the sender before that command. Do not use `lsx`. The send order is the Product flash section of `docs/architecture/monitor.md`. The yash file's `flash` programs a file into the chip.

The shell prints `Bank N` before CP/M starts. A warm bank keeps its drives.

On the product, Ctrl-[ and Ctrl-] move the port that received the key. The yash file uses those keys to step warm banks. The key is not delivered to the program. `md` dumps 16 bytes in the yash file only. Ctrl-\ detaches a yash TTY or CRT port. The product has neither.

## How to build

Build on the Ubuntu container. From the repository root:

```
make -C src/kernel plan
make -C src/monitor
make monitor-check
make check
```

The first command writes the product socket file. The second writes the 64 KB yash file. `make monitor-check` is the yash host check. It is not `make check`. `make check` builds the nucleus proofs. `AGENTS.md` names the tools, the risks, and the later clients.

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
