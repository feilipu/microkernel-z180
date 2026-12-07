# Agent notes

The product is one preemptive kernel. Reset enters that kernel. The monitor is the highest priority task. Hardware interrupt service stays above it. Boot starts with the monitor ready. The cpm command creates a client task. The rmb command clears that task. The banks command names each bank cold, warm, stopped, or running.

The disk task at priority 2 services the disk queue. Each serial port is a queue. The task bound to a port can take the monitor. The shell handlers stay in the system bank. Common memory keeps the switch, the four count bytes, and the wake flags. The ring buffers, the ready lists, and the queues sit in the system bank.

This nucleus has no detach primitive. Compute and disk work continue. A console-blocked task stays parked until a byte arrives or that task is killed. A second `FN_SHELL` while one take is current returns `0xFF`.

`make check` builds this kernel. The monitor is inserted before the first decision. `FN_SHELL` is the take. `FN_RELEASE` returns to the task that took it. Task A is bound to ASCI0 and takes the monitor at its start. Task B is bound to ASCI1.

The yash command loop in `src/monitor/` is the program that shell task runs. That loop is not linked into `build/images/system/system.bin` yet. `make -C src/monitor` still writes `build/images/monitor/monitor.bin`. Do not burn that file over the kernel, and do not burn the kernel over the chip until the yash loop is the shell task body.

`rom/sc131.bin` is the smoke file. It halts. Do not describe it as the operating image. Do not burn it over the shell.

The shell document is `docs/architecture/monitor.md`. The board file is `docs/architecture/targets.md`.

## Build

Build on the Ubuntu container. The tree there is `/data/microkernel-z180`. On the Mac the same tree is `/Users/phillip/Container/ubuntu-data/microkernel-z180`. Enter it with `hc exec --on ubuntu`. Do not stop the container. The z88dk names are on `PATH` there.

The assembler is `z88dk-z80asm`. The CCP source is the CPM-IDE tree at `/home/phillip/src/CPM-IDE`. Override that path with `CPM_IDE` when the checkout is elsewhere.

From the repository root, `make -C src/monitor` writes the shell file. `make monitor-check` assembles it again and runs the host check. That check is `tests/shell/monitor/check.sh` and `tests/models/shell-monitor.lua`. It is not part of `make check`.

`z88dk-ticks` does not run Z180 DMA0. The host model owns memory and copies on a DMA0 start. `io_out` still returns `-1` for ports `0x38`, `0x39`, `0x3A`, and `0x3F`. The host check contract is the Host check section of the shell document. Do not add a CP/M program to that script to prove one board run.

Inside `src/monitor/ccpimage.asm`, `$` is the offset from `ORG 0xE000`. A pad uses that offset. It does not use the absolute address.

## Capabilities

The shell keeps seven CP/M 2.2 banks. Bank 0 is `BBR` `0x00` and stays in flash. The shell refuses it. Banks 1 to 6 are `BBR` `0x90` through `0xE0`. Bank 7 is `BBR` `0x80`.

`BBR` `0xF0` aliases common RAM. It is not a CP/M bank.

Common RAM is the 4 KB window at `0xF000`. In this shell it ends at `0xFF5B`. The shell prints on both ports. A CP/M bank splits them into TTY and CRT. Each port is 115200 8N2. The clock is 36.864 MHz.

Ctrl-[ steps to the lower warm bank. Ctrl-] steps to the higher warm bank. The shell is in that ring. The shell does not use Ctrl-^ as a break.

The card is FAT32 on the SC131 SD port. `cpm` mounts `A` through `P` from letter directories. Users 0 to 15 share one directory on each drive. The FCB stores the start cluster and the size. A later read uses that chain when the lock is gone.

Function 27 returns the allocation vector. Function 31 returns one disk parameter block for every letter. That block is 8 MB with 2 KB blocks. The BIOS jump table is at `0xEF00`. `WBOOT` is at `0xEF03`. The TPA runs from `0x0100` to `0xE900`.

`flash` programs the shell in place. It compares 4096-byte sectors. It does not erase sector 0. `fl_reset` stays at `0x007B`.

## Risks

The lock table is eight slots. Do not add a slot without a new measurement of the tail at `0xFF5B`.

Compare sector 0 with the seated image before a flash. Abort the flash when those bytes differ or when `fl_reset` has moved. A differing sector 0 is left in place, and the command still programs the sectors above it.

MP/M II wants about 13 KB to 16 KB of common memory. This shell has 4096 bytes. Do not start that client on this common size.

The IDE driver is not in this image. Do not format the card in the board unless that was asked for. Do not send `halt`.

In the nucleus console proof, digit 7 is `BBR` `0xF0`. Do not apply that value to shell bank 7.

## Next

CP/M 3 uses the reserved slots at `0x10000` and `0x20000`. The resident BDOS is 1536 bytes. This common window can hold it and leave 2560 bytes for a common BIOS. The shell document states the split.

MP/M II uses the slots at `0x30000` and `0x40000` after a later common size is chosen.

SC130 and SC126 keep this flash and RAM map. The planned main disk is PATA or IDE at I/O `0x10`. The onboard SD card is the secondary disk. The board file also lists SC140, SC503, SC111 with SC119, and SC722 with SC721. YAZ180 is not a target. A 20 MHz part is not a target.

## Console

Programmer and serial stay on the Mac. Use the existing `rc-screen` session. Do not open a second screen. Do not use `rc-screen --stuff` for raw bytes. Write host-to-board bytes to the PTY slave.

The console script in this tree is `tools/rc-screen`. Its screen config is `tools/screenrc-rc`. The programmer wrapper is `tools/rc-burn`.

CPM-IDE keeps the same names under `.agents/scripts`. ux_module keeps `tools/rc-screen.sh`. Those copies do not insert CR before a bare LF. `tools/rc-burn` matches the CPM-IDE script. The CPM-IDE directory is https://github.com/feilipu/CPM-IDE/tree/master/.agents/scripts. The ux_module script is https://github.com/feilipu/ux_module/blob/master/tools/rc-screen.sh.

The part name for minipro 0.7.4 is `SST39SF040`. Read the identifier before a socket burn. `0xBFB7` is this flash. A socket file must be 524288 bytes. Do not socket-burn while the chip is in the board. The in-situ command is `flash` of the 64 KB shell.
