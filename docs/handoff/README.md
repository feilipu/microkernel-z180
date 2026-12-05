# Burner-machine handoff

You are on the machine with the ROM programmer and the SC131. The image to burn is already in the repository. Build it again only to prove the file, or to make the two-wait fallback. The layout is `docs/rom/rom-layout.md`. The socket steps are `docs/bench/burner-instructions.md`. The first-power banner is `docs/bench/first-burn.md`. The bench gate is `docs/bench/bench-inventory.md`: clock **GO**, oscillator 18.432 MHz, PHI 36.864 MHz, before any erase. The image always writes the doubler.

## What to pull

The repository, at a commit that contains `rom/sc131.bin`. The files you use are:

| File | Role |
| --- | --- |
| `rom/sc131.bin` | 524288-byte smoke image. It halts. Do not burn it over the shell. |
| `docs/rom/rom-layout.md` | Offsets, checksums, SHA-256. |
| `docs/bench/burner-instructions.md` | Programmer profile and socket steps. |
| `docs/bench/first-burn.md` | Banner and the two-wait edit. |
| `docs/bench/bench-inventory.md` | GO / NO-GO before the burn. |
| `docs/handoff/report.md` | What you send back. |

If the bench sheet is **NO-GO**, do not erase a device. Fill `docs/handoff/report.md` with that and stop.

## What to build or download

Prefer the committed `rom/sc131.bin`. Check it before you erase:

```
sha256sum rom/sc131.bin
```

The digest must be:

```
d3a63d69fec458e647b80e07d32fc86c74cff930eca02fb61589a5b8b51c99e5
```

A mismatch means you do not have the committed image. Do not burn the file you have.

To rebuild and prove the same bytes, the machine needs `z88dk-z80asm`, `python3`, `/home/phillip/src/z88dk`, and `/home/phillip/src/CPM-IDE` (`README.md`). From the repository root:

```
make rom
make rom-check
```

`make rom-check` assembles the smoke image, the loader, and the system image twice, from clean build directories, and compares both ROM files to `rom/sc131.bin` and to the record block in `docs/rom/rom-layout.md`. The last line is `PASS`. Three `sha256sum` lines follow, and all three digests are the digest above.

If those two source trees are not on this machine, skip the rebuild. Burn the committed file whose digest matched. Say in the report that you did not rebuild.

`make check` is the host proof suite. It does not program a device. Run it when you have `z88dk-ticks` and you want the host line beside the silicon line. It is not required before the burn. Success lines, in order: `PASS` (boot-smoke), `PASS` (boot-loader), `PASS` (kernel-switch), `PASS` (kernel-interrupt), `PASS` (kernel-tick), `PASS` (io-console), `PASS` (io-personality), `MINIFAT_READ_OK`, `INC9_OK`, `BANK_SWITCH_OK`.

The packing machine's host run printed these cycle lines. They are emulator counts, not the board. Paste yours if you run the suite. A difference is a report. It is not a reason to edit the ROM by hand.

| Proof | Count |
| --- | --- |
| boot-loader | `CYCLES=930125` |
| kernel-switch | `TICKS=2355568311` |
| kernel-interrupt | `TICKS=5975735` |
| kernel-tick | `TICKS=22118756641` |
| io-console | `TICKS=22180030` |
| io-personality | `TICKS=4637454` |
| storage-disk | `ticks=446760924` |
| storage-system | `ticks=31180` |

The boot-smoke case passes `-no-cycles` (`tests/boot/smoke/check.sh`). It has no cycle line. Its host banner ends `ITER=00030547`. The board prints its own `ITER`.

## Exact burn commands

Power the board off. The minipro 0.7.4 name is `SST39SF040`, not `SST39SF040@DIP32`. Details and the one-device rollback read are `docs/bench/burner-instructions.md`. The device in U1 is the shell. `rom/sc131.bin` is the smoke image. Do not burn the smoke image over the shell unless that was the request. The shell file and the `flash` command are `docs/architecture/monitor.md`.

```
sha256sum rom/sc131.bin
minipro -L SST39SF040
minipro -p SST39SF040 -D
minipro -p SST39SF040 -w rom/sc131.bin
minipro -p SST39SF040 -m rom/sc131.bin
```

Expected results:

- `sha256sum` prints `d3a63d69fec458e647b80e07d32fc86c74cff930eca02fb61589a5b8b51c99e5`.
- `minipro -L` lists `SST39SF040` with package DIP32.
- `-D` shows manufacturer `0xBF` and device `0xB7` (`0xBFB7`). `0xFFFF` is an empty socket. Overcurrent protection is a chip in backwards. Stop.
- `-w` and `-m` exit 0. The verify line is a success, not `Verification failed`.
- Optional read-back: `minipro -p SST39SF040 -r readback.bin` then `cmp rom/sc131.bin readback.bin` prints nothing.

Seat that device in U1, pin 1 to pin 1. Known-good RomWBW stays out of the socket. Port A, 115200 8N2. Power on.

Expected terminal, then halt. The host example is:

```
CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 HZ=256 FREE=3911 LED=1 ITER=00030547
OVRN=0 RX=64 SUM=2016
```

The board prints its own `ITER`. `HZ` on the board is a host diagnostic. The silicon pass is a readable banner, `CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0`, `FREE=3911`, `LED=1`, `OVRN=0`, and `RX` at or above 64 (`docs/bench/first-burn.md:44–48`). Write down `ITER` and `HZ`. The loader does not print its `COPY SYS=...` line on this power-up. Offset 0 is the smoke image.

## Fallback

Verify failed, or the chip ID is not `0xBF` / `0xB7`: do not power the board with that device. Reseat once in the programmer and verify again. A second failure: known-good device back in U1, or program `known-good-romwbw.bin` and seat that. Report the address minipro printed.

Verify succeeded and the banner is noise, or it is not the `CBAR=F0` line: the doubler stays. Follow `docs/bench/burner-instructions.md` section "Two-wait fallback" and `docs/bench/first-burn.md:60–91`.

```
make rom
sha256sum rom/sc131.bin
minipro -p SST39SF040 -w rom/sc131.bin
minipro -p SST39SF040 -m rom/sc131.bin
```

The new digest will not match the committed one-wait digest. Record it. `make rom-check` fails against the committed file while `DCNTL_SMOKE` is `0xA0`. That failure is expected. Compare the read-back to the file you just built. The banner you want is a readable `CBAR=F0` line with `BBR=00`, `FREE=3911`, `LED=1`, `OVRN=0`, and `RX` at or above 64. The baud does not move. `HZ` may move. Do not fail the burn only because `HZ` is not 256 (`docs/bench/first-burn.md:84`).

Restore `src/boot/z180.inc` before the next `make check`. If the two-wait banner is also garbage, stop. Known-good device back in U1. No third wait. No return to 18.432 MHz.

## How to report back

Copy `docs/handoff/report.md`, fill every line, and return that file's text. Banner lines are copied from the terminal, not retyped from this page. `ITER` is the board's value. Tick counts are included only when you ran a host proof; paste the `TICKS=`, `ticks=`, or `CYCLES=` line and the success or failure line. A failure is the programmer address, the chip ID, a `MATH` line, a missing banner, or a host line that is not the success line named above.
