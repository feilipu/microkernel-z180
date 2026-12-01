# Increment 0 — bench inventory

No code. Fill this sheet at the SC131 before anyone burns a chip (`microkernel-z180-design.md:584–586`). Five minutes, power off for the chip readings, one cable in your hand.

The board the design names is the SC131 (`microkernel-z180-design.md:3`, `microkernel-z180-design.md:693`). On that board the parts are:

- U4, the 68-pin PLCC: a Z8S180. The kit list is `Z8S18020VSC`, `Z8S18020VSG`, `Z8S18033VSC`, or `Z8S18033VSG` (SC131 product page, linked from `microkernel-z180-design.md:693`).
- U1, the 32-pin DIL flash: `SST39SF040` (`microkernel-z180-design.md:366`).
- X1, the oscillator can: 18.432 MHz (`microkernel-z180-design.md:348`).

## Clock go / no-go

Read the CPU line first. The smoke image turns the doubler on (`startup/smoke.asm:62–67`). The doubled clock is a go only when the fitted CPU is not a 20 MHz part (`microkernel-z180-design.md:586`, `microkernel-z180-design.md:200`).

1. Power off. Lift the PLCC only if the marking is hidden; otherwise read it in the socket. The speed grade is the number after `Z8S180` on the top line.
2. If that number is **20** (`Z8S18020VSC` or `Z8S18020VSG`): write **NO-GO**. Stop. Do not burn `startup/build/smoke.bin`. A 20 MHz part stays at the crystal (`microkernel-z180-design.md:375`, `microkernel-z180-design.md:562`). This tree has no image with the doubler left off.
3. If that number is **33** (`Z8S18033VSC` or `Z8S18033VSG`): write **GO**. 36.864 MHz is above the 33 MHz catalogue rating, and the design keeps that target (`microkernel-z180-design.md:200`, `microkernel-z180-design.md:362`).
4. If you cannot read a 20 or a 33: write **NO-GO**. The rule is "go only if the CPU is not a 20 MHz part", and an unread grade does not show that (`microkernel-z180-design.md:586`).

The oscillator is a separate reading. The image's baud and PRT reload assume 18.432 MHz (`startup/z180.inc:53–56`, `microkernel-z180-design.md:348`). If the can does not say 18.432, write the number you see and do not burn this image.

## Cable: `/RTS0` on port A

`/RTS0` is ASCI0, the console. `CNTLA0` bit 4 at 0 drives the pin low, and at 1 drives it high (`microkernel-z180-design.md:202`). Increment 0 records whether the console connector wires that pin: yes or no (`microkernel-z180-design.md:379`, `microkernel-z180-design.md:586`).

Port A is the 6-pin FTDI header the SC131 page (linked from `microkernel-z180-design.md:693`) lists as:

| Pin | Function |
| --- | --- |
| 1 | Ground |
| 2 | Request To Send, output from the Z180 (`/RTS0`) |
| 3 | 5 V |
| 4 | Receive data, into the Z180 |
| 5 | Transmit data, out of the Z180 |
| 6 | Clear To Send, into the Z180 |

Check the cable that is plugged into **port A**, not port B. Port B (ASCI1) has no RTS pin (`microkernel-z180-design.md:379`).

- Follow pin 2 of the port A header into the adapter.
- If a wire is seated on pin 2 and lands on the adapter's RTS pin, the answer is **yes**.
- If pin 2 is empty, or the adapter plug has no RTS conductor, the answer is **no**.

Either answer is a completed inventory. The smoke image still prints its banner with the answer "no". Later floods use the answer (`microkernel-z180-design.md:511`).

## Card

Record the card that is in the socket, or write **empty**. Increment 0 asks which card is on the bench (`microkernel-z180-design.md:586`). The startup image does not talk to it. The SD chip select is port `0x0C` when a later image does (`microkernel-z180-design.md:380`).

Read the label on the card: brand, and the capacity printed on it. If the card is unmarked, write "unmarked, in the socket".

## Fill-in

Write the answers in the right-hand column. Leave a cell blank only when you have not looked yet.

| Item | Where you look | Answer |
| --- | --- | --- |
| CPU top line | U4, 68-pin PLCC | |
| CPU speed grade | the 20 or 33 in that line | |
| Flash top line | U1, 32-pin DIL, including the speed suffix (`-70` is 70 ns; the usual part is 70 ns, `microkernel-z180-design.md:375`) | |
| Oscillator | X1 can, the MHz printed on it | |
| `/RTS0` wired on port A | port A header pin 2 through the cable | yes / no |
| Card | label in the SD socket, or "empty" | |
| Clock | rule above | GO / NO-GO |

GO plus an 18.432 MHz can is the permission to follow `docs/first-burn.md`. NO-GO ends the session with this sheet filled in.
