# Z180 microkernel for CP/M 2.2

An interrupt-driven realtime nucleus for the Z8S180 that runs CP/M 2.2 programs: one dispatcher, banked memory, a single disk owner. The smoke image and the polled loader have run on the SC131. The shell is host-proven and packed, and it is not the image in U1 (`docs/architecture/monitor.md`).

Single-board Z180 machines (SC131, YAZ180) run one program per bank under ROM monitors or HBIOS today. CP/M 2.2 programs expect a whole machine each: their own page zero, their own TPA, BDOS at `CALL 5`. This kernel gives each program that whole machine — a private 60 KB bank with the same layout in every bank — while running one shared resident system underneath: one dispatcher, one disk server, serial consoles counted apart from memory banks. The model is MP/M II's (one resident OS, many banks, consoles ≠ banks) with a FreeRTOS-shaped switch and ready lists, fitted to a CPU with no memory protection and 4 KB of common memory. The full argument is `docs/design/microkernel-z180-design.md`; the adversarial review it survived is `docs/design/microkernel-z180-review.md`.

## What ships

- `rom/sc131.bin` — the 512 KB SC131 flash image. This is the burn.

  ```
  c6329f8b806eb7f105ab73a0062f78952a99c71286b5d3a222b5187fb90062c5
  ```

- `src/` — the machine that the ROM packs:
  - `src/boot/` — the flash smoke image and the flash-to-RAM bank loader.
  - `src/kernel/` — the nucleus (dispatcher, syscall entry, console and disk waiters) and the system image definition.
  - `src/cpm/` — the CP/M bank client: BDOS stub, page zero, tasks, spawn, size measure.
  - `src/disk/` — the disk server thread and the host RAM-disk backend.
- `src/monitor/` — the shell. A separate product with its own proof; it is not the socket image and it is not packed into `rom/sc131.bin`.

## How to verify

From the repository root:

```
make verify
```

That runs the ten host proofs in manifest order, rebuilds the ROM twice from clean inputs and compares both builds to `rom/sc131.bin` and the record block in `docs/rom/rom-layout.md`, then builds and proves the shell. The last line is `VERIFY PASS`.

The parts are also runnable separately: `make check` (the ten proofs), `make rom-check` (the ROM rebuild), `make monitor-check` (the shell). One case alone: `make check-<case>` (for example `make check-kernel-tick`); one image without its proof: `make image-<case>`. `make list` prints the case manifest in order. `make clean` removes `build/` and `rom/build/`.

Success lines, in order:

| Case | Tests | Line |
| --- | --- | --- |
| boot-smoke | `tests/boot/smoke` | `PASS` |
| boot-loader | `tests/boot/loader` | `PASS` |
| kernel-switch | `tests/kernel/switch` | `PASS` |
| kernel-interrupt | `tests/kernel/interrupt` | `PASS` |
| kernel-tick | `tests/kernel/tick` | `PASS` |
| io-console | `tests/io/console` | `PASS` |
| io-personality | `tests/io/personality` | `PASS` |
| storage-disk | `tests/storage/disk` | `MINIFAT_READ_OK` |
| storage-system | `tests/storage/system` | `INC9_OK` |
| consoles-bank-switch | `tests/consoles/bank-switch` | `BANK_SWITCH_OK` |

The shell proof (`tests/shell/monitor`) and the ROM proof (`tests/rom`) each end with `PASS`. What each line means, and the banner text each checker requires, is `tests/README.md`.

Build output stays inside the repository: images under `build/images/<case>/`, proof transcripts under `build/proofs/<case>/`, ROM rebuilds under `build/rom/`. `BUILD_ROOT` and `PROOF_ROOT` override those roots; both default under `build/`.

The build reads two reference trees by absolute path:

- `/home/phillip/src/z88dk` — CRT, preambles, drivers, assembler, `z88dk-ticks`. The link step documents its file list in `docs/architecture/reuse.md`; the gaps the image works around are `docs/upstream/z88dk-additions.md`.
- `/home/phillip/src/CPM-IDE` — the CP/M 2.2 BDOS this kernel presents, and the mini-FAT behavior oracle. The BDOS contract is its `docs/bdos.md`.

Those trees carry their own licences; only the files in this repository are MIT (`LICENSE`).

## How to build the burn

```
make rom
sha256sum rom/sc131.bin
```

`make rom` packs `rom/sc131.bin` from the `src/` images without running proofs. The digest must be the one under “What ships”. The ROM layout, offsets, and rebuild procedure are `docs/rom/rom-layout.md`.

## The tree

```
src/        the shipped machine: boot, kernel, cpm, disk, monitor
tests/      host proofs by what they exercise, plus the case manifest
tools/      shared build tooling: image stitching, linking, bank layout
rom/        ROM packaging and the committed burn
docs/       architecture, design, bench, rom, upstream, handoff
build/      generated images and proof transcripts (gitignored)
```

`src/kernel/system.asm` is the system image definition (reset stub, install, threads, proof entry). The ten earlier complete images stay as frozen proof fixtures under `tests/<type>/<case>/image/` — they are the regression evidence for the mechanisms the shipped machine carries, not product code. `tests/consoles/bank-switch/` is the proven forward image (console attach, per-bank drive map, one-bank relog); it graduates to `src/` only when it is packed.

## Hardware required

- **Prototype: SC131** (Small Computer Central). Socketed DIL flash programmed out of circuit, 512 KB flash + 512 KB SRAM, SD card on the clocked serial port, two ASCI serial ports at 115200 8N2. Seven CP/M banks plus the system bank. The build targets the doubled 36.864 MHz clock with one memory wait — but only on a 33 MHz-rated part; read the CPU marking first (`docs/bench/bench-inventory.md`).
- **Later board: YAZ180** — 12 application banks, PPIDE disk instead of SD, plus APU and I2C servers waiting behind the two-console milestone. Not required before then.
- **Bench:** serial console, SD card, chip puller, and the patience to read three part markings. Nothing in this tree burns hardware by itself; the first burn is `docs/bench/first-burn.md`.

Still outside the host proofs: the SD block transfer and the `diskio_sd.c` glue (the card-ready wait is host-proven), an illegal-opcode TRAP and the NMI pin (the handlers run when the proof calls them), and a 20 MHz image with the doubler left off.

## Where the rationale lives

- `docs/README.md` — the documentation index.
- `docs/architecture/` — how the current machine works: procedure, section map, critical sections, reuse map, consoles and disks, the shell.
- `docs/design/` — why it is shaped this way: the design and the adjudicated review, plus the history appendix.
- `docs/bench/` — operator and bench: inventory, first burn, burner instructions.
- `docs/rom/` — the ROM record block and rebuild procedure.
- `docs/upstream/` — the z88dk gaps filed upstream.
- `docs/handoff/` — the burner-machine handoff, unchanged.

## Migration note

This tree was reorganised from ten per-increment component directories into the finished-product layout above. The layer images are now frozen regression fixtures under `tests/`; the shipped machine is `src/`. The old directory names and the increment history are kept in `docs/design/history.md`, not in the front door.
