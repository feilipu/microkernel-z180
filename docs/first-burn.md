# First burn — startup smoke image

Burn this only after `docs/bench-inventory.md` says **GO** and the oscillator can says 18.432 MHz. The image writes the doubler (`startup/smoke.asm:62–67`). A 20 MHz part does not get that image (`microkernel-z180-design.md:375`).

The image is a custom startup. It writes `CBAR = 0xF0` once and leaves `BBR` at `0x00` so execution stays in flash (`startup/smoke.asm:1–9`, `startup/smoke.asm:69–73`). The stock `+scz180` block is not in the binary (`startup/host/check.sh:106–110`).

## Build the image

From the repository root, with `z88dk-z80asm` on `PATH`:

```
make -C startup
```

That writes `startup/build/smoke.bin` (`startup/Makefile:30–37`). The origin is 0 (`startup/smoke.asm:44`). The image is 65536 bytes because the vector table is padded through `0xFFFF` (`startup/smoke.asm:518–530`).

`make -C startup check` is the host proof of that same file (`startup/Makefile:39–40`). It does not talk to a programmer. Run it before you erase anything. Its last line is `PASS` (`startup/host/check.sh:154`).

## Known-good image

The flash is a socketed DIL `SST39SF040`. A session image is pulled, programmed out of circuit, and put back. A second device, or a file copy of the last good image, stays on the bench so a bad burn is a socket change. The stock image is RomWBW (`microkernel-z180-design.md:366–367`, `microkernel-z180-design.md:567`).

Do this with the board powered off.

1. If you have two `SST39SF040` devices, leave the one that already boots RomWBW in a labeled bag. Program the other one. That bag is the rollback.
2. If you have one device, read all 512 KB out to a file named `known-good-romwbw.bin` before you erase it. Keep that file. The chip you are about to erase is the only rollback until the read succeeds.
3. Program a 524288-byte image whose first 64 KB is `startup/build/smoke.bin`. `rc-burn` rejects a `.bin` that is not the device size, and a write erases the whole device. A 64 KB file is not a burn image. The part name and the ID check are `docs/burner-instructions.md`. The shell image is a different file (`docs/monitor.md`).
4. Seat that device in U1, pin 1 to pin 1 of the socket. The known-good RomWBW device stays out of the socket.
5. A failed burn, a silent port, or a garbage banner you do not want to chase: power off, and put the known-good device back in U1. If the known-good copy is a file, program that file back onto a device and seat that device. Recovery is the swap (`microkernel-z180-design.md:366–367`).

The design does not name a programmer model. Use the programmer you already use for an `SST39SF040`, as a raw binary at offset 0.

## What the terminal shows

Port A, the ASCI0 FTDI connector. 115200 baud, 8 data bits, no parity, 2 stop bits (`microkernel-z180-design.md:379`). The bit clock is `36864000 / 10 / 2 / 16` with `CNTLB` set to divide by 2 (`startup/z180.inc:53–54`, `startup/smoke.asm:113–114`). The frame is 11 bit times, 3520 T-states at 36.864 MHz. Set the terminal to 115200 8N2 before power on.

Lines end in LF (`0x0A`). The image does not send CR (`startup/smoke.asm:280–281`, `startup/smoke.asm:298–299`).

Power on. Two lines, then the CPU disables interrupts and halts (`startup/smoke.asm:210–212`, `startup/smoke.asm:452–454`). A quiet terminal after those two lines is the halt, which is the end of the image.

The fixed text is:

```
CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 HZ=256 FREE=3911 LED=1 ITER=00030547
OVRN=0 RX=64 SUM=2016
```

`ITER=00030547` is the loop count from a `z88dk-ticks` run whose pass length is the emulator constant `LOOP_T = 93`. That constant is the host model's T-state count for one pass of `meas_loop`. It is not a silicon measurement. The host checker requires `HZ=256`, `FREE=3911`, `LED=1`, and `OVRN=0 RX=64 SUM=2016`. It does not pin `ITER`. On the board, `HZ` is computed from the measured loops and from `LOOP_T`, so a correct 36.864 MHz clock can still print a number other than 256 once memory waits change the loop. Treat `HZ` as a host diagnostic. The silicon pass for this image is a readable banner, `CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0`, `FREE=3911`, `LED=1`, `OVRN=0`, and `RX` at or above 64. `ITER` is the raw count to write down. `FREE` is 3911 for this source: `0xFFDE - 128 - 0xF017`.

