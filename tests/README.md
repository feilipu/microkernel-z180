# Host proofs

The operating image is the shell. Build it with `make -C src/monitor`. Run the host check with `make monitor-check`. The contract is the Host check section of `docs/architecture/monitor.md`.

`make check` runs ten nucleus cases. Those cases are a different machine. Do not apply their bank numbers to the shell. `make rom-check` rebuilds the smoke file `rom/sc131.bin`. That file halts. Do not burn it over the shell.

Each nucleus case builds one image and runs it under `z88dk-ticks`. Every `check.sh` assembles that image from the sources its `Makefile` names. `make check` follows `tests/cases.mk` and stops at the first failure. `make verify` runs the nucleus suite, the smoke rebuild, and the shell check.

## How to add a case

1. Add the sources: a frozen stage goes under `tests/<type>/<case>/image/` with its own `z180.inc`; a product case (`tests/boot/*`, `tests/storage/system`, `tests/shell/monitor`) builds from `src/`.
2. Add the device model under `tests/models/`, data fixtures under `tests/fixtures/`, shared generators under `tools/`. Nothing case-local stays in a `host/` directory.
3. Add `check.sh` beside the case (or beside `image/`, for stages). It must assemble with `z88dk-z80asm -mz180`, write every artifact under `$PROOF` (default `$BUILD_ROOT/proofs/<case>`), read every model path from the environment with a relative fallback, and exit 0 printing the manifest success line only when every assertion holds.
4. Add the case slug, directory, and success line to `tests/cases.mk`, and a `check-<case>` / `image-<case>` chain link in the top-level `Makefile`.

## Nucleus checker lines

These lines belong to the nucleus cases. They are not the shell. A nucleus `check.sh` has passed when it exits 0.

The script prints `FAIL` and exits 1 when any check misses. `z88dk-ticks` appends a cycle count as the last stdout line unless the command passes `-no-cycles`. The boot cases pass `-no-cycles`. The later cases treat that last line as an integer and check the program lines above it.

Transcript artifacts, per case, under `build/proofs/<case>/`:

- every case: `banner.txt`, `ticks.err` (with a `ticks_exit=0` trailer);
- `boot-loader`: `native-banner.txt`, `native-proof.txt`, `native-ticks.err`, `model-banner.txt`, `model-proof.txt`, `model-ticks.err`, plus generated `page0.inc`, `asci_ca1.inc`;
- `io-console`, `io-personality`: `host-io.txt`, `echo.bin`;
- `storage-disk`, `storage-system`, `consoles-bank-switch`, `consoles-roam`: `host-io.txt`, `fat16.bin`; the system cases also write `tx0.bin`, `tx1.bin`;
- `kernel-tick` and every later case: `progress.txt` (a live side-channel; the checker does not read it);
- `shell-monitor`: `banner.txt`, `ticks.err`, `card.bin`;
- `rom`: `sc131-a.bin`, `sc131-b.bin` (the two clean rebuilds) under `build/rom/`.

## The banners

The banners below are the text each checker requires. Hex fields the checker parses are shown as they must match.

### boot-smoke

The program prints two LF-terminated lines. The checker requires these substrings (`tests/boot/smoke/check.sh`):

```
CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 HZ=256 FREE=3911 LED=1 ITER=<8 hex digits>
OVRN=0 RX=64 SUM=2016
```

`FREE` is `0xFFDE - 128 - ca1_data_end`. With `ca1_data_end` at `0xF017` that is 3911 (`src/boot/z180.inc`, `src/boot/smoke.asm`). The checker also requires the host log `ICR=C0`, `DCNTL=60`, `CMR=80`, `CCR=80`, `RLDR=7199`, `CNTLB=01`, `HOST_OVRN=0`, `FLOOD_SENT=64`, `LED0=04`.

The checker's own last line is `PASS`.

### boot-loader

Two ticks runs, native MMU and the Lua memory model, must print the same one-line banner (`tests/boot/loader/check.sh`):

