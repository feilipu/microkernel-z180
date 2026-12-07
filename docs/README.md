# Documentation index

The product is one preemptive kernel. The monitor is a task at priority 3. Boot starts with the monitor ready. Client banks are further tasks. Start with `../AGENTS.md` and `design/microkernel-z180-design.md`.

The wiki holds the same shell pages, with an index and links back to these documents: https://github.com/feilipu/microkernel-z180/wiki

## Shell — the operating image

- `architecture/monitor.md` — commands, banks, disk calls, in-situ `flash`, and the host-check contract.
- `architecture/targets.md` — the Workshop boards, the 36.864 MHz clock, and the disk split.
- `architecture/sections.md` — how `SECTION` and `ORG` place an image. The shell table is in the shell document.
- `diagrams/` — the SVG files. Each architecture page shows the diagram next to the text it supports.

## Kernel

These pages describe the preemptive kernel and the host proofs under `tests/`. The product shell client uses `BBR` `0x80`. CP/M clients use `BBR` `0x90` through `0xF0`. The proof image still places its shell in the spare bank at `BBR` `0xC0`.

- `architecture/method-of-operation.md` — boot, task life cycle, syscall, interrupt, and disk for that machine.
- `architecture/ei-landing.md` — the enable sites in that machine.
- `architecture/console-and-disks.md` — the bank-switch proof. There, digit 7 is `BBR` `0xF0`.
- `architecture/reuse.md` — what this tree reuses from z88dk and CPM-IDE.
- `design/microkernel-z180-design.md` — the design argument.
- `design/microkernel-z180-review.md` — the review of that argument.
- `design/history.md` — the increment history and the former directory names.

## Smoke file — not the shell

`rom/sc131.bin` halts. Do not burn it over the chip that runs the shell.

- `rom/rom-layout.md` — the layout of that committed file.
- `bench/bench-inventory.md` — the clock gate before a socket erase.
- `bench/first-burn.md` — the smoke image and its banner.
- `bench/burner-instructions.md` — the programmer profile and the socket steps.
- `handoff/README.md` — what to pull for a socket session, and what not to burn.
- `handoff/report.md` — the report form.
- `upstream/z88dk-additions.md` — where a z88dk target cannot serve an image.
