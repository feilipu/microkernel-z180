# Z180 microkernel for CP/M 2.2

An interrupt-driven realtime nucleus for the Z8S180 that runs CP/M 2.2 programs: one dispatcher, banked memory, a single disk owner. The smoke image and the polled loader have run on the SC131. The shell is host-proven and packed, and it is not the image in U1 (`docs/monitor.md`).

## Why this exists

Single-board Z180 machines (SC131, YAZ180) run one program per bank under ROM monitors or HBIOS today. CP/M 2.2 programs expect a whole machine each: their own page zero, their own TPA, BDOS at `CALL 5`. This kernel gives each program that whole machine — a private 60 KB bank with the same layout in every bank — while running one shared resident system underneath: one dispatcher, one disk server, serial consoles counted apart from memory banks. The model is MP/M II's (one resident OS, many banks, consoles ≠ banks) with a FreeRTOS-shaped switch and ready lists, fitted to a CPU with no memory protection and 4 KB of common memory. The full argument is `microkernel-z180-design.md`; the adversarial review it survived is `microkernel-z180-review.md`.

## Hardware required

- **Prototype: SC131** (Small Computer Central). Socketed DIL flash programmed out of circuit, 512 KB flash + 512 KB SRAM, SD card on the clocked serial port, two ASCI serial ports at 115200 8N2. Seven CP/M banks plus the system bank. The build targets the doubled 36.864 MHz clock with one memory wait — but only on a 33 MHz-rated part; read the CPU marking first (`docs/bench-inventory.md`).
- **Later board: YAZ180** — 12 application banks, PPIDE disk instead of SD, plus APU and I2C servers waiting behind the two-console milestone. Not required before then.
- **Bench:** serial console, SD card, chip puller, and the patience to read three part markings. Nothing in this tree burns hardware by itself; the first burn is `docs/first-burn.md`.

## Sources and licences

This tree is MIT (`LICENSE`). It builds on, and would not exist without:

- **z88dk** — CRT, preambles, ASCI and CSI/O drivers, minifat, assembler and `z88dk-ticks` host proofs. What is linked versus adapted, and the opt-in target gaps filed upstream, are `docs/reuse.md` and `docs/z88dk-additions.md`.
- **CPM-IDE** — the CP/M 2.2 BDOS this kernel presents, and mini-FAT, the behavior oracle and first disk backend. The BDOS contract it must meet is its `docs/bdos.md`.
- **FreeRTOS (Z180 port)** — reference for the register switch and the list/queue shapes only; timers, heap, and the HBIOS gate stay out.
- **FUZIX** — reference for the 60 KB/4 KB split and the map-kernel/map-process pattern only.
- **seL4** — discipline reference (small nucleus, passive servers) only; no code.
- **YAZ180 / YABIOS** — the bank plan, board rules, and MP/M personality this kernel will host later.

Those trees carry their own licences; only the files in this repository are MIT. Absolute `/home/phillip/src/...` paths in build files point at the author's reference layout — see `docs/reuse.md` for the mapping and adjust to yours.

## Status

The ten host images cover the software paths their proofs exercise (`make check`). The shell in `monitor/` has its own proof, `monitor/host/check.sh`, and it is not part of that `make check`. The packed shell image and the chip that is in U1 are `docs/monitor.md`. Still outside the ten proofs: the SD block transfer and the `diskio_sd.c` glue (the card-ready wait is host-proven), an illegal-opcode TRAP and the NMI pin (the handlers run when the proof calls them), and a 20 MHz image with the doubler left off.

---

# Z180 microkernel for the SC131

A CP/M 2.2 machine on a Z8S180. The prototype board is the SC131. Its flash is a socketed DIL part, programmed out of circuit. The design target is a doubled clock and one memory wait, after the CPU marking is read (`microkernel-z180-design.md:3`).

The plan is `microkernel-z180-design.md`. The adjudicated review is `microkernel-z180-review.md`. The design's opening paragraph names `z180-microkernel-review.md` (`microkernel-z180-design.md:7`). The review records that name as one word off (`microkernel-z180-review.md:73`). The file in this tree is `microkernel-z180-review.md`.

