# Increment 0 — bench inventory

The operating image is the shell in `docs/architecture/monitor.md`. This sheet is the clock gate before a socket erase. It is not a description of the shell.

No code. Fill this sheet at the SC131 before anyone burns a chip (`docs/design/microkernel-z180-design.md:584–586`). Five minutes, power off for the chip readings, one cable in your hand.

The board the design names is the SC131 (`docs/design/microkernel-z180-design.md:3`, `docs/design/microkernel-z180-design.md:693`). On that board the parts are:

- U4, the 68-pin PLCC: a Z8S180. The kit list is `Z8S18020VSC`, `Z8S18020VSG`, `Z8S18033VSC`, or `Z8S18033VSG` (SC131 product page, linked from `docs/design/microkernel-z180-design.md:693`).
- U1, the 32-pin DIL flash: `SST39SF040` (`docs/design/microkernel-z180-design.md:366`).
- X1, the oscillator can: 18.432 MHz (`docs/design/microkernel-z180-design.md:348`).

## Clock go / no-go

Read the CPU line first. The clock is a prerequisite (`docs/architecture/targets.md`). The smoke image turns the doubler on (`src/boot/smoke.asm`, the `CMR_X2` and `CCR_XTAL_X2` writes). PHI is 36.864 MHz. Go only on a confirmed 33 MHz or faster part. Unknown or 20 is NO-GO.

1. Power off. Lift the PLCC only if the marking is hidden; otherwise read it in the socket. The speed grade is the number after `Z8S180` on the top line.
2. If that number is **20** (`Z8S18020VSC` or `Z8S18020VSG`): write **NO-GO**. Stop. Do not burn `build/images/boot-smoke/smoke.bin`. A 20 MHz part is not a target. Every image writes the doubler. Use RomWBW for that part.
3. If that number is **33** (`Z8S18033VSC` or `Z8S18033VSG`): write **GO**. 36.864 MHz is above the 33 MHz catalogue rating, and the design keeps that target.
4. If you cannot read a 20 or a 33: write **NO-GO**. An unread grade is not a confirmed 33 MHz part.

The oscillator is a separate reading. The image's baud and PRT reload assume 18.432 MHz (`src/boot/z180.inc:75–78`, `docs/design/microkernel-z180-design.md:348`). If the can does not say 18.432, write the number you see and do not burn this image. The terminal on port A matches the image: 115200 baud, 8 data bits, no parity, 2 stop bits. The bit clock is `36864000 / 10 / 2 / 16` (`src/boot/z180.inc:76`).

## Cable: `/RTS0` on port A

`/RTS0` is ASCI0, the console. `CNTLA0` bit 4 at 0 drives the pin low, and at 1 drives it high (`docs/design/microkernel-z180-design.md:202`). Increment 0 records whether the console connector wires that pin: yes or no (`docs/design/microkernel-z180-design.md:379`, `docs/design/microkernel-z180-design.md:586`).

Port A is the 6-pin FTDI header the SC131 page (linked from `docs/design/microkernel-z180-design.md:693`) lists as:

| Pin | Function |
| --- | --- |
| 1 | Ground |
| 2 | Request To Send, output from the Z180 (`/RTS0`) |
| 3 | 5 V |
| 4 | Receive data, into the Z180 |
| 5 | Transmit data, out of the Z180 |
| 6 | Clear To Send, into the Z180 |

Check the cable that is plugged into **port A**, not port B. Port B (ASCI1) has no RTS pin (`docs/design/microkernel-z180-design.md:379`).

- Follow pin 2 of the port A header into the adapter.
- If a wire is seated on pin 2 and lands on the adapter's RTS pin, the answer is **yes**.
- If pin 2 is empty, or the adapter plug has no RTS conductor, the answer is **no**.

Either answer is a completed inventory. The smoke image still prints its banner with the answer "no". Later floods use the answer (`docs/design/microkernel-z180-design.md:511`).

## Card

Record the card that is in the socket, or write **empty**. Increment 0 asks which card is on the bench (`docs/design/microkernel-z180-design.md:586`). The startup image does not talk to it. The SD chip select is port `0x0C` when a later image does (`docs/design/microkernel-z180-design.md:380`).

Read the label on the card: brand, and the capacity printed on it. If the card is unmarked, write "unmarked, in the socket".

## Fill-in

Write the answers in the right-hand column. Leave a cell blank only when you have not looked yet.

| Item | Where you look | Answer |
| --- | --- | --- |
| CPU top line | U4, 68-pin PLCC | |
| CPU speed grade | the 20 or 33 in that line | |
| Flash top line | U1, 32-pin DIL, including the speed suffix (`-70` is 70 ns; the usual part is 70 ns, `docs/design/microkernel-z180-design.md:375`) | |
| Oscillator | X1 can, the MHz printed on it | |
| `/RTS0` wired on port A | port A header pin 2 through the cable | yes / no |
| Card | label in the SD socket, or "empty" | |
| Clock | rule above | GO / NO-GO |

GO plus an 18.432 MHz can is the permission to follow `docs/bench/first-burn.md`. NO-GO ends the session with this sheet filled in.
