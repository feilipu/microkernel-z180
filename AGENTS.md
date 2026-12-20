# Agent notes

The product is one preemptive kernel. Reset enters that kernel. The monitor is the highest priority task. Hardware interrupt service stays above it. Boot starts with the monitor ready. The cpm command creates a client task. The rmb command clears that task.

ROM is 512 KB at physical 0. Fixed code runs from that ROM. Writable data for that code sits in common RAM. ROM holds the CCP, the BDOS, and the BIOS extensions until a cpm command builds a client bank. The BDOS base is pinned at `0xE900`. The standard entry is `0xE906`. The TPA is `0x0100` up to that entry, 59398 bytes. The stub ends at `0xF000`. The product BDOS stack is 128 bytes. `bdos_rec` is 128 bytes inside the stub. `secbuf` is 512 bytes in the shell bank. Its address moves when the link moves. Read the `secbuf` symbol in `build/images/product/system.map`. The seated value is in `docs/architecture/targets.md`.

The kernel has no RAM bank. The microkernel lives in common RAM. The shell is a task. A TRAP kills the current task. The disk thread and idle share the shell page zero, so a TRAP there kills that task. A TRAP in the shell kills the shell. There is no recovery task. `JP 0` while the shell is current reloads the shell stack and restarts the command loop. `JP 0` in the disk thread or idle kills that task.

The shell client uses `BBR` `0xF0`. That window is physical `0xF0000` to `0xFEFFF`. Boot copies the ROM window into that bank. The bank holds the shell, the disk task, and the disk buffer. The ASCI rings are in common RAM at `0xFB80` to `0xFE7F`. ASCI service does not switch `BBR`. The product tick maps the shell bank for the orange lamp and restores `BBR`. The nucleus stays in common RAM.

CP/M clients use `BBR` `0x80`, `0x90`, `0xA0`, `0xB0`, `0xC0`, `0xD0`, and `0xE0`. Those windows run from physical `0x80000` to `0xEEFFF`. Common RAM is physical `0xFF000` to `0xFFFFF`. The shell window meets common RAM and does not overlap it.

Common RAM keeps the switch, the interrupt code, and the tick count. The ready lists and the TCBs sit in the shell bank at `0x0200`. A client bank cannot see them. The scheduler maps the shell bank before the walk. The product common tail, the disk thread, and `fat_mount` are symbols in `build/images/product/system.map`. Boot copies the disk thread and the shell into the shell bank.

