# Z180 microkernel for the SC131

A CP/M 2.2 machine on a Z8S180. The prototype board is the SC131. Its flash is a socketed DIL part, programmed out of circuit. The design target is a doubled clock and one memory wait, after the CPU marking is read (`microkernel-z180-design.md:3`).

The plan is `microkernel-z180-design.md`. The adjudicated review is `microkernel-z180-review.md`. The design's opening paragraph names `z180-microkernel-review.md` (`microkernel-z180-design.md:7`). The review records that name as one word off (`microkernel-z180-review.md:73`). The file in this tree is `microkernel-z180-review.md`.

Increments 1–9 are landed. Increment 0 is a bench checklist with no code (`microkernel-z180-design.md:584–586`, `docs/bench-inventory.md`). Increment 10 is written down and not built (`microkernel-z180-design.md:662–668`).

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

Common Area 1 is the top 4 KB, `CBAR = 0xF0`, logical `0xF000`–`0xFFFF` (`microkernel-z180-design.md:19`). On the SC131 the system bank is `BBR = 0x80` and seven CP/M banks use `BBR` `0x90` through `0xF0` (`microkernel-z180-design.md:289–299`). The kernel stack grows down from `0xFFDE` (`microkernel-z180-design.md:223`). The interrupt table is at `0xFFE0` with `I = 0xFF` and `IL = 0xE0` (`microkernel-z180-design.md:222`, `microkernel-z180-design.md:466`).

The stock `+scz180` startup writes `CBAR = 0xE0`. This tree links a custom block that writes `CBAR = 0xF0` (`microkernel-z180-design.md:19`, `microkernel-z180-design.md:196`).

## How increments 1–9 fit

The order is the review's order. A failure in proofs 1–5 stops the line (`microkernel-z180-design.md:576`, `microkernel-z180-review.md:50`). The top-level `Makefile` encodes that order: each proof is a prerequisite of the next.

| Inc | What it adds | Where it lives |
| --- | --- | --- |
| 1 | Clock, memory map, ASCI0 banner, short flood. Runs from flash with `BBR` left at `0x00`. | `inc1/smoke.asm:1–9` |
| 2 | Bounce-copies a system image and an application image into RAM, checksums both, then writes `BBR = 0x80`. | `inc2/loader.asm:1–16` |
| 3 | Cooperative register switch. Two banks yield. The switch lives in common memory. | `inc3/proof.asm:1–14`, `inc3/switch.asm:1–17` |
| 4 | Kernel-mode interrupt entry, plus a thousand-byte lost-wakeup test. | `inc4/proof.asm:1–12`, `inc4/entry.asm:1–18` |
| 5 | PRT0 tick at 256 Hz and a two-port flood. Ready lists stay at 4. | `inc5/proof.asm:1–10` |
| 6 | Blocking `CONIN` and a `CONST` that yields. No filesystem. | `inc6/proof.asm:1–10` |
| 7 | Per-bank CP/M console stub. Warm boot copies with cycle-steal DMA. Disk calls return not ready. | `inc7/proof.asm:1–16`, `inc7/bdos.asm:1–10` |
| 8 | One disk server. Mini-FAT mount, named read, 1024-tick card timeout. | `inc8/proof.asm:1–15`, `inc8/sdtime.asm:1–9` |
| 9 | BDOS disk calls, drive letters, a second console, and a spawn refusal. | `inc9/proof.asm:1–10`, `inc9/nucleus.asm:1–4`, `inc9/spawn.asm:1–8` |

What each increment reuses from z88dk and CPM-IDE, and what it writes itself, is `docs/reuse.md`.

## Tools

The proofs call these programs by name:

- `z88dk-z80asm` (`inc1/Makefile:3`, and the same variable in each later Makefile)
- `z88dk-ticks` (`inc1/host/check.sh:9`)
- `python3` (`inc2/host/check.sh:19`, and the later adapt scripts)

These trees are absolute paths inside the adapt scripts and the increment 2 Makefile:

- `/home/phillip/src/z88dk` (`inc2/Makefile:7`, `inc2/host/z88dk_adapt.py:17`)
- `/home/phillip/src/CPM-IDE` (`inc7/host/z88dk_adapt.py:190`)
- `/home/phillip/src/z88dk-libraries` (`inc8/host/z88dk_adapt.py:27`)

