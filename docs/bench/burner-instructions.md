# Burning the SC131 ROM

This file is the procedure for `rom/sc131.bin`. Reset of that file is the smoke image. It is not the shell. The shell is the image in U1. `flash` programs it. Both are `docs/architecture/monitor.md`.

Program a 524288-byte image onto a socketed DIL `SST39SF040`. Device address 0 is byte 0 of the file. The part is 512K x 8, physical `0x00000`–`0x7FFFF` (`docs/design/microkernel-z180-design.md:377`). Offsets inside `rom/sc131.bin` are `docs/rom/rom-layout.md`.

minipro 0.7.4 names this DIP32 part `SST39SF040`. `SST39SF040@DIP32` is not in that database. `rc-burn` with no `-p` selects `SST27SF256@DIP28` and will not program this flash. `rc-burn` passes `-y`, so a wrong ID does not stop an erase. Read the ID before any write.

The wrapper in this tree is `tools/rc-burn`. It matches the CPM-IDE script `.agents/scripts/rc-burn`.

Do this with the board powered off. The programmer session is out of circuit. The design does not name a programmer model (`docs/bench/first-burn.md:31`). The command line below is minipro, which drives a TL866A, TL866CS, TL866II+, or T48. If `minipro` is not installed, stop and report that. Do not invent a second command.

## Device profile

The part is 5 V flash. Do not select a 12 V EPROM profile.

| Field | Value |
| --- | --- |
| Device | `SST39SF040` |
| Package | DIP32, the 32-pin DIL in U1 |
| minipro name | `SST39SF040` |
| File | `rom/sc131.bin` |
| File format | raw binary |
| Device start | `0` |
| Buffer start | `0` |
| Size | `524288` |
| JEDEC ID | manufacturer `0xBF`, device `0xB7` |

Confirm the name before the first write:

```
minipro -L SST39SF040
```

The list must include the bare name `SST39SF040` with package DIP32. A PLCC or TSOP line is a different package. Do not use it for this DIL part. Do not add `@DIP32` to the name.

## Socket handling

The rollback is a second device, or a file read of the only device. The stock image is RomWBW (`docs/bench/first-burn.md:21–29`).

1. Power the board off and leave it off until the last step of this file.
2. If you have two `SST39SF040` devices, leave the one that already boots RomWBW in a labeled bag. Program the other one.
3. If you have one device, read it before you erase it:

```
minipro -p SST39SF040 -r known-good-romwbw.bin
```

   The file must be 524288 bytes. Keep it. That read is the only rollback until it exists.
4. Seat the 32-pin DIP in the 40-pin ZIF, notch toward the lever, 32 pins farthest from the lever. The 8 positions nearest the lever stay empty. A chip in backwards trips overcurrent protection. Power the programmer down and reseat it. Do not retry that seating. An empty socket reads chip ID `0xFFFF`.

## Identify, write, verify

```
minipro -p SST39SF040 -D
minipro -p SST39SF040 -w rom/sc131.bin
minipro -p SST39SF040 -m rom/sc131.bin
```

`-D` reads the chip ID. Both ID bytes must be `0xBF` and `0xB7`. minipro prints that pair as one word. `0xBFB7` is this part. `0xFFFF` is an empty socket or a pin that is not making contact. Overcurrent protection is a chip in backwards. Stop. Do not write. A file that is not 524288 bytes is not a burn image. A write erases the whole device, so a 64 KB file is not a way to leave the rest of the chip untouched.

`-w` erases the whole device, programs from address 0, and checks the device. `-m` is a separate verify of the whole file. Both must finish without an error. The file is 524288 bytes. Erase does not keep a tail that was already on the chip.

On the host, before you erase anything, the file you are about to write must be the committed image:

```
sha256sum rom/sc131.bin
```

The digest is `d3a63d69fec458e647b80e07d32fc86c74cff930eca02fb61589a5b8b51c99e5` (`docs/rom/rom-layout.md`). A different digest is a different file. Do not burn it under this procedure unless you are on the two-wait fallback below and you just built that file yourself.

## What a bad burn looks like