This nucleus has no detach primitive. Compute and disk work continue. A client with no serial port stays scheduled. Console output for a task with no port is held in a shared 256-byte pool, 128 bytes per detached task for two tasks; a third detached task's output is dropped while the task keeps running. Console input yields until a port is bound, then waits for a byte. `banks` names that client warm. A client that holds a port and is blocked on it stays parked until a byte arrives or the port moves. The shell with no port stays parked. On the product, `cpm` prints `Bank N`, starts the client, and gives it the shell's port through `FN_BIND`. The shell returns to the command loop and waits in `FN_CONIN` with no port. It does not print `>`. A second client can run. The shell moves the port that received the key with `Ctrl-[` and `Ctrl-]`. A client receives those bytes as data and moves it with the `Ctrl-\` prefix on cooked console calls; BIOS CONIN, BIOS READER, and BDOS 3 are raw. The shell may be left with no port. There is no `con` command. `rmb` clears a client from the shell prompt, after a port has returned. A port held by a cleared client returns to the shell when the shell holds neither port. A second `FN_SHELL` while one take is current returns `0xFF`. The product console path is `Ctrl-[` and `Ctrl-]` at the shell, or `Ctrl-\` then one of them from a client, not `FN_SHELL`.

`make check` builds the host tests under `tests/`. Those tests are not the socket image. The product binds ASCI0 to the shell at boot and leaves ASCI1 unbound. `cpm` gives the shell's port to the client. It does not bind a port the shell does not hold. The shell moves the port that received the key with `Ctrl-[` and `Ctrl-]`; a client uses the `Ctrl-\` prefix on cooked console calls, while BIOS CONIN, BIOS READER, and BDOS 3 are raw.

The plan image is `build/images/plan/socket.bin`. `make plan` also writes `product.ihx` in the repository root, the same 524288 bytes as Intel hex, and `build/images/plan/above-sector0.bin`, the 508 KB above sector 0. The shell client uses `BBR` `0xF0`. `cpm` starts banks 1 to 7. Those banks are `BBR` `0x80` through `0xE0`. `cpm 0` is refused. `BBR` `0x80` is bank 1. There is no system bank.

A valid cold reset continues at `0x1000`. `flash` enters `0x0003`. The disk thread runs in the shell bank. A frame built in flash does not stick. The seated image and the part id are in `docs/architecture/targets.md`. Read that file for the current CRC. Do not treat an older restart note as the image on the chip.

The shell document is `docs/architecture/monitor.md`. The board file is `docs/architecture/targets.md`.

## Build

The assembler is `z88dk-z80asm`. It must be on `PATH`.

The CCP source is a CPM-IDE checkout. The boot link and the adapt scripts read a z88dk checkout. Set `CPM_IDE` and `Z88DK` to those directories before `make`, or pass them on the `make` command line. When either is unset, the build uses `/home/phillip/src/CPM-IDE` and `/home/phillip/src/z88dk`. Set both on any other machine. `tools/require_build.py` runs before the assembler. `common/cpm22ccp.asm` must be the z88dk conversion from https://github.com/feilipu/CPM-IDE. A Digital Research listing (`title`, `equ not`, `org 0d000h`) is rejected. `z88dk-z80asm` reads `cpm22ccp.asm` in the working directory before `-I`, so a copy in `src/monitor` or `src/kernel` hides the checkout. `src/boot/Makefile` takes `Z88DK` with `?=`, so the environment and the command line both replace it.

From the repository root, `make -C src/kernel plan` writes `build/images/plan/socket.bin` and `product.ihx`. `socket.bin` is the operating image. `make check` runs the host tests. It does not write the socket image.

`make -C src/monitor` writes `build/images/monitor/monitor.bin`, the standalone shell. `make monitor-check` assembles it again and runs the host check. That check is `tests/shell/monitor/check.sh` and `tests/models/shell-monitor.lua`. It is not part of `make check`. Do not burn `build/images/monitor/sc131-yash.bin` as the operating image.

Set `TICKS` to the `z88dk-ticks` binary when that name is not on `PATH`. A binary that cannot run Z180 DMA0 fails the DMA probe.

`z88dk-ticks` runs Z180 DMA0. The host model returns `-1` for a DMA register so ticks times the channel, and it mirrors the span into its own table because the CPU reads that table. `io_out` still returns `-1` for ports `0x38`, `0x39`, `0x3A`, and `0x3F`. The host check contract is the Host check section of the shell document. Do not add a CP/M program to that script to prove one board run.

Inside `src/monitor/ccpimage.asm`, `$` is the offset from `ORG 0xE000`. A pad uses that offset. It does not use the absolute address.

## Capabilities

The lines below describe the standalone shell, `build/images/monitor/monitor.bin`. They are not the operating image. The product map is at the top of this file. Do not use this bank map, the BIOS at `0xEF00`, the eight-slot lock table, the tail at `0xFF4C`, or `fl_reset` at `0x007A` on the product. The product BIOS is at `0xFF00` and `WBOOT` is at `0xFF03`. Product `fl_reset` is at `0x007B`. The product does not erase sector 0.

The yash file keeps seven CP/M 2.2 banks. Bank 0 is `BBR` `0x00` and stays in flash. The shell refuses it. Banks 1 to 6 are `BBR` `0x90` through `0xE0`. Bank 7 is `BBR` `0x80`.

In that file, `BBR` `0xF0` is not a client bank. The product map assigns `BBR` `0xF0` to the shell.

Common RAM is the 4 KB window at `0xF000`. In this shell it ends at `0xFF4C`. The shell prints on both ports. A CP/M bank splits them into TTY and CRT. Each port is 115200 8N2. The clock is 36.864 MHz.

`Ctrl-[` steps to the lower warm bank. `Ctrl-]` steps to the higher warm bank. The shell is in that ring.

The card is FAT32 on the SC131 SD port. `cpm` mounts `A` through `P` from letter directories. Users 0 to 15 share one directory on each drive. The FCB stores the start cluster and the size. A later read uses that chain when the lock is gone.

Function 27 returns the allocation vector. Function 31 returns the DPB. Both are fixed: the DPB is the 8 MB disk with 8 KB blocks (BSH 6, BLM 63, DSM 1023), so the vector is always 128 bytes. Function 27 starts all 1024 bits free and sets only the blocks that `vec_used` counts. Function 31 ships that same DPB for every letter, so STAT, SD, and SURVEY report one free figure. The BIOS jump table is at `0xEF00`. `WBOOT` is at `0xEF03`. The TPA runs from `0x0100` to `0xE900`.

`flash` programs the shell in place. It compares 4096-byte sectors. It does not erase sector 0. `fl_reset` is at `0x007A`.

## Risks

The standalone lock table is eight slots. Do not add a slot without a new measurement of that file's tail at `0xFF4C`. That measurement is not the product common tail.

The standalone `flash` compares sector 0 with the seated image. A differing sector 0 prints `sector 0 kept` and stays in place. The command still programs the sectors above it. Its `fl_reset` is at `0x007A`. The product command takes no filename and jumps to ROM `0x0003`.

MP/M II wants about 13 KB to 16 KB of common memory. This common window is 4096 bytes. Do not start that client on this common size.

The IDE driver is not in this image. Do not format the card unless that was asked for. Do not send `halt`. Do not socket-burn while the chip is in the board.

## Next

CP/M 3 uses the reserved slots at `0x10000` and `0x20000`. The resident BDOS is 1536 bytes. This common window can hold it and leave 2560 bytes for a common BIOS. The shell document states the split.

MP/M II uses the slots at `0x30000` and `0x40000` after a later common size is chosen.

SC130 and SC126 keep this flash and RAM map. The planned main disk is PATA or IDE at I/O `0x10`. The onboard SD card is the secondary disk. The board file also lists SC140, SC503, SC111 with SC119, and SC722 with SC721. YAZ180 is not a target. A 20 MHz part is not a target.

## Console

Use one serial session. Do not open a second session on the same serial device. Do not use `rc-screen --stuff` for raw bytes. Write host-to-board bytes to the PTY slave.

The console script in this tree is `tools/rc-screen`. Its screen config is `tools/screenrc-rc`. The programmer wrapper is `tools/rc-burn`.

CPM-IDE keeps the same names under `.agents/scripts`. ux_module keeps `tools/rc-screen.sh`. Those copies do not insert CR before a bare LF. `tools/rc-burn` matches the CPM-IDE script. The CPM-IDE directory is https://github.com/feilipu/CPM-IDE/tree/master/.agents/scripts. The ux_module script is https://github.com/feilipu/ux_module/blob/master/tools/rc-screen.sh.

The part name for minipro 0.7.4 is `SST39SF040`. Read the identifier before a socket burn. `0xBFB7` is this flash. A socket file must be 524288 bytes. The programmer file is `product.ihx` in the repository root. Do not socket-burn while the chip is in the board. The product `flash` jumps to ROM `0x0003` and programs the plan payload from chip `0x1000`. It does not erase sector 0. Send `flash` and a return while the window owns the port. When `Retype yes to program the chip.` appears, start the sender with `screen -X exec !!.`. When the log says `ready blocks=`, type `yes` at once. Do not use `lsx` or `rc-screen --send`. The send order is the Product flash section of `docs/architecture/monitor.md`. The yash file's `flash` writes the 64 KB shell. That file is not the product.