```
COPY SYS=<4 hex>/<same> APP=<4 hex>/<same> CHUNKS=<2 hex> BBR=80 AT=<bbr_commit> SUM=<KEY_SUM> MARK=<MARK_SYS> AMARK=<MARK_APP> ARET=<APP_RET_VAL> PROBE=<ram>/<flash>/<ram> APROBE=<ram>/<flash>/<ram> BACK=80
```

Flash and RAM checksums of each image match, and both backends agree. The checker's last line is `PASS`.

### kernel-switch

Program lines, then the ticks cycle count (`tests/kernel/switch/check.sh`):

```
90 000001
A0 000001
90 000002
A0 000002
PASS YIELDS=<8 hex> TAIL=<8 hex> TASK=00000000 CANARY=OK REGS=OK IFF=OK
<cycle count, at least 2211840000>
```

`YIELDS` is `2 * CHECKS_EACH + 1` and `TAIL` is one more than `YIELDS`. `CHECKS_EACH` is 230000 (`tests/kernel/switch/image/proof.asm`). The minute floor is 2211840000 T-states. The checker's last line is `PASS`.

### kernel-interrupt

Five program lines (`tests/kernel/interrupt/check.sh`):

```
A PASS COUNT=00000020 SP=<task SP> KMODE=<8 hex>
B PASS COUNT=00000020 SP=<same SP> GAP_KMODE=00000020 GAP_TASK=00000000
WAKE PASS COUNT=000003E8 SP=<same SP>
C PASS TICKS=00000100 RX0=<8 hex> RX1=<8 hex> OVRN=00000000 NEST=<02–04> KMODE=<8 hex>
PASS
```

`000003E8` is 1000. The task SP is in `0xEE80`–`0xEEFF` and is the same on A, B, and WAKE. `OVRN` is zero. A corrupt register image prints `FAIL CORRUPT` and stops before this banner, so the banner does not carry a corruption count. The checker's last line is `PASS`.

### kernel-tick

Six program lines. The sixth is exactly `PASS` (`tests/kernel/tick/check.sh`). The fifth is `FALLBACK=unused` (`tests/kernel/tick/image/proof.asm`). `TICKS=00025800` is 153600, ten minutes at 256 Hz. `RUNA` and `RUNB` are each half of that. `OV0` and `OV1` are zero. `LISTS=04`. The checker's last line is `PASS`.

### io-console

The banner ends with a line that is exactly `PASS` (`tests/io/console/check.sh`). The fields above it include `WAKE=03E8` (1000), `SPIN=00`, `OV0=0000`, `OV1=0000`, `ECHO=043A` (1082). The echo file is 1000 planted bytes, then `Hello from ASCI0.\n`, then 64 flood bytes. The checker's last line is `PASS`.

### io-personality

The banner ends with a line that is exactly `PASS`. Required fields include `VER=0022`, `DSK=FF`, `F14=FF`, `END=F000`, `RST=7`, `NMI=1`, `TRAP=1`, `BIOS=1`, and task B's own `BDRV=05`, `BUSR=07`, `BDMA=2222`. `NMI=1` means the proof checked `ED 45` at `0x0066` and recorded that check. The vector itself does not count. CONIN on a nonzero port returns `0x1A` and does not block. The echo file is eight spaces, `OKZ`, a tab byte, `Hi`, CR, `Q`, then `P` from the BIOS `CONOUT` proof. The checker's last line is `PASS`.

### storage-disk

The program banner contains a line that is exactly `PASS`, and a line `T4=1024 T1=256 WAIT=<n> WRAP=<n> EDGE=<n> SEC=<high byte of EDGE> ERR=02 WR=0 FS=02 N=64 MATCH=1`. `WAIT`, `WRAP`, and `EDGE` are each in 1022..1026. `ERR=02` is the card-removed code (`ERR_CARD_REMOVED` in `tests/storage/disk/image/sdconst.inc`). The gap behind that constant is `diskio-bounded-wait` in `docs/upstream/z88dk-additions.md`. The named-file bytes are the `0x5A+i` pattern. The checker's success line is `MINIFAT_READ_OK`.

