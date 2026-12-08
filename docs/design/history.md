# History appendix

The first nine images used to be named in build order. The directory is now the component.

| Directory then | Case now | What this image is |
| --- | --- | --- |
| `startup` | removed | The directory is gone. Sector 0 is `src/boot/bootrom.asm`. |
| `bank-loader` | `tests/boot/loader` (from `src/boot`) | Bounce-copies a system image and an application image into RAM, checksums both, then writes `BBR = 0x80`. |
| `kernel-switch` | `tests/kernel/switch` | Cooperative register switch. Two banks yield. The switch lives in common memory. |
| `interrupt-entry` | `tests/kernel/interrupt` | Kernel-mode interrupt entry, and a thousand-byte lost-wakeup test. |
| `tick-scheduler` | `tests/kernel/tick` | PRT0 tick at 256 Hz, ready lists, and a two-port flood. Ready lists stay at 4. |
| `console-io` | `tests/io/console` | Blocking `CONIN`, a `CONST` that yields, and the syscall entry. |
| `cpm-personality` | `tests/io/personality` | Per-bank CP/M console stub. Warm boot copies with cycle-steal DMA. |
| `disk-filesystem` | `tests/storage/disk` | One disk server. Mini-FAT mount, named read, 1024-tick card timeout. |
| `drives-consoles` | `tests/storage/system` (from `src/`) | BDOS disk calls, drive letters, a second console, and a spawn refusal. |
| `bank-switch` | `tests/consoles/bank-switch` | Console attach, a per-bank drive map, and one-bank relog. Host proof only. |

Increment 0 is a bench checklist with no code (`docs/design/microkernel-z180-design.md:584–586`, `docs/bench/bench-inventory.md`). Increment 10 is written down and not built (`docs/design/microkernel-z180-design.md:662–668`).

Each frozen stage builds and proves one complete image. A later stage carries its own copy of the earlier mechanisms. The machine described by the diagram is `src/`; when an earlier stage has the same filename, that file is the proof that introduced the mechanism. The seated socket image is `build/images/plan/socket.bin`. Sector 0 is `src/boot/bootrom.asm`. The plan payload starts at physical `0x1000`.