Increments 1–4 assemble into `incN/build/` (`inc1/Makefile:5`). Increments 5–9 assemble into `/home/phillip/firstmate/data/mk-incN/build` (`inc5/Makefile:6`, `inc6/Makefile:6`, `inc7/Makefile:8`, `inc8/Makefile:7`, `inc9/Makefile:6`). Each `host/check.sh` writes its banner and ticks log under `/home/phillip/firstmate/data/mk-incN/` (`inc1/host/check.sh:8`, and the `PROOF=` line at the top of each later `check.sh`).

## Build everything and run every proof

From the repository root:

```
make
```

`all` depends on `check`, and `check` depends on `check-inc9` (`Makefile:14–16`). Each `check-incN` depends on `check-inc(N-1)` (`Makefile:21–43`), so the proofs run as 1, 2, 3, 4, 5, 6, 7, 8, 9. A failing recipe is not followed by the next increment (`Makefile:2–3`).

One increment, by itself:

```
make -C incN check
```

That target builds the image and runs `host/check.sh` (`inc1/Makefile:15–16`, and the same `check: all` rule in each later Makefile). `host/check.sh` assembles again, so the proof is the build.

`make clean` removes each increment's build directory (`Makefile:45–54`). For increments 5–9 that directory is under `/home/phillip/firstmate/data/`.

## What PASS looks like

A proof has passed when `host/check.sh` exits 0. The script prints `FAIL` and exits 1 when any check misses (`inc1/host/check.sh:116–121`). Later scripts do the same with their own `print("FAIL")` / `print("PASS")` pair, except increment 8, whose success line is `MINIFAT_READ_OK` (`inc8/host/check.sh:204`), and increment 9, whose success line is `INC9_OK` (`inc9/host/check.sh:198`).

`z88dk-ticks` appends a cycle count as the last stdout line unless the command passes `-no-cycles`. Increments 1 and 2 pass `-no-cycles` (`inc1/host/check.sh:32`, `inc2/host/check.sh:90`). Increments 3–9 keep the count. The checker treats that last line as an integer and checks the program lines above it (`inc3/host/check.sh:145–153`).

The banners below are the text the checker requires. Hex fields the checker parses are shown as they must match.

### Increment 1

The program prints two LF-terminated lines. The checker requires these substrings (`inc1/host/check.sh:80–85`):

```
CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 HZ=256 FREE=3885 LED=1 ITER=<8 hex digits>
OVRN=0 RX=64 SUM=2016
```

`FREE` is `0xFFDE - 128 - ca1_data_end`. With `ca1_data_end` at `0xF031` that is 3885 (`inc1/z180.inc:64–65`, `inc1/smoke.asm:632`, `inc1/smoke.asm:648`, `inc1/host/check.sh:70`). The checker also requires the host log `ICR=C0`, `DCNTL=60`, `CMR=80`, `CCR=80`, `RLDR=7199`, `CNTLB=01`, `HOST_OVRN=0`, `FLOOD_SENT=64`, `LED0=04` (`inc1/host/check.sh:93–106`).

The checker's own last line is `PASS`.

### Increment 2

Two ticks runs, native MMU and the Lua memory model, must print the same one-line banner (`inc2/host/check.sh:204`, `inc2/host/check.sh:185–198`):

```
COPY SYS=<4 hex>/<same> APP=<4 hex>/<same> CHUNKS=<2 hex> BBR=80 AT=<bbr_commit> SUM=<KEY_SUM> MARK=<MARK_SYS> AMARK=<MARK_APP> ARET=<APP_RET_VAL> PROBE=<ram>/<flash>/<ram> APROBE=<ram>/<flash>/<ram> BACK=80
```

Flash and RAM checksums of each image match, and both backends agree (`inc2/host/check.sh:219–220`, `inc2/host/check.sh:269`). The checker's last line is `PASS`.

### Increment 3

Program lines, then the ticks cycle count (`inc3/host/check.sh:154–161`):

```
90 000001
A0 000001
90 000002
A0 000002
PASS YIELDS=<8 hex> TAIL=<8 hex> TASK=00000000 CANARY=OK REGS=OK IFF=OK
<cycle count, at least 2211840000>
```

