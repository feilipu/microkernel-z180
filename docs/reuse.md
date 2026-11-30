# What each increment reuses

One note for the whole tree. The adapt scripts generate includable fragments at build time. The z88dk and CPM-IDE files stay in their own trees. Nothing in `incN/` is a second copy of those sources, except the fragments a build writes under its build directory.

Generated fragments are build products. `.gitignore` covers every `incN/build/` directory, listed at the bottom.

## Increment 1

New. `inc1/smoke.asm` is the smoke image. `inc1/z180.inc` is the register file for that image (`inc1/z180.inc:1–3`). The stock `+scz180` preamble is not linked (`inc1/smoke.asm:3–4`). There is no adapt script.

## Increment 2

Reused, through `inc2/host/z88dk_adapt.py`:

- z88dk `lib/crt/newlib/crt_page_zero_z180.inc`, with the reset `push af` removed (`inc2/host/z88dk_adapt.py:7–9`, `inc2/host/z88dk_adapt.py:52–67`).
- The ASCI0 init and putc path: `asm_z180_push_di.asm`, `asm_z180_pop_ei.asm`, the ASCI0 buffer files, and `asm_asci0_flush_Rx.asm`, `asm_asci0_flush_Tx.asm`, `asm_asci0_reset.asm`, `asm_asci0_init.asm`, `asm_asci0_putc.asm` (`inc2/host/z88dk_adapt.py:22–31`).

The assembler include path adds `/home/phillip/src/z88dk/lib` (`inc2/Makefile:7`, `inc2/Makefile:19`). `inc2/loader.asm` also includes `z180.inc` from increment 1 (`inc2/Makefile:17`).

New. The bounce copier, the checksum, and `bbr_commit` (`inc2/loader.asm:9–16`). The loader says page zero is the z88dk template and console output is `asm_asci0_init` / `asm_asci0_putc` (`inc2/loader.asm:4–6`).

## Increment 3

New. `inc3/switch.asm` is the cooperative switch. The register order is the FreeRTOS Z180 port order, written out in this file (`inc3/switch.asm:5–8`). The port sources are not included. The proof says the stock preamble, the page-zero CRT, and the buffered ASCI driver are not linked (`inc3/proof.asm:3–6`). `inc3/z180.inc` is this increment's own header.

## Increment 4

New. `inc4/entry.asm` is the task entry and the kernel-mode entry (`inc4/entry.asm:1–18`). The register image is described as the FreeRTOS `portSAVE_CONTEXT_IN_ISR` order (`inc4/entry.asm:5–8`). The PRT clear is the `asm_system_tick` pair, read `TCR` then `TMDR0L`, written at this site (`inc4/entry.asm:20`). The z88dk file is not included. `inc4/z180.inc` is this increment's own header.

## Increment 5

New. `inc5/tick.asm` is the PRT0 prologue and the ready-list decision (`inc5/tick.asm:1–13`). The ASCI receive loop follows the shape of `asm_asci0_interrupt` and returns through the nucleus entry (`inc5/tick.asm:15–19`). The driver's `ei` / `ret` stays in the driver, which this increment does not link. There is no adapt script (`inc5/Makefile:12–14`). The fallback comment names fewer ready lists. `READY_LISTS` stays 4 (`inc5/z180.inc:105–109`, `inc5/proof.asm:9–10`).

## Increment 6

Reused, through `inc6/host/z88dk_adapt.py`. The sources stay in the z88dk tree. The script writes `asci.inc` (`inc6/host/z88dk_adapt.py:2–5`). It copies the SCZ180 ASCI interrupt, getc, putc, and init bodies from `libsrc/target/scz180/device/asci/z180` (`inc6/host/z88dk_adapt.py:20–21`). Two additions at generation time: set `asci0_rx_wake` or `asci1_rx_wake` after a stored byte, and end the interrupt body with `ret` because the nucleus returns from the interrupt (`inc6/host/z88dk_adapt.py:6–11`).

New. `inc6/nucleus.asm` is the syscall entry, the block path, and the wake recheck. It calls the shipped top half and does not reimplement the ring (`inc6/nucleus.asm:1–3`). `inc6/proof.asm` is the two-task console proof (`inc6/proof.asm:1–10`).

## Increment 7

Reused.