How the pieces call each other, and which bytes sit in common memory, in `BANK_0`, and in a user bank:

![Component map](docs/components.svg)

The procedure — boot, task life cycle, syscall, interrupt, disk — is `docs/method-of-operation.md`. What each image reuses from z88dk and CPM-IDE is `docs/reuse.md`. Where a z88dk target cannot serve the image, the gap is `docs/z88dk-additions.md`.

## Former directory names

The first nine images used to be named in build order. The directory is now the component.

| Directory | Former name | What this image is |
| --- | --- | --- |
| `startup` | inc1 | Clock, memory map, ASCI0 banner. Runs from flash with `BBR` left at `0x00`. |
| `bank-loader` | inc2 | Bounce-copies a system image and an application image into RAM, checksums both, then writes `BBR = 0x80`. |
| `kernel-switch` | inc3 | Cooperative register switch. Two banks yield. The switch lives in common memory. |
| `interrupt-entry` | inc4 | Kernel-mode interrupt entry, and a thousand-byte lost-wakeup test. |
| `tick-scheduler` | inc5 | PRT0 tick at 256 Hz, ready lists, and a two-port flood. Ready lists stay at 4. |
| `console-io` | inc6 | Blocking `CONIN`, a `CONST` that yields, and the syscall entry. |
| `cpm-personality` | inc7 | Per-bank CP/M console stub. Warm boot copies with cycle-steal DMA. |
| `disk-filesystem` | inc8 | One disk server. Mini-FAT mount, named read, 1024-tick card timeout. |
| `drives-consoles` | inc9 | BDOS disk calls, drive letters, a second console, and a spawn refusal. |
| `bank-switch` | — | Console attach, a per-bank drive map, and one-bank relog. Host proof only. |

Increment 0 is a bench checklist with no code (`microkernel-z180-design.md:584–586`, `docs/bench-inventory.md`). Increment 10 is written down and not built (`microkernel-z180-design.md:662–668`). `bank-switch` is the host image after drives-consoles. It is not that increment.

Each directory builds and proves one complete image. A later image carries its own copy of the earlier mechanisms. `bank-loader` is the image that includes another directory's source: `startup/z180.inc` (`bank-loader/Makefile:17`).

The machine described by the diagram is `drives-consoles/`. When an earlier directory has the same filename, that file is the proof that introduced the mechanism. The copy the socket image runs is the file in `drives-consoles/`. `bank-switch/` is the later host image for console attach, the per-bank drive map, and one-bank relog (`docs/console-and-disks.md`). `rom/sc131.bin` still packs `drives-consoles`.

## Find a line

