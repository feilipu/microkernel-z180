# Documentation index

The product is the SC131 shell. It runs CP/M 2.2 in seven RAM banks. `flash` programs the 64 KB image in place. Start with `../AGENTS.md`, `architecture/monitor.md`, and `architecture/targets.md`.

The wiki holds the same shell pages, with an index and links back to these documents: https://github.com/feilipu/microkernel-z180/wiki

## Shell — the operating image

- `architecture/monitor.md` — commands, banks, disk calls, in-situ `flash`, and the host-check contract.
- `architecture/targets.md` — the Workshop boards, the 36.864 MHz clock, and the disk split.
- `architecture/sections.md` — how `SECTION` and `ORG` place an image. The shell table is in the shell document.
- `diagrams/` — the SVG files. Each architecture page shows the diagram next to the text it supports.

## Nucleus — a different machine

These pages describe `src/` and the host proofs under `tests/`. They are not the shell. Do not apply their bank numbers to the shell.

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