- The same ASCI generation as increment 6 (`inc7/host/z88dk_adapt.py:2–11`, `inc7/host/z88dk_adapt.py:20–21`).
- Three ranges of CPM-IDE `common/cpm22bdos.asm`, copied out and not edited: lines 170–217, 411–597, and 2278–2459 (`inc7/host/z88dk_adapt.py:190–198`). The disk half is not in those ranges (`inc7/host/z88dk_adapt.py:192–193`).

New. `inc7/bdos.asm` is the per-bank stub around those fragments (`inc7/bdos.asm:1–10`). `inc7/wboot.asm` is the cycle-steal warm boot. `inc7/nucleus.asm` is the increment 7 nucleus (`inc7/nucleus.asm:1–4`). `inc7/host/bank_org.py` places the 611-byte block so it ends at `0xF000` (`inc7/Makefile:3–4`). `inc7/size.asm` exists so that script can read a map.

## Increment 8

Reused, through `inc8/host/z88dk_adapt.py`:

- ASCI, the same SCZ180 driver path as increment 7 (`inc8/host/z88dk_adapt.py:4–5`).
- CSI/O from z88dk `csio_sd_*.asm` plus `l_mirror` (`inc8/host/z88dk_adapt.py:6`, `inc8/host/z88dk_adapt.py:22–24`).
- Mini-FAT from CPM-IDE `common/fatfs.asm` and `common/fat_bss.asm`, with section directives removed (`inc8/host/z88dk_adapt.py:6–8`, `inc8/host/z88dk_adapt.py:25–26`).
- The constants from `diskio_sd.c`: 1024 and 256 PRT ticks, and `STA_NODISK`. The C file is patched into a generated include. It is not compiled (`inc8/host/z88dk_adapt.py:10–12`, `inc8/host/z88dk_adapt.py:27`, `inc8/host/z88dk_adapt.py:400–403`).

New. `inc8/sdtime.asm` is the bounded card wait that uses those constants (`inc8/sdtime.asm:1–9`). `inc8/disk.asm` is the server. `inc8/ramdisk.asm` is the host backend. `inc8/client.asm` is the named read. `inc8/nucleus.asm` adds the two-slot disk queue (`inc8/nucleus.asm:1–3`). `inc8/host/mkfat.py` builds the FAT image the proof mounts.

## Increment 9

Reused. Everything increment 8 reuses, plus the BDOS disk half. `inc9/host/z88dk_adapt.py` copies the same three character ranges (`inc9/host/z88dk_adapt.py:414–418`) and the disk ROM from `cpm22bdos.asm` lines 731–2271 and 2461–4024 (`inc9/host/z88dk_adapt.py:446–450`). The character path and the editor stay in the user bank (`inc9/host/z88dk_adapt.py:411–413`).

New. `inc9/spawn.asm` accepts or refuses an image (`inc9/spawn.asm:1–8`). `inc9/tasks.asm` is the two consoles and the directory work (`inc9/tasks.asm:1–2`). `inc9/disk.asm` and `inc9/bdos.asm` are this increment's call path around the copied ROM. `inc9/nucleus.asm` is the disk waiter and the per-port console block (`inc9/nucleus.asm:1–4`).

## `.gitignore`

Every increment's in-tree build directory is ignored:

```
inc1/build/
inc2/build/
inc3/build/
inc4/build/
inc5/build/
inc6/build/
inc7/build/
inc8/build/
inc9/build/
```

Those nine lines are `.gitignore`. Increments 1–4 assemble into `incN/build/` (`inc1/Makefile:5`, `inc2/Makefile:6`, `inc3/Makefile:5`, `inc4/Makefile:5`). Increments 5–9 assemble into `/home/phillip/firstmate/data/mk-incN/build` (`inc5/Makefile:6`, `inc6/Makefile:6`, `inc7/Makefile:8`, `inc8/Makefile:7`, `inc9/Makefile:6`). The ignore lines for 5–9 cover a build that is pointed at `incN/build/` inside the tree. The generated fragments (`page0.inc`, `asci.inc`, `fatfs.inc`, `bank.inc`, `sdconst.inc`, maps, and binaries) are written into whichever directory that build uses (`inc2/host/z88dk_adapt.py:4–5`, `inc6/host/z88dk_adapt.py:4–5`, `inc8/host/z88dk_adapt.py:351`).