| You want | Open |
| --- | --- |
| Reset from flash, doubler, `CBAR`, banner, flood | `startup/smoke.asm` |
| Register file for that smoke image | `startup/z180.inc` |
| Bounce copy, checksum, `bbr_commit` | `bank-loader/loader.asm` |
| Page zero and ASCI0 taken from z88dk | `bank-loader/host/z88dk_adapt.py` |
| Cooperative switch and the two `BBR` writes | `kernel-switch/switch.asm` |
| Task entry versus kernel-mode entry | `interrupt-entry/entry.asm` |
| PRT0 prologue and the ready-list walk | `tick-scheduler/tick.asm` |
| First blocking console and syscall entry | `console-io/nucleus.asm` |
| CP/M console stub, disk calls still not ready | `cpm-personality/bdos.asm` |
| Cycle-steal warm boot | `cpm-personality/wboot.asm` |
| Where the 611-byte stub is placed | `cpm-personality/host/bank_org.py` |
| Named-read client | `disk-filesystem/client.asm` |
| Card-ready wait, 1024 ticks | `disk-filesystem/sdtime.asm` |
| CSI/O SD bytes, linked from +scz180 | `mk/z88dk_link.py` |
| Host RAM-disk sector loop | `disk-filesystem/ramdisk.asm` and `drives-consoles/ramdisk.asm` |
| Full nucleus: disk waiter, two console waiters | `drives-consoles/nucleus.asm` |
| BDOS stub that sends disk calls to the server | `drives-consoles/bdos.asm` |
| Disk thread, drive letters, `rom_go` | `drives-consoles/disk.asm` |
| Tasks on the two consoles | `drives-consoles/tasks.asm` |
| Place or refuse an image at `0x0100` | `drives-consoles/spawn.asm` |
| Logical map and `proof_main` | `drives-consoles/proof.asm` lines 1–10 and `proof_main` |
| `BBR` values, priorities, syscall numbers | `drives-consoles/z180.inc` |
| CPM-IDE line ranges that are copied | `drives-consoles/host/z88dk_adapt.py` `BDOS_RANGES` and the disk ranges under it |
| FAT image the proof mounts | `drives-consoles/host/mkfat.py` |
| Console lead-in, attach, detach, relog | `bank-switch/policy.asm` |
| Per-bank drive map and the one-writer table | `bank-switch/disk.asm` `drive_map` and `ow_take` |
| Shell prompt, banks, FAT32 format, XMODEM receive | `monitor/monitor.asm` and `docs/monitor.md` |
| Detached `CONST`, `CONIN`, and `CONOUT` | `bank-switch/nucleus.asm` `sys_const` |
| Shared file, private C:, wedged bank | `bank-switch/tasks.asm` |
| FIFO order of a Ctrl-^ burst | `bank-switch/host/rx_order.py` |
| Operator answers for switch, disks, and relog | `docs/console-and-disks.md` |

Common memory in the full image starts at `0xF000`: the rings, then `asci.inc`, then `drives-consoles/nucleus.asm` (`drives-consoles/proof.asm:66–89`). `BANK_0` code at `0x0400` includes `ramdisk.asm`, `bdos_disk.inc`, `disk.asm`, `spawn.asm`, and `tasks.asm` (`drives-consoles/proof.asm:47–54`). Published minifat follows that code because `proof.asm` introduces `code_lib` and `bss_compiler` with no `ORG`, and `mk/z88dk_link.py` lists `proof.asm` first. The per-bank stub is `drives-consoles/bdos.asm` in `code_bdos`, placed so it ends at `0xF000`. The section table is `docs/sections.md`.

## Layers

A COM file sees CP/M 2.2. The personality under that view is the CPM-IDE BDOS. The nucleus under the personality is one dispatcher. One disk server owns the filesystem (`microkernel-z180-design.md:11–15`, `microkernel-z180-design.md:59–82`).

```
COM file in a user bank
    CALL 5
        CP/M 2.2 personality (per-bank copy of the stub)
            console calls wait in the nucleus
            disk calls copy a request, then syscall
                nucleus (one dispatcher, common-area switch)
                    disk server (one owner)
                        mini-FAT
                            host: RAM disk
                            SC131: CSI/O SD
```

Common Area 1 is the top 4 KB, `CBAR = 0xF0`, logical `0xF000`–`0xFFFF` (`microkernel-z180-design.md:19`). On the SC131 the system bank is `BBR = 0x80` and seven CP/M banks use `BBR` `0x90` through `0xF0` (`microkernel-z180-design.md:289–299`). This tree's images use the system bank and user banks `0x90`, `0xA0`, `0xB0`, plus spare `0xC0` (`drives-consoles/z180.inc:48–52`). The kernel stack grows down from `0xFFDE` (`microkernel-z180-design.md:223`). The interrupt table is at `0xFFE0` with `I = 0xFF` and `IL = 0xE0` (`microkernel-z180-design.md:222`, `microkernel-z180-design.md:466`).

The stock `+scz180` startup writes `CBAR = 0xE0`. This tree links a custom block that writes `CBAR = 0xF0` (`microkernel-z180-design.md:19`, `microkernel-z180-design.md:196`).

