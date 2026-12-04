# Documentation index

## Architecture — how the current machine works

- `architecture/method-of-operation.md` — the procedure: boot, task life cycle, syscall, interrupt, disk.
- `architecture/sections.md` — the section map: what sits in common memory, `BANK_0`, and a user bank.
- `architecture/ei-landing.md` — the critical sections: every enable site, then and now.
- `architecture/reuse.md` — what this tree reuses from z88dk and CPM-IDE, and what it carries itself.
- `architecture/console-and-disks.md` — consoles, drive letters, and the one-writer rule.
- `architecture/monitor.md` — the shell: what it is and what packed image carries it.
- `architecture/components.svg` — the component diagram.

## Design — why it is shaped this way

- `design/microkernel-z180-design.md` — the design argument.
- `design/microkernel-z180-review.md` — the adjudicated review.
- `design/history.md` — the increment history and the former directory names.

## Bench — operator and bench

- `bench/bench-inventory.md` — the GO / NO-GO sheet. Fill it at the board before any erase.
- `bench/first-burn.md` — the first burn and the first-power banner.
- `bench/burner-instructions.md` — the programmer profile and the socket steps.

## ROM — the burn record

- `rom/rom-layout.md` — offsets, checksums, SHA-256, and the rebuild procedure.

## Upstream — gaps filed upstream

- `upstream/z88dk-additions.md` — where a z88dk target cannot serve the image.

## Handoff — the burner machine

- `handoff/README.md` — what to pull, what to burn, what to send back.
- `handoff/report.md` — the report form.
