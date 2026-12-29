# Seven CP/M programs, one Z180

This is a preemptive kernel for the Z180. It runs several CP/M 2.2 programs at the same time. Each program has its own bank, its own page zero, and its own transient program area. The shell is a task beside them. A 256 Hz tick preempts. The disk thread and the shell outrank a client, so a long program does not own the machine.

Start a program with `cpm`. The shell prints `Bank N`, starts that client, and gives it this port. The console shows the CP/M prompt. The shell waits with no port and does not print `>`. A client left with no port stays scheduled.

Console output for a task with no port is held in a shared 256-byte pool. One detached task gets 128 bytes. Two detached tasks get 128 bytes each. A third detached task loses its output. Console input waits for a bound port, then waits for a byte.

`banks` names that client warm and prints the directory it was mounted from. A stopped or running row names that directory too. The shell row is `0 shell` while the shell holds ASCI0.

At the shell, `Ctrl-[` or `Ctrl-]` moves the port that received the key. A step back onto the shell prints `Returned` and the prompt. The shell can hold neither port. The board has two ASCI ports and seven client banks. Several programs run while two of them can talk.

The machine is a Small Computer Workshop board. The prototype is the SC131: 512 KB of flash, 512 KB of SRAM, and an SD card, at 36.864 MHz. Drives `A` through `P` are directories on one FAT32 volume. One disk thread serves every client.

A file that another bank already holds is refused for open and for read. A read does not take the claim, so a write can still start during that read. STAT counts one 8 KB block for each allocation word. One to 64 records in an extent are 8 KB. Records 65 to 128 are 16 KB. `flash` programs a new image in place and leaves sector 0 on the chip.

The shell bank is `BBR` `0xF0`. Client banks 1 to 7 are `BBR` `0x80` through `0xE0`. Common RAM is 4 KB, logical `0xF000` to `0xFFFF`. The program area in each client runs from `0x0100` up to the BDOS entry at `0xE906`, which is 59398 bytes. Six CP/M serial-number bytes at `0xE900` sit below the entry at `0xE906`.

The kernel keeps no stack and no storage there. The CCP is linked at `0xE000` and is copied back when the program returns. `CALL 5` enters at `0xE906`. The BIOS warm start is at `0xFF03`.

## RomWBW

RomWBW is the firmware most of these boards already run. HBIOS lives in ROM. Banks hold that BIOS, a RAM disk, disk buffers, and one user program area. The disk can carry many files and several operating-system images, and the loader can start CP/M 2.2, ZSDOS, CP/M 3, or another system such as FUZIX. One of those systems runs. Under CP/M, one program runs. This kernel uses the same 512 KB map and runs up to seven CP/M 2.2 programs together. The shell stays scheduled while they run.

## MP/M II

MP/M II is Digital Research's multi-user CP/M. Each console is a process in its own bank, and the clock can preempt. The Programmer's Guide (August 1982) puts the operating system in common memory, typically 16 KB, so the usual user segment is 48 KB. The System Implementor's Guide puts the whole system at about 27 KB, of which 16 KB must stay common. A program in that usual layout has 48896 bytes from `0x0100` to the common base. This kernel keeps a 4 KB common window and a private BDOS stub in each bank. The program area is 59398 bytes. Consoles and banks stay separate resources: two serial ports, seven programs.

## CP/M Plus

CP/M Plus, also called CP/M 3, is one user and one program. The banked system moves most of the BDOS into another bank. The resident BDOS is 1.5 KB, and further banks hold directory hashes and disk buffers. A tuned machine often reports a transient program area near 60 KB. Those extra banks do not hold a second program. This kernel gives each client 59398 bytes, which is less room than that tuned CP/M Plus, and it runs several of those clients at once. The calls are CP/M 2.2.

## Commands

The prompt is `>`.