The host proof of the card-ready wait is `disk-filesystem`: `sdtime.asm` calls `asm_sd_read_byte`. `DISK_MODULES` in `mk/z88dk_link.py` also links the block routines, and the proof does not call them. Sector bytes come from `ramdisk.asm`. The `drives-consoles` image links that RAM disk as its sector backend and links the minifat subset the BDOS calls (`DRIVES_MODULES` in `mk/z88dk_link.py`). It does not link CSI/O.

## Tools

The proofs call these programs by name:

- `z88dk-z80asm` (`startup/Makefile:3`, and the same variable in each later Makefile)
- `z88dk-ticks` (`startup/host/check.sh:11`)
- `python3` (`bank-loader/host/check.sh:20`, the later adapt scripts, and `mk/z88dk_link.py`)

The build reads two trees, both by absolute path:

- `/home/phillip/src/z88dk` (`bank-loader/Makefile:7`, `bank-loader/host/z88dk_adapt.py:18`, `mk/z88dk_link.py:30`)
- `/home/phillip/src/CPM-IDE` (`CPM_BDOS` in `cpm-personality/host/z88dk_adapt.py` and in `drives-consoles/host/z88dk_adapt.py`)

Card-wait constants are `disk-filesystem/sdconst.inc`. The file list `mk/z88dk_link.py` passes to the assembler is also the list in `docs/z88dk-additions.md`.

`startup`, `bank-loader`, `kernel-switch`, and `interrupt-entry` assemble into `<component>/build/` (`startup/Makefile:6`). `tick-scheduler` through `drives-consoles` assemble into `/home/phillip/firstmate/data/mk-restructure/<component>/build` (`tick-scheduler/Makefile:8`, `console-io/Makefile:8`, `cpm-personality/Makefile:10`, `disk-filesystem/Makefile:9`, `drives-consoles/Makefile:9`). `bank-switch` defaults to `/home/phillip/firstmate/data/mk-bank-switch/bank-switch/build` (`bank-switch/Makefile:7–9`). `PROOF_ROOT` overrides that directory (`Makefile:11–12`). A top-level `make` exports `PROOF_ROOT`, and that value replaces the component default. Each `host/check.sh` writes its banner and ticks log under the same root (`startup/host/check.sh:10`, and the `PROOF=` line at the top of each later `check.sh`).

## Build everything and run every proof

From the repository root:

```
make
```

`all` depends on `check`, and `check` depends on `check-bank-switch` (`Makefile:21–23`). Each proof depends on the previous one (`Makefile:25–53`), so the proofs run as startup, bank-loader, kernel-switch, interrupt-entry, tick-scheduler, console-io, cpm-personality, disk-filesystem, drives-consoles, bank-switch. A failing recipe is not followed by the next image (`Makefile:2–3`).

One image, by itself:

```
make -C drives-consoles check
```

That target builds the image and runs `host/check.sh` (`startup/Makefile:39–40`, and the same `check: all` rule in each later Makefile). `host/check.sh` assembles again, so the proof is the build.

`make clean` removes each image's build directory (`Makefile:59–70`). For tick-scheduler through drives-consoles that directory is under `/home/phillip/firstmate/data/mk-restructure/`. `bank-switch` cleans the directory named by its `PROOF_ROOT`.

## What PASS looks like

A proof has passed when `host/check.sh` exits 0. The script prints `FAIL` and exits 1 when any check misses (`startup/host/check.sh:149–154`). Later scripts do the same with their own `print("FAIL")` / `print("PASS")` pair, except disk-filesystem, whose success line is `MINIFAT_READ_OK` (`disk-filesystem/host/check.sh:208`), drives-consoles, whose success line is `INC9_OK` (`drives-consoles/host/check.sh:207`), and bank-switch, whose success line is `BANK_SWITCH_OK` (`bank-switch/host/check.sh:246`).

`z88dk-ticks` appends a cycle count as the last stdout line unless the command passes `-no-cycles`. startup and bank-loader pass `-no-cycles` (`startup/host/check.sh:61–62`, `bank-loader/host/check.sh:91–92`). The later images keep the count. The checker treats that last line as an integer and checks the program lines above it (`kernel-switch/host/check.sh:146–153`).