A verify failure is a burn failure. minipro exits non-zero and names an address, of the form `Verification failed at address 0x....`. The device is not the file. Leave the board off. Reseat the chip in the programmer once, pin 1 to pin 1, and run `-m` again. A second failure means that device stays out of U1. Put the known-good device back, or program `known-good-romwbw.bin` onto a device and seat that one (`docs/bench/first-burn.md:29`).

A verify that says OK, followed by a read-back that differs from the file, is the same failure. Check it this way if you want the bytes rather than the programmer's summary:

```
minipro -p SST39SF040 -r readback.bin
cmp rom/sc131.bin readback.bin
```

`cmp` is silent when the files match. A line from `cmp` is the first address that did not program.

A good verify and a garbage serial banner are not a bad burn. The bytes matched the file. The banner path is the next section, and the recovery for a garbage banner is the two-wait image, not a second copy of this same file.

## First power

Seat the device you just verified in U1, pin 1 to pin 1 of the socket. The known-good RomWBW device stays out of the socket.

Port A, the ASCI0 FTDI connector. 115200 baud, 8 data bits, no parity, 2 stop bits (`docs/bench/first-burn.md:35`). Lines end in LF. The image does not send CR. Set the terminal to 115200 8N2 before power on.

Power on. The image at offset 0 is the smoke image. The loader at `0x10000` does not run. Two lines, then the CPU halts. A quiet terminal after those two lines is the halt (`docs/bench/first-burn.md:39–46`).

The host example is:

```
CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0 HZ=256 FREE=3911 LED=1 ITER=00030547
OVRN=0 RX=64 SUM=2016
```

`ITER=00030547` is the host loop count. The board prints its own eight hex digits. The host checker requires `HZ=256` and `RX=64`. On the board, `HZ` is a host diagnostic (`docs/bench/first-burn.md:48`). The silicon pass is a readable banner, `CBAR=F0 CBR=F0 BBR=00 I=FF IL=E0`, `FREE=3911`, `LED=1`, `OVRN=0`, and `RX` at or above 64. Write down `ITER` and `HZ`.

A line that is only `MATH` is the divider self-check. That is a software failure of this image. Power off and put the known-good device back (`docs/bench/first-burn.md:52`).

`LED=1` is one toggle of port `0x0E` bit 2. The LED then holds (`docs/bench/first-burn.md:50`).

## Two-wait fallback

Use this only when verify succeeded and the terminal, already at 115200 8N2, does not show the two lines above. The meaning is a mis-fetch from the 70 ns flash. The doubler stays on (`docs/bench/first-burn.md:56–59`).

1. Power off. Put the known-good device back in U1 if that is how you reach a terminal you trust.
2. Edit `src/boot/z180.inc` as `docs/bench/first-burn.md:64–72` shows: `DCNTL_SMOKE` becomes `DCNTL_MWI1 | DCNTL_IWI1` (`0xA0`). Leave the doubler writes in `src/boot/smoke.asm` in place.
3. Rebuild the whole ROM. Do not paste bytes into `rom/sc131.bin`.

```
make rom
```

   This edit changes the reset region and the loader region. Both include `src/boot/z180.inc` (`docs/rom/rom-layout.md`). The system-image region does not include that file. `make rom` still rebuilds every region from the current sources, so the file stays one pack.
4. `sha256sum rom/sc131.bin` will not match the digest above. That is this rebuild. Record the new digest.
5. `make rom-check` fails on purpose against the committed one-wait file. Do not use that failure as a signal to restore the one-wait value before you burn. Compare the programmer read-back to this local `rom/sc131.bin`.
6. Program that file with the same `-w` and `-m` commands, onto a device that is not the known-good RomWBW. Seat it. Power on. The banner you want is a readable `CBAR=F0` line with `BBR=00`, `FREE=3911`, `LED=1`, `OVRN=0`, and `RX` at or above 64. The doubler stayed on, so the baud does not move. `HZ` may move, because `LOOP_T` was counted without this extra wait. Do not fail the burn only because `HZ` is not 256 (`docs/bench/first-burn.md:84`).
7. Restore `src/boot/z180.inc` to `DCNTL_SMOKE = DCNTL_MWI0 | DCNTL_IWI1` before the next `make check` (`docs/bench/first-burn.md:85–91`).

If the two-wait image is also garbage, stop. Put the known-good device back. Do not try a third wait value, and do not drop the clock to 18.432 MHz (`docs/bench/first-burn.md:93`).