### storage-system

The program banner contains a line that is exactly `PASS` (`tests/storage/system/check.sh`). Required fields:

```
SPAWN=FF FIT=00 CAN=C3 HELLO=1 OTH=0 N=<at least 40> COPY=1 GROW=1 S1=0001 S2=0001 CS=1 SRCH=1 BD=1 CD=1 BONLY=1 PAIR=1 OVF=1 PAGE=1 TRAP=1 COM=1 SHARE=1 DENY=1 READ=1 OTHR=1 PRIV=1 MISS=1 USEL=1 SRCA=1 SRCB=1 MAP16=16
```

`SPAWN=FF` is the refusal (`spawn_image` in `src/cpm/spawn.asm` returns `A = 0xFF` and writes nothing). `GROW=1` is `prove_grow`: a write past the old end shows the new record count before close, a second file does not make the next write erase the earlier records, and a hole reads back as zeros. `SHARE=1 DENY=1 READ=1 OTHR=1 PRIV=1 MISS=1` is the cross-bank share: bank A holds SHARE.TXT on the shared A:, bank B reads it and is refused a write, files OTHER.TXT on that A: and SHARE.TXT on its private C:, and bank A's search of its own C: misses, proving the per-bank maps differ. `USEL=1` is the refused select of bank B's unmounted P:. `SRCA=1 SRCB=1` are the host marker files the launch tool packed from the arbitrary host subdirectory. `MAP16=16` is the all-letters walk: bank A selects each drive 0 through 15 and makes, writes, closes, reopens, and reads back one file. `PAGE`, `TRAP`, and `COM` are the page-zero, trap-handler, and two-COM proofs. The checker's success line is `INC9_OK`. The banner's last number is the z88dk-ticks tail after `jp 0`. `MAX_CYCLES` in that image's host-io file is the host duration.

### consoles-bank-switch

The program banner contains a line `F=<n>` and a line that is exactly `PASS`. The ticks count is the last line. `F=` is at least 4 (`tests/consoles/bank-switch/check.sh`). The checker also requires:

```
EVT_AWAY=2 EVT_BACK=1 RELOG_BANK=83 MARK=5 STAGE=3 A_COUNT=32 B_COUNT>=8
```

`A_COUNT` equals `LAST_AS`. Bank 1's counter moves by at least 4 while the console is on bank 2. The bytes after the return snapshot contain at least `F=` `A` bytes. `RELOG_BANK=83` is bank 3 restarted (`0x80` plus 3). The one-writer sentence is present twice, and `image/policy.asm` names the Ctrl-^ lead-in. The checker's success line is `BANK_SWITCH_OK`.

### consoles-roam

The program banner contains a line `F=<n>` (`tests/consoles/roam/check.sh`). The guest report `PASS` goes to the console stream (`tx0.bin`), not the banner. The ticks count is the last line. `F=` is at least 4. The checker also requires:

```
EVTS=2,1,4,5 SHELL=1 STARTED=5 G_COUNT=32 A_COUNT=64 B_COUNT=16
```

`EVTS` is the roam sequence: away to bank 2, back to bank 1, drop to the shell bank 4, attach the started guest bank 5. `SHELL=1` is the shell prompt seen after the drop; `STARTED=5` is the bank `FN_START` returned. `G_COUNT=32` is the guest's full run after attach, and `PASS` in `tx0.bin` is its report. `A_COUNT` equals `LAST_AS` (64): the per-bank task output with the shell and guest report strings (`ROAM> `, `START 5`, `PASS`) excluded from the count. `B_COUNT=16` is the full bank-2 run, all delivered while attached: the model waits for the sixteenth `B` before roaming back. The checker's success line is `ROAM_OK`.

## Bench

The clock gate before a socket erase is `docs/bench/bench-inventory.md`. The smoke file and its socket steps are `docs/bench/first-burn.md`. Do not burn that file over the shell. The shell update is `flash` of `build/images/monitor/monitor.bin`. Host checks do not program a device.