The banners below are the text the checker requires. Hex fields the checker parses are shown as they must match.

### startup

The program prints two LF-terminated lines. The checker requires these substrings (`startup/host/check.sh:113–118`):

```
CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 HZ=256 FREE=3911 LED=1 ITER=<8 hex digits>
OVRN=0 RX=64 SUM=2016
```

`FREE` is `0xFFDE - 128 - ca1_data_end`. With `ca1_data_end` at `0xF017` that is 3911 (`startup/z180.inc:64–65`, `startup/smoke.asm:516`, `startup/smoke.asm:532`, `startup/host/check.sh:99–104`). The checker also requires the host log `ICR=C0`, `DCNTL=60`, `CMR=80`, `CCR=80`, `RLDR=7199`, `CNTLB=01`, `HOST_OVRN=0`, `FLOOD_SENT=64`, `LED0=04` (`startup/host/check.sh:126–139`).

The checker's own last line is `PASS`.

### bank-loader

Two ticks runs, native MMU and the Lua memory model, must print the same one-line banner (`bank-loader/host/check.sh:205`, `bank-loader/host/check.sh:186–199`):

```
COPY SYS=<4 hex>/<same> APP=<4 hex>/<same> CHUNKS=<2 hex> BBR=80 AT=<bbr_commit> SUM=<KEY_SUM> MARK=<MARK_SYS> AMARK=<MARK_APP> ARET=<APP_RET_VAL> PROBE=<ram>/<flash>/<ram> APROBE=<ram>/<flash>/<ram> BACK=80
```

Flash and RAM checksums of each image match, and both backends agree (`bank-loader/host/check.sh:220–221`, `bank-loader/host/check.sh:270`). The checker's last line is `PASS`.

### kernel-switch

Program lines, then the ticks cycle count (`kernel-switch/host/check.sh:155–162`):

```
90 000001
A0 000001
90 000002
A0 000002
PASS YIELDS=<8 hex> TAIL=<8 hex> TASK=00000000 CANARY=OK REGS=OK IFF=OK
<cycle count, at least 2211840000>
```

`YIELDS` is `2 * CHECKS_EACH + 1` and `TAIL` is one more than `YIELDS` (`kernel-switch/host/check.sh:168–169`). `CHECKS_EACH` is 230000 (`kernel-switch/proof.asm:22`). The minute floor is 2211840000 T-states (`kernel-switch/host/check.sh:12`, `kernel-switch/host/check.sh:171`). The checker's last line is `PASS`.

### interrupt-entry

Five program lines (`interrupt-entry/host/check.sh:224–243`):

```
A PASS COUNT=00000020 SP=<task SP> KMODE=<8 hex>
B PASS COUNT=00000020 SP=<same SP> GAP_KMODE=00000020 GAP_TASK=00000000
WAKE PASS COUNT=000003E8 SP=<same SP>
C PASS TICKS=00000100 RX0=<8 hex> RX1=<8 hex> OVRN=00000000 NEST=<02–04> KMODE=<8 hex>
PASS
```

`000003E8` is 1000. The task SP is in `0xEE80`–`0xEEFF` and is the same on A, B, and WAKE. `OVRN` is zero. A corrupt register image prints `FAIL CORRUPT` and stops before this banner, so the banner does not carry a corruption count. The checker's last line is `PASS`.

### tick-scheduler

Six program lines. The sixth is exactly `PASS` (`tick-scheduler/host/check.sh:230–241`). The fifth is `FALLBACK=unused` (`tick-scheduler/proof.asm:553`, `tick-scheduler/host/check.sh:268`). `TICKS=00025800` is 153600, ten minutes at 256 Hz (`tick-scheduler/host/check.sh:84`, `tick-scheduler/host/check.sh:272`). `RUNA` and `RUNB` are each half of that (`tick-scheduler/host/check.sh:274`). `OV0` and `OV1` are zero (`tick-scheduler/host/check.sh:271`). `LISTS=04` (`tick-scheduler/host/check.sh:278`). The checker's last line is `PASS`.