`LED=1` is one toggle of port `0x0E` bit 2 before the banner (`startup/z180.inc:59–60`, `startup/smoke.asm:396–401`). The toggle happens every 128 ticks while the timer interrupt is still enabled, which is 0.5 s at 256 Hz. This image halts after the flood line, so the LED changes once and then holds.

A line that is only `MATH` is the divider self-check (`100 / 3` must be 33). That path prints `MATH` and stops before the banner (`startup/smoke.asm:214–233`). That is a software failure of this image, not a wait-state miss.

## Garbage banner

The terminal is already at 115200 8N2, and the two lines above are not readable: the bytes are noise, or the line is not `CBAR=F0 ...`. The design's meaning is a mis-fetch from the 70 ns flash at the doubled clock with one memory wait. The next image keeps the doubler and uses two memory waits. It does not drop back to 18.432 MHz (`microkernel-z180-design.md:375`, `microkernel-z180-design.md:594`, `microkernel-z180-design.md:562`).

The shipped wait value is one memory wait and three I/O waits: `DCNTL_SMOKE = DCNTL_MWI0 | DCNTL_IWI1`, which is `0x40 | 0x20 = 0x60` (`startup/z180.inc:43–51`). The z88dk SC131 preamble writes that same pair and comments it as 1 memory wait and 3 I/O waits (`crt_preamble.asm` in the z88dk tree, the `DCNTL_MWI0|DCNTL_IWI1` write). The other memory-wait bit in that header is `DCNTL_MWI1 = 0x80`. Two memory waits, with the three I/O waits kept, is `DCNTL_MWI1 | DCNTL_IWI1` = `0xA0`.

## Fallback rebuild

This edit is for the socket. It is not a commit, and it is not the image `make check` accepts. The host proof requires the log line `DCNTL=60` (`startup/host/check.sh:128`).

1. Power off. Put the known-good device back if the board is your only way to reach a terminal you still trust. You are about to assemble on the host, not on the board.
2. In `startup/z180.inc`, add the bit the local header does not define, and point the smoke value at two waits:

```
defc DCNTL_MWI1         = 0x80
defc DCNTL_SMOKE        = DCNTL_MWI1 | DCNTL_IWI1
```

   `0x80` is `DCNTL_MWI1` from the z88dk SC131 header. `DCNTL_IWI1` stays `0x20` (`startup/z180.inc:44`). Leave the comment trail honest: this value is two memory waits and three I/O waits.

3. Leave the doubler writes in place. `startup/smoke.asm:64–67` still stores `CMR_X2` and `CCR_XTAL_X2`. Do not clear those registers.
4. Rebuild the binary only:

```
make -C startup all
```

   Use `all`, not `check`. `check` fails on purpose while `DCNTL` is `0xA0`, because it still expects `60`.

5. Program the new `startup/build/smoke.bin` onto a device that is not your known-good RomWBW, same offset 0 as the first burn. Seat it, power on, same 115200 8N2 terminal.
6. The banner you want is the same two lines as above, with `BBR=00` and a readable `ITER`. The doubler stayed on, so the baud does not move. `HZ` may move, because `LOOP_T` was counted without this extra wait. What changed is the memory-wait bit. Write down `ITER` and `HZ`. Do not fail the burn only because `HZ` is not 256.
7. Restore `startup/z180.inc` to the shipped one-wait value before you run `make check` again:

```
defc DCNTL_SMOKE        = DCNTL_MWI0 | DCNTL_IWI1
```

   (`startup/z180.inc:50–51`). The host line is one memory wait (`microkernel-z180-design.md:200`). The two-wait binary is the part in the socket when the first image mis-fetched.

If the two-wait image is also garbage, stop. Put the known-good device back. The next question is the bench sheet (part marking, oscillator, port A wiring), not a third wait value and not a return to 18.432 MHz (`microkernel-z180-design.md:675`).