`YIELDS` is `2 * CHECKS_EACH + 1` and `TAIL` is one more than `YIELDS` (`inc3/host/check.sh:167–168`). `CHECKS_EACH` is 230000 (`inc3/proof.asm:20`). The minute floor is 2211840000 T-states (`inc3/host/check.sh:11`, `inc3/host/check.sh:170`). The checker's last line is `PASS`.

### Increment 4

Five program lines (`inc4/host/check.sh:223–242`):

```
A PASS COUNT=00000020 SP=<task SP> KMODE=<8 hex>
B PASS COUNT=00000020 SP=<same SP> GAP_KMODE=00000020 GAP_TASK=00000000
WAKE PASS COUNT=000003E8 SP=<same SP>
C PASS TICKS=00000100 RX0=<8 hex> RX1=<8 hex> OVRN=00000000 CORRUPT=00000000 NEST=<02–04> KMODE=<8 hex>
PASS
```

`000003E8` is 1000. The task SP is in `0xEE80`–`0xEEFF` and is the same on A, B, and WAKE (`inc4/host/check.sh:254–255`). `OVRN` and `CORRUPT` are zero (`inc4/host/check.sh:259`). The checker's last line is `PASS`.

### Increment 5

Six program lines. The sixth is exactly `PASS` (`inc5/host/check.sh:229–240`). The fifth is `FALLBACK=unused` (`inc5/proof.asm:551`, `inc5/host/check.sh:267`). `TICKS=00025800` is 153600, ten minutes at 256 Hz (`inc5/host/check.sh:83`, `inc5/host/check.sh:271`). `RUNA` and `RUNB` are each half of that (`inc5/host/check.sh:273`). `OV0` and `OV1` are zero (`inc5/host/check.sh:270`). `LISTS=04` (`inc5/host/check.sh:277`). The checker's last line is `PASS`.

### Increment 6

The banner ends with a line that is exactly `PASS` (`inc6/host/check.sh:189`). The fields above it include `WAKE=03E8` (1000), `SPIN=00`, `OV0=0000`, `OV1=0000`, `ECHO=043A` (1082) (`inc6/host/check.sh:213–221`). The echo file is 1000 planted bytes, then `Hello from ASCI0.\n`, then 64 flood bytes (`inc6/host/check.sh:176–179`). The checker's last line is `PASS`.

### Increment 7

The banner ends with a line that is exactly `PASS` (`inc7/host/check.sh:171`). Required fields include `VER=0022`, `DSK=FF`, `F14=FF`, `END=F000`, and task B's own `BDRV=05`, `BUSR=07`, `BDMA=2222` (`inc7/host/check.sh:193–203`). The echo file is eight spaces, `OKZ`, a tab byte, `Hi`, CR, `Q` (`inc7/host/check.sh:160–161`). The checker's last line is `PASS`.

### Increment 8

The program banner contains a line that is exactly `PASS`, and the line `T4=1024 T1=256 WAIT=1024 SEC=4 ERR=02 WR=0 FS=02 N=64 MATCH=1` (`inc8/host/check.sh:174`, `inc8/host/check.sh:187–195`). `ERR=02` is the card-removed code (`inc8/host/z88dk_adapt.py:400–403`). The checker's success line is `MINIFAT_READ_OK` (`inc8/host/check.sh:204`).

### Increment 9

The program banner contains a line that is exactly `PASS` (`inc9/host/check.sh:164`). Required fields (`inc9/host/check.sh:173–191`):

```
SPAWN=FF FIT=00 CAN=C3 HELLO=1 OTH=0 N=<at least 40> COPY=1 S1=0001 S2=0001 CS=1 SRCH=1 BD=1 CD=1 BONLY=1
```

`SPAWN=FF` is the refusal (`inc9/spawn.asm:5–6`). The checker's success line is `INC9_OK` (`inc9/host/check.sh:198`).

## Bench, then the first socket

Increment 0 is filled in at the board before any chip is burned: `docs/bench-inventory.md`.

The increment 1 image is the first burn: `docs/first-burn.md`. Host proofs do not program a device. A green `make check` is the software line. The socket, the 70 ns fetch, a real overrun, a pulled card, and a power cycle stay on the bench (`microkernel-z180-design.md:574`).