### console-io

The banner ends with a line that is exactly `PASS` (`console-io/host/check.sh:190`). The fields above it include `WAKE=03E8` (1000), `SPIN=00`, `OV0=0000`, `OV1=0000`, `ECHO=043A` (1082) (`console-io/host/check.sh:214–222`). The echo file is 1000 planted bytes, then `Hello from ASCI0.\n`, then 64 flood bytes (`console-io/host/check.sh:177–180`). The checker's last line is `PASS`.

### cpm-personality

The banner ends with a line that is exactly `PASS`. Required fields include `VER=0022`, `DSK=FF`, `F14=FF`, `END=F000`, `RST=7`, `NMI=1`, `TRAP=1`, `BIOS=1`, and task B's own `BDRV=05`, `BUSR=07`, `BDMA=2222`. CONIN on a nonzero port returns `0x1A` and does not block. The echo file is eight spaces, `OKZ`, a tab byte, `Hi`, CR, `Q`, then `P` from the BIOS `CONOUT` proof. The checker's last line is `PASS`.

### disk-filesystem

The program banner contains a line that is exactly `PASS`, and a line `T4=1024 T1=256 WAIT=<n> WRAP=<n> EDGE=<n> SEC=<high byte of EDGE> ERR=02 WR=0 FS=02 N=64 MATCH=1`. `WAIT`, `WRAP`, and `EDGE` are each in 1022..1026. `ERR=02` is the card-removed code (`ERR_CARD_REMOVED` in `disk-filesystem/sdconst.inc`). The gap behind that constant is `diskio-bounded-wait` in `docs/z88dk-additions.md`. The named-file bytes are the `0x5A+i` pattern. The checker's success line is `MINIFAT_READ_OK`.

### drives-consoles

The program banner contains a line that is exactly `PASS` (`drives-consoles/host/check.sh:173`). Required fields (`drives-consoles/host/check.sh:182–200`):

```
SPAWN=FF FIT=00 CAN=C3 HELLO=1 OTH=0 N=<at least 40> COPY=1 GROW=1 S1=0001 S2=0001 CS=1 SRCH=1 BD=1 CD=1 BONLY=1 PAIR=1 OVF=1 PAGE=1 TRAP=1 COM=1
```

`SPAWN=FF` is the refusal (`spawn_image` returns `A = 0xFF` and writes nothing). `GROW=1` is `prove_grow`: a write past the old end shows the new record count before close, a second file does not make the next write erase the earlier records, and a hole reads back as zeros. `PAGE`, `TRAP`, and `COM` are the page-zero, trap-handler, and two-COM proofs. The checker's success line is `INC9_OK`. The banner's last number is the z88dk-ticks tail after `jp 0`. `MAX_CYCLES` in that image's host-io file is the host duration.

### bank-switch

The program banner contains a line `F=<n>` and a line that is exactly `PASS`. The ticks count is the last line. `F=` is at least 4 (`bank-switch/host/check.sh:227–234`). The checker also requires (`bank-switch/host/check.sh:198–216`):

```
EVT_AWAY=2 EVT_BACK=1 RELOG_BANK=83 MARK=5 STAGE=3 A_COUNT=32 B_COUNT>=8
```

`A_COUNT` equals `LAST_AS`. Bank 1's counter moves by at least 4 while the console is on bank 2. The bytes after the return snapshot contain at least `F=` `A` bytes. `RELOG_BANK=83` is bank 3 restarted (`0x80` plus 3). The one-writer sentence is present twice, and `policy.asm` names the Ctrl-^ lead-in (`bank-switch/host/check.sh:88–90`). The checker's success line is `BANK_SWITCH_OK`.

## Bench, then the first socket

Increment 0 is filled in at the board before any chip is burned: `docs/bench-inventory.md`.

The startup image is the first burn: `docs/first-burn.md`. Host proofs do not program a device. A green `make check` is the software line. The socket, the 70 ns fetch, a real overrun, a pulled card, and a power cycle stay on the bench (`microkernel-z180-design.md:574`).