- `cd [path]` sets the working directory. A path may start with `/`.
- `pwd` prints the working directory.
- `ls [path]` lists that directory. A name uses `*` and `?` in the working directory. The line shows the attribute marks, the size, and the name. A footer shows the file count, the directory count, and the free bytes.
- `disk` prints the card sector count and the byte count.
- `cpm` mounts `A` through `P` of the working directory on the lowest free bank, prints `Bank N`, and enters CP/M on this port. The shell waits with no port.
- `cpm n` prints `Bank N` and enters bank `n` on this port. A running client takes the port. A bank that has never been mounted still starts. The product does not print `no drives`. The shell waits with no port.
- `cpm path n` mounts that directory on bank `n` when that bank has no client. A live client prints `warm bank N` and keeps its drives. Exit leaves the bank cold, so the same command starts it again.
- At the shell, `Ctrl-[` moves the port that received the key to the next lower started client. `Ctrl-]` moves it to the next higher one. The shell is in that ring.
- A client receives `0x1B` and `0x1D` as data. In a client, `Ctrl-\` then `Ctrl-[` or `Ctrl-]` moves the port. A lone `Ctrl-\` waits and is not delivered. The next byte steps the port when it is `Ctrl-[` or `Ctrl-]`. Any other next byte is delivered. BIOS `CONIN`, BIOS `READER`, and BDOS function 3 skip the prefix.
- `Ctrl-P` and `Ctrl-N` replay the previous and the next command. The ring holds eight lines, and a line is 70 characters. `Ctrl-C` abandons the line. `Ctrl-U` or `Ctrl-X` erases it. `DEL` cold-restarts the shell.
- `rm path` deletes a file, or every file a `*` or `?` pattern names. `path` is a path or a file. A directory or a read-only file is refused. A pattern skips directories. The pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name.
- `cp src dst` copies a file, or every file a `*` or `?` pattern names. `src` and `dst` are paths or files. A destination that is `.`, `..`, or an existing directory keeps each raw source name. The same name in the same directory does nothing. A read-only destination is refused. A pattern in `dst` is refused. The pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name.
- `mv src dst` renames or moves a file, or every file a `*` or `?` pattern names. `src` and `dst` are paths or files. A destination that is `.`, `..`, or an existing directory keeps each raw source name. An existing file is refused. The pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name.
- `banks` prints each bank as cold, warm, stopped, or running. A warm, stopped, or running row names its directory.
- `rmb n` stops that client and clears the warm lock. The shell keeps the drive set. A later `cpm n` starts the bank again.
- `halt` prints `HALT` and stops the machine.
- `mkcpm name` makes the drive tree `name/A` through `name/P` in the volume root. The argument is one 8.3 name. A slash is refused.
- `format yes` writes one MBR FAT32 partition.
- `xget name` receives one file name into the working directory by XMODEM-128 CRC. A slash is refused.
- `flash` jumps to the ROM burner at `0x0003`. It takes no filename. Send `flash` and a return while the window owns the port. When `Retype yes to program the chip.` appears, start the sender with `screen -X exec !!.`. When the log says `ready blocks=`, type `yes` at once. Do not use `lsx`. The send order is the Product flash section of `docs/architecture/monitor.md`.

## Getting started

Burn `product.ihx` with a T48 or another programmer that accepts Intel hex. The file is the full 512 KB product, sector 0 included. For minipro 0.7.4 the part is `SST39SF040`. Read the identifier before the write. `0xBFB7` is this flash. Do not program the chip while it is in the board.

`flash` on the board sends `socket.bin` from offset `0x1000` for the header length. It leaves sector 0. It does not send `above-sector0.bin`.

`make plan` rewrites `product.ihx`. The same build writes `build/images/plan/above-sector0.bin`. That file is every byte above sector 0. It is 508 KB. Use it when a programmer must keep the sector already in the chip.

## How to build

From the repository root, with `z88dk-z80asm` on `PATH`, `CPM_IDE` and `Z88DK` set. The CCP is `common/cpm22ccp.asm` in a checkout of https://github.com/feilipu/CPM-IDE. That file is the z88dk conversion. It contains `Converted to z88dk z80asm`. A Digital Research listing that starts with `title` does not assemble: `title` is an invalid character constant, `equ not` is a syntax error, and `org 0d000h` redefines `ORG`. The assembler reads a file named `cpm22ccp.asm` in the working directory before the include path, so do not put that listing in this tree. The link also reads a checkout of https://github.com/z88dk/z88dk.

```
make -C src/kernel plan CPM_IDE=$HOME/src/CPM-IDE Z88DK=$HOME/src/z88dk
make check
```

The first command writes `build/images/plan/socket.bin`, the operating image, and `product.ihx`, the same bytes as Intel hex. It also writes `build/images/plan/above-sector0.bin`, every byte above sector 0. `flash` does not send that file. `make check` runs the kernel tests. `AGENTS.md` names the tools and the limits.

## Hardware

- SC131 is the prototype. It has 512 KB of flash, 512 KB of SRAM, and an SD card on CSI/O. ASCI0 and ASCI1 are 115200 8N2. The clock is 36.864 MHz.
- SC130 and SC126 use the same flash and RAM map. The IDE driver is not in this image.
- SC140, SC503, SC111 with SC119, and SC722 with SC721 use the same map. The board file is `docs/architecture/targets.md`.

## Documents

- `AGENTS.md` — how to build, and the limits.
- `tools/rc-screen` — the console script. `tools/rc-burn` — the programmer wrapper.
- `docs/architecture/monitor.md` — the shell commands and the disk calls.
- `docs/architecture/targets.md` — the Workshop boards.
- `docs/architecture/method-of-operation.md` — the scheduler, the banks, and the disk thread.
- `docs/README.md` — the document index.
- [Wiki](https://github.com/feilipu/microkernel-z180/wiki) — a linked copy of this map. When the two differ, these files are the source.
