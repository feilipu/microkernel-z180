# Socket session

The seated image is `build/images/plan/socket.bin`. The shell command `flash` programs that image from offset `0x1000`. Sector 0 stays in the chip. Do not use an external programmer while the chip is seated. The send order is the Product flash section of `docs/architecture/monitor.md`. Send `flash` and a return while the window owns the port. When `Retype yes to program the chip.` appears, start the sender with `screen -X exec !!.`. When the log says `ready blocks=`, type `yes` at once. Do not use `lsx`. The seated steps are `docs/bench/board-test.md`.

The clock gate still applies before any socket erase. The oscillator can is 18.432 MHz. PHI is 36.864 MHz. The sheet is `docs/bench/bench-inventory.md`.

## Build

Build on the Ubuntu container. The tree there is `/data/microkernel-z180`. Enter it with `hc exec --on ubuntu`. The tools are `z88dk-z80asm`, `z88dk-ticks`, and `python3`. The CCP source is `/home/phillip/src/CPM-IDE`.

From the repository root:

```
make -C src/kernel plan
make monitor-check
make flash-check
```

`make -C src/kernel plan` writes `build/images/plan/socket.bin`. That file is 524288 bytes. `flash` sends the bytes from offset `0x1000`. Send `flash` and a return while the window owns the port. When `Retype yes to program the chip.` appears, start the sender with `screen -X exec !!.`. When the log says `ready blocks=`, type `yes` at once. The order is the Product flash section of `docs/architecture/monitor.md`. `make monitor-check` runs `tests/shell/monitor/check.sh`. `make flash-check` runs the standalone flash proof in `tests/shell/flash/check.sh`. The contracts are the Host check section of `docs/architecture/monitor.md`. `make check` does not program a device.

## What to pull

The repository. For a seated session the files are:

| File | Role |
| --- | --- |
| `docs/bench/bench-inventory.md` | GO / NO-GO before a socket erase. |
| `docs/architecture/monitor.md` | Product flash, the send order, and sector 0. |
| `docs/bench/board-test.md` | The seated test steps. |
| `docs/handoff/report.md` | What you send back. |
| `docs/handoff/cpm-tpa.md` | The CP/M TPA contract, and the code that still breaks it. |

If the bench sheet is **NO-GO**, do not erase a device. Fill `docs/handoff/report.md` with that and stop.

## Host proofs

`make check` is the host proof suite. It does not program a device. Run it when you have `z88dk-ticks` and you want the host line beside the silicon line. It is not required before `flash`. Success lines, in order: `PASS` (boot-loader), `PASS` (kernel-switch), `PASS` (kernel-interrupt), `PASS` (kernel-tick), `PASS` (io-console), `PASS` (io-personality), `MINIFAT_READ_OK`, `INC9_OK`, `BANK_SWITCH_OK`, `ROAM_OK`, `product DIR PASS` (the storage-product case prints more `PASS` lines before it), `lifecycle PASS`, and `PASS` (boot-rom). `make monitor-check` prints `PASS` and `make flash-check` prints `shell flash PASS`.

The packing machine's host run printed these cycle lines. They are emulator counts, not the board. Paste yours if you run the suite. A difference is a report. It is not a reason to edit the image by hand.

| Proof | Count |
| --- | --- |
| kernel-switch | `TICKS=2355568311` |
| kernel-interrupt | `TICKS=5975735` |
| kernel-tick | `TICKS=22118756641` |
| io-console | `TICKS=22180030` |
| io-personality | `TICKS=4637454` |
| storage-disk | `ticks=446760924` |
| storage-system | `ticks=31180` |

The boot-loader case passes `-no-cycles` (`tests/boot/loader/check.sh`).

## How to report back

Copy `docs/handoff/report.md`, fill every line, and return that file's text. Silicon results go in `docs/bench/board-test.md`. Tick counts are included only when you ran a host proof; paste the `TICKS=`, `ticks=`, or `CYCLES=` line and the success or failure line. A failure is a host line that is not the success line named above.
