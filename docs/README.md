# Documentation index

The product is one preemptive kernel. The monitor is a task at priority 3. Boot starts with the monitor ready. Client banks are further tasks. Start with `../AGENTS.md` and `design/microkernel-z180-design.md`.

The wiki repeats this map: https://github.com/feilipu/microkernel-z180/wiki When the two differ, the files in this tree are the source.

## Shell file and board map

- `architecture/monitor.md` — commands, banks, disk calls, in-situ `flash`, and the host-check contract.
- `architecture/targets.md` — the Workshop boards, the 36.864 MHz clock, and the disk split.
- `architecture/sections.md` — the product sections and the code in each one.
- `diagrams/` — the SVG files. Each architecture page shows the diagram next to the text it supports.

## Kernel

These pages describe the preemptive kernel. The shell is `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. CP/M banks 1 to 7 are `BBR` `0x80` through `0xE0`. `BBR` `0x80` is bank 1. There is no system bank.

- `architecture/method-of-operation.md` — boot, task life cycle, syscall, interrupt, and disk for that machine.
- `architecture/ei-landing.md` — the enable sites in that machine.
- `architecture/console-and-disks.md` — `Ctrl-[` and `Ctrl-]` move the port. The shell is `BBR` `0xF0`.
- `architecture/reuse.md` — what this tree reuses from z88dk and CPM-IDE.
- `design/microkernel-z180-design.md` — the design argument.
- `design/microkernel-z180-review.md` — the review of that argument.
- `design/history.md` — the increment history and the former directory names.

## Bench notes

The operating image is `build/images/plan/socket.bin`. A socket programmer burns `product.ihx` in the repository root. That file is the same 524288 bytes. `flash` writes that payload from offset `0x1000`. Sector 0 stays in the chip. The send order is the Product flash section of `architecture/monitor.md`. Send `flash` and a return while the window owns the port. When `Retype yes to program the chip.` appears, start the sender with `screen -X exec !!.`. When the log says `ready blocks=`, type `yes` at once. Do not use `lsx`.

- `bench/bench-inventory.md` — the clock gate before a socket erase.
- `bench/board-test.md` — the seated images. The TPA contract is `architecture/targets.md`.
- `upstream/z88dk-additions.md` — where a z88dk target cannot serve an image.
