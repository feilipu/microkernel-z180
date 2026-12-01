# What each component reuses

One note for the whole tree. The adapt scripts generate includable fragments at build time. The z88dk and CPM-IDE files stay in their own trees. Nothing in a component directory is a second copy of those sources, except the fragments a build writes under its build directory. `disk-filesystem` and `drives-consoles` also link z88dk classic minifat as its own modules, and `disk-filesystem` links the +scz180 CSI/O sources the same way. `mk/z88dk_link.py` does that link. Those modules are not generated fragments.

Generated fragments are build products. `.gitignore` covers every component `build/` directory, listed at the bottom.

## startup

New. `startup/smoke.asm` is the smoke image. `startup/z180.inc` is the register file for that image (`startup/z180.inc:1–3`). The stock `+scz180` preamble is not linked (`startup/smoke.asm:3–7`). There is no adapt script. The three preamble gaps are `preamble-mmu`, `preamble-timer`, and `preamble-device-init` in `docs/z88dk-additions.md`.

## bank-loader

Reused, through `bank-loader/host/z88dk_adapt.py`:

- z88dk `lib/crt/newlib/crt_page_zero_z180.inc`, with the reset `push af` removed (`bank-loader/host/z88dk_adapt.py:7–10`, `bank-loader/host/z88dk_adapt.py:53–68`). The omission is `page0-reset-push` in `docs/z88dk-additions.md`.
- The ASCI0 init and putc path: `asm_z180_push_di.asm`, `asm_z180_pop_ei.asm`, the ASCI0 buffer files, and `asm_asci0_flush_Rx.asm`, `asm_asci0_flush_Tx.asm`, `asm_asci0_reset.asm`, `asm_asci0_init.asm`, `asm_asci0_putc.asm` (`bank-loader/host/z88dk_adapt.py:23–33`).

The assembler include path adds `/home/phillip/src/z88dk/lib` (`bank-loader/Makefile:7`, `bank-loader/Makefile:19`). `bank-loader/loader.asm` also includes `z180.inc` from startup (`bank-loader/Makefile:17`).

New. The bounce copier, the checksum, and `bbr_commit` (`bank-loader/loader.asm:12–22`). The loader says page zero is the z88dk template and console output is `asm_asci0_init` / `asm_asci0_putc` (`bank-loader/loader.asm:4–9`).

## kernel-switch

New. `kernel-switch/switch.asm` is the cooperative switch. The register order is the FreeRTOS Z180 port order, written out in this file (`kernel-switch/switch.asm:5–8`). The port sources are not included. The proof says the stock preamble, the page-zero CRT, and the buffered ASCI driver are not linked (`kernel-switch/proof.asm:3–8`). `kernel-switch/z180.inc` is this image's own header.

## interrupt-entry

New. `interrupt-entry/entry.asm` is the task entry and the kernel-mode entry (`interrupt-entry/entry.asm:1–18`). The register image is described as the FreeRTOS `portSAVE_CONTEXT_IN_ISR` order (`interrupt-entry/entry.asm:5–8`). The PRT clear is the `asm_system_tick` pair, read `TCR` then `TMDR0L`, written at this site (`interrupt-entry/entry.asm:20`). The z88dk file is not included. `interrupt-entry/z180.inc` is this image's own header.

## tick-scheduler

New. `tick-scheduler/tick.asm` is the PRT0 prologue and the ready-list decision (`tick-scheduler/tick.asm:1–13`). The ASCI receive loop follows the shape of `asm_asci0_interrupt` and returns through the nucleus entry (`tick-scheduler/tick.asm:15–19`). The driver's `ei` / `ret` stays in the driver, which this image does not link. There is no adapt script (`tick-scheduler/Makefile:14–16`). The fallback comment names fewer ready lists. `READY_LISTS` stays 4 (`tick-scheduler/z180.inc:105–109`, `tick-scheduler/proof.asm:11–12`).

## console-io

Reused, through `console-io/host/z88dk_adapt.py`. The sources stay in the z88dk tree. The script writes `asci.inc` (`console-io/host/z88dk_adapt.py:2–5`). It copies the SCZ180 ASCI interrupt, getc, putc, and init bodies from `libsrc/target/scz180/device/asci/z180` (`console-io/host/z88dk_adapt.py:23–24`). Two additions at generation time: set `asci0_rx_wake` or `asci1_rx_wake` after a stored byte, and end the interrupt body with `ret` because the nucleus returns from the interrupt (`console-io/host/z88dk_adapt.py:6–14`). Those additions are `asci-rx-wake`, `asci-isr-return`, and `asci-buffer-org` in `docs/z88dk-additions.md`.

New. `console-io/nucleus.asm` is the syscall entry, the block path, and the wake recheck. It calls the shipped top half and does not reimplement the ring (`console-io/nucleus.asm:1–3`). `console-io/proof.asm` is the two-task console proof (`console-io/proof.asm:1–10`).

## cpm-personality

Reused.

- The same ASCI generation as console-io (`cpm-personality/host/z88dk_adapt.py:2–14`, `cpm-personality/host/z88dk_adapt.py:23–24`).
- Three ranges of CPM-IDE `common/cpm22bdos.asm`, copied out and not edited: lines 170–217, 411–597, and 2278–2459 (`cpm-personality/host/z88dk_adapt.py:193–201`). The disk half is not in those ranges (`cpm-personality/host/z88dk_adapt.py:195–196`).

New. `cpm-personality/bdos.asm` is the per-bank stub around those fragments (`cpm-personality/bdos.asm:1–10`). `cpm-personality/wboot.asm` is the cycle-steal warm boot. `cpm-personality/nucleus.asm` is the cpm-personality nucleus (`cpm-personality/nucleus.asm:1–4`). `cpm-personality/host/bank_org.py` places the 611-byte block so it ends at `0xF000` (`cpm-personality/Makefile:3–4`). `cpm-personality/size.asm` exists so that script can read a map.

## disk-filesystem

Reused.

- ASCI, the same SCZ180 driver path as cpm-personality, still generated (`disk-filesystem/host/z88dk_adapt.py:1–16`, `disk-filesystem/host/z88dk_adapt.py:24–25`).
- CSI/O from z88dk `libsrc/target/scz180/device/csio/z180/csio_sd_*.asm` plus `libsrc/l/util/8-8080/l_mirror.asm`, linked unmodified (`mk/z88dk_link.py:43–50`).
- Classic minifat from z88dk `libsrc/classic/minifat/fat_bss.asm`, `z80/fatfs.asm`, `z80/fat_mount.asm`, `z80/dir_find.asm`, and `z80/fat_dir_open.asm`, linked unmodified (`mk/z88dk_link.py:37–42`).
- Card-wait constants in `disk-filesystem/sdconst.inc`: 1024 and 256 PRT ticks, and `STA_NODISK` (`0x02`). The published `diskio_sd.c` wait is the gap `diskio-bounded-wait` in `docs/z88dk-additions.md`. The C file is not copied.

New. `disk-filesystem/sdtime.asm` is the bounded card wait that uses those constants (`disk-filesystem/sdtime.asm:1–11`). `disk-filesystem/disk.asm` is the server. `disk-filesystem/ramdisk.asm` is the host backend. `disk-filesystem/client.asm` is the named read. `disk-filesystem/nucleus.asm` adds the two-slot disk queue (`disk-filesystem/nucleus.asm:1–3`). `disk-filesystem/host/mkfat.py` builds the FAT image the proof mounts. The host formatter stays because classic minifat has no `f_mkfs` on the link (`minifat-no-mkfs` in `docs/z88dk-additions.md`).

## drives-consoles

Reused. The ASCI generation and the BDOS disk half, plus the minifat subset that ROM calls. `drives-consoles/host/z88dk_adapt.py` copies the same three character ranges (`drives-consoles/host/z88dk_adapt.py:229–233`) and the disk ROM from `cpm22bdos.asm` lines 731–2271 and 2461–4024 (`drives-consoles/host/z88dk_adapt.py:261–262`). The character path and the editor stay in the user bank (`drives-consoles/host/z88dk_adapt.py:226–228`). The copied ROM calls z88dk classic minifat, so the script prepends `EXTERN` for those names (`drives-consoles/host/z88dk_adapt.py:263–288`). `mk/z88dk_link.py` links `libsrc/classic/minifat/fat_bss.asm`, `z80/fatfs.asm`, `z80/fat_mount.asm`, `z80/dir_create.asm`, `z80/dir_zap.asm`, and `z80/fat_getfree.asm` (`mk/z88dk_link.py:53–60`). This image does not link CSI/O.

New. `drives-consoles/spawn.asm` accepts or refuses an image (`drives-consoles/spawn.asm:1–8`). `drives-consoles/tasks.asm` is the two consoles and the directory work (`drives-consoles/tasks.asm:1–2`). `drives-consoles/disk.asm` and `drives-consoles/bdos.asm` are this image's call path around the copied ROM. `drives-consoles/nucleus.asm` is the disk waiter and the per-port console block (`drives-consoles/nucleus.asm:1–4`).

## `.gitignore`

Every component's in-tree build directory is ignored:

```
startup/build/
bank-loader/build/
kernel-switch/build/
interrupt-entry/build/
tick-scheduler/build/
console-io/build/
cpm-personality/build/
disk-filesystem/build/
drives-consoles/build/
```

Those nine lines are `.gitignore`. `startup`, `bank-loader`, `kernel-switch`, and `interrupt-entry` assemble into `<component>/build/` (`startup/Makefile:5`, `bank-loader/Makefile:6`, `kernel-switch/Makefile:5`, `interrupt-entry/Makefile:5`). `tick-scheduler`, `console-io`, `cpm-personality`, `disk-filesystem`, and `drives-consoles` assemble into `/home/phillip/firstmate/data/mk-restructure/<component>/build` (`tick-scheduler/Makefile:8`, `console-io/Makefile:8`, `cpm-personality/Makefile:10`, `disk-filesystem/Makefile:9`, `drives-consoles/Makefile:9`). The ignore lines for the last five cover a build that is pointed at `<component>/build/` inside the tree. The generated fragments (`page0.inc`, `asci.inc`, `bank.inc`, the `bdos_*.inc` copies, maps, and binaries) are written into whichever directory that build uses (`bank-loader/host/z88dk_adapt.py:3–5`, `console-io/host/z88dk_adapt.py:3–5`, `drives-consoles/host/z88dk_adapt.py:248–259`). `disk-filesystem/sdconst.inc` is a source file. Minifat and CSI/O objects are assembler output under that same build directory (`mk/z88dk_link.py:7–8`).
