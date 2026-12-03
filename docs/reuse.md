# What each component reuses

One note for the whole tree. The adapt scripts generate includable fragments at build time. The z88dk and CPM-IDE files stay in their own trees. Nothing in a component directory is a second copy of those sources, except the fragments a build writes under its build directory. `disk-filesystem` and `drives-consoles` also link z88dk classic minifat as its own modules, and `disk-filesystem` links the +scz180 CSI/O sources the same way. `mk/z88dk_link.py` does that link. Those modules are not generated fragments.

Generated fragments are build products. `.gitignore` covers every component `build/` directory, listed at the bottom.

## startup

New. `startup/smoke.asm` is the smoke image. `startup/z180.inc` is the register file for that image (`startup/z180.inc:1–3`). The stock `+scz180` preamble is not linked (`startup/smoke.asm:3–7`). There is no adapt script. The three preamble gaps are `preamble-mmu`, `preamble-timer`, and `preamble-device-init` in `docs/z88dk-additions.md`.

Reused, by passing the published sources to `z88dk-z80asm -mz180`. The include path adds `libsrc/target/scz180/obj` so the helpers see that target's `__CLIB_OPT_IMATH = 0` (`startup/Makefile:7–24`, `startup/host/check.sh:16–40`). The HZ product, the divide-by-64, and the quotient are the calls in the Arithmetic section.

## bank-loader

Reused, through `bank-loader/host/z88dk_adapt.py`:

- z88dk `lib/crt/newlib/crt_page_zero_z180.inc`, with the reset `push af` removed (`bank-loader/host/z88dk_adapt.py:7–10`, `bank-loader/host/z88dk_adapt.py:53–68`). The omission is `page0-reset-push` in `docs/z88dk-additions.md`.
- The ASCI0 init and putc path: `asm_z180_push_di.asm`, `asm_z180_pop_ei.asm`, the ASCI0 buffer files, and `asm_asci0_flush_Rx.asm`, `asm_asci0_flush_Tx.asm`, `asm_asci0_reset.asm`, `asm_asci0_init.asm`, `asm_asci0_putc.asm` (`bank-loader/host/z88dk_adapt.py:23–33`). The copied init's mode symbol is rewritten to `CNTLA0_MODE_8N2` (`asci-frame-8n2`).

The assembler include path adds `/home/phillip/src/z88dk/lib` (`bank-loader/Makefile:7`, `bank-loader/Makefile:19`). `bank-loader/loader.asm` also includes `z180.inc` from startup (`bank-loader/Makefile:17`).

New. The bounce copier, the checksum, and `bbr_commit` (`bank-loader/loader.asm:12–22`). The loader says page zero is the z88dk template and console output is `asm_asci0_init` / `asm_asci0_putc` (`bank-loader/loader.asm:4–9`).

## kernel-switch

New. `kernel-switch/switch.asm` is the cooperative switch. The register order is the FreeRTOS Z180 port order, written out in this file (`kernel-switch/switch.asm:5–8`). The port sources are not included. The proof says the stock preamble, the page-zero CRT, and the buffered ASCI driver are not linked (`kernel-switch/proof.asm:3–8`). `kernel-switch/z180.inc` is this image's own header.

## interrupt-entry

New. `interrupt-entry/entry.asm` is the task entry and the kernel-mode entry (`interrupt-entry/entry.asm:1–18`). The register image is described as the FreeRTOS `portSAVE_CONTEXT_IN_ISR` order (`interrupt-entry/entry.asm:5–8`). The PRT clear is the `asm_system_tick` pair, read `TCR` then `TMDR0L`, written at this site (`interrupt-entry/entry.asm:20`). The z88dk file is not included. `interrupt-entry/z180.inc` is this image's own header.

## tick-scheduler

New. `tick-scheduler/tick.asm` is the PRT0 prologue and the ready-list decision (`tick-scheduler/tick.asm:1–13`). The ASCI receive loop follows the shape of `asm_asci0_interrupt` and returns through the nucleus entry (`tick-scheduler/tick.asm:15–19`). The driver's `ei` / `ret` stays in the driver, which this image does not link. There is no adapt script (`tick-scheduler/Makefile:14–16`). The fallback comment names fewer ready lists. `READY_LISTS` stays 4 (`tick-scheduler/z180.inc:105–109`, `tick-scheduler/proof.asm:11–12`).

## console-io

Reused, through `console-io/host/z88dk_adapt.py`. The sources stay in the z88dk tree. The script writes `asci.inc` (`console-io/host/z88dk_adapt.py:2–5`). It copies the SCZ180 ASCI interrupt, getc, putc, and init bodies from `libsrc/target/scz180/device/asci/z180` (`console-io/host/z88dk_adapt.py:23–24`). Two additions at generation time: set `asci0_rx_wake` or `asci1_rx_wake` after a stored byte, and end the interrupt body with `ret` because the nucleus returns from the interrupt (`console-io/host/z88dk_adapt.py:6–14`). Those additions are `asci-rx-wake`, `asci-isr-return`, and `asci-buffer-org` in `docs/z88dk-additions.md`. The init frame is rewritten to 8N2 (`asci-frame-8n2`).

New. `console-io/nucleus.asm` is the syscall entry, the block path, and the wake recheck. It calls the shipped top half and does not reimplement the ring (`console-io/nucleus.asm:1–3`). `console-io/proof.asm` is the two-task console proof (`console-io/proof.asm:1–10`).

## cpm-personality

Reused.

- The same ASCI generation as console-io (`cpm-personality/host/z88dk_adapt.py:2–14`, `cpm-personality/host/z88dk_adapt.py:23–24`).
- Three ranges of CPM-IDE `common/cpm22bdos.asm`, copied out and not edited: lines 170–217, 411–597, and 2278–2459. `extract_bdos` in `cpm-personality/host/z88dk_adapt.py` names them `bdos_fbase.inc`, `bdos_char.inc`, and `bdos_edit.inc`. The disk half is not in those ranges.

New. `cpm-personality/bdos.asm` is the per-bank stub around those fragments (`cpm-personality/bdos.asm:1–10`). `cpm-personality/wboot.asm` is the cycle-steal warm boot. `cpm-personality/nucleus.asm` is the cpm-personality nucleus (`cpm-personality/nucleus.asm:1–4`). `cpm-personality/host/bank_org.py` places the 611-byte block so it ends at `0xF000` (`cpm-personality/Makefile:3–4`). `cpm-personality/size.asm` exists so that script can read a map.

## disk-filesystem

Reused.

- ASCI, the same SCZ180 driver path as cpm-personality, still generated (`disk-filesystem/host/z88dk_adapt.py:1–16`, `disk-filesystem/host/z88dk_adapt.py:24–25`).
- CSI/O from z88dk `libsrc/target/scz180/device/csio/z180/csio_sd_*.asm` plus `libsrc/l/util/8-8080/l_mirror.asm`, linked unmodified. The list is `DISK_MODULES` in `mk/z88dk_link.py`.
- Classic minifat from z88dk `libsrc/classic/minifat/fat_bss.asm`, `z80/fatfs.asm`, `z80/fat_mount.asm`, `z80/dir_find.asm`, and `z80/fat_dir_open.asm`, linked unmodified. The same `DISK_MODULES` tuple names them.
- Card-wait constants in `disk-filesystem/sdconst.inc`: 1024 and 256 PRT ticks, and `STA_NODISK` (`0x02`). The published `diskio_sd.c` wait is the gap `diskio-bounded-wait` in `docs/z88dk-additions.md`. The C file is not copied.

New. `disk-filesystem/sdtime.asm` is the bounded card-ready wait that uses those constants. It calls `asm_sd_read_byte` only. The block routines stay uncalled. `disk-filesystem/disk.asm` is the server. `disk-filesystem/ramdisk.asm` is the host backend the named read actually uses. `disk-filesystem/client.asm` is the named read and the three timeout starts. `disk-filesystem/nucleus.asm` is one client: `sys_done` wakes `TCB_CLIENT`. The two-slot waiter queue is `drives-consoles`. `disk-filesystem/host/mkfat.py` builds the FAT image the proof mounts. The host formatter stays because classic minifat has no `f_mkfs` on the link (`minifat-no-mkfs` in `docs/z88dk-additions.md`).

## drives-consoles

Reused. The ASCI generation, including the 8N2 frame pin, and the BDOS disk half, plus the minifat subset that ROM calls. `extract_bdos` in `drives-consoles/host/z88dk_adapt.py` copies the same three character ranges and the disk ROM from `cpm22bdos.asm` lines 731–2271 and 2461–4024. `port_grown_size` then applies CPM-IDE e2d17b2 when that copy still has the older text: `dir_update` jumps to `du_do` after a grown size, so the directory matches the bytes before the write returns, and the `zero_gap` fill is `ld (hl),0` / `inc hl` so A stays the remaining count. A copy that already has those edits is left alone. The character path and the editor stay in the user bank. The copied ROM calls z88dk classic minifat, so the script prepends `EXTERN` for those names. `DRIVES_MODULES` in `mk/z88dk_link.py` links `libsrc/classic/minifat/fat_bss.asm`, `z80/fatfs.asm`, `z80/fat_mount.asm`, `z80/dir_create.asm`, `z80/dir_zap.asm`, and `z80/fat_getfree.asm`. This image does not link CSI/O.

New. `drives-consoles/spawn.asm` accepts or refuses an image (`drives-consoles/spawn.asm:1–8`). `drives-consoles/tasks.asm` is the two consoles and the directory work (`drives-consoles/tasks.asm:1–2`). `drives-consoles/disk.asm` and `drives-consoles/bdos.asm` are this image's call path around the copied ROM. `drives-consoles/nucleus.asm` is the disk waiter and the per-port console block (`drives-consoles/nucleus.asm:1–4`).

## bank-switch

Reused by path. `bank-switch/Makefile` calls `drives-consoles/host/z88dk_adapt.py` and `drives-consoles/host/bank_org.py` (`bank-switch/Makefile:10–11`). The link is `mk/z88dk_link.py --set drives`, the same minifat subset drives-consoles links. The BDOS ranges are the ranges that adapt script already copies. The z88dk tree and the adapt script stay where they are. This directory does not carry a second copy of either.

New. `bank-switch/policy.asm` is the console lead-in, attach, detach, and the one-bank relog. `bank-switch/disk.asm` adds `drive_map` and the four-slot one-writer table on the disk thread. `bank-switch/host/rx_order.py` drops the enable between `in0` of the receive data register and the ring store, so a typed Ctrl-^ pair stays in FIFO order. `bank-switch/tasks.asm` is the three-bank proof. `bank-switch/host/mkfat.py` builds this image's volume, with empty directories at clusters 9 and 10. The operator answers are `docs/console-and-disks.md`.

## Arithmetic

One software multiply and one software divide lived in tree-owned code. Both were in `startup/smoke.asm`, on the path that turns the measured loop count into `HZ`. They are calls now. No tree-owned code still has a multiply, a divide, or a variable shift. The linked minifat keeps its own: `clst2sect_mul` and `cfo_div` in `libsrc/classic/minifat/z80/fatfs.asm`. The copied CPM-IDE ranges and the generated ASCI bodies keep theirs.

`startup/Makefile` and `startup/host/check.sh` assemble these files with `-mz180` and `-I` pointed at `/home/phillip/src/z88dk/libsrc/target/scz180/obj`. That directory's `config_private.inc` sets `__CLIB_OPT_IMATH` to 0 and `__CLIB_OPT_IMATH_SELECT` to 0, which is what a +scz180 program links.

Replaced:

- The 16-step shift-and-add `mul32_16` (32-bit memory multiplicand times HL). The call is `l_mulu_32_32x32` in `startup/smoke.asm`. With `__CLIB_OPT_IMATH = 0` on Z180 that name is `l_z180_mulu_32_32x32` (`libsrc/math/integer/l_mulu_32_32x32.asm`, `libsrc/math/integer/z180/l_z180_mulu_32_32x32.asm`). The body uses the `mlt` opcode. A 16-bit factor takes the half-width entry `l_z180_mulu_32_16x16` in `libsrc/math/integer/z180/l_z180_mulu_32_16x16.asm`. `LOOP_T` is 93 and is a host-model constant. The iteration count does not fit in 16 bits, so the 32-bit entry runs.
- Six one-bit memory shifts, which were the divide-by-64. The call is `l_lsr_dehl` with A = 6 in `startup/smoke.asm`. The selected body is `l_small_lsr_dehl` (`libsrc/l/util/5-z80/long/l_lsr_dehl.asm`, `libsrc/l/util/5-z80/long/small/l_small_lsr_dehl.asm`).
- The 32-step restoring divider `div32`. The call is `l_divu_32_32x32` in `startup/smoke.asm`, and the same call does the `100 / 3` check. The selected body is `l_small_divu_32_32x32` (`libsrc/math/integer/l_divu_32_32x32.asm`, `libsrc/math/integer/small/l_small_divu_32_32x32.asm`). A divisor that fits in 16 bits, including the 3 in the self-check, jumps to `l_small_divu_32_32x16` (`libsrc/math/integer/small/l_small_divu_32_32x16.asm`). The HZ divisor is the shifted product and does not fit in 16 bits, so the 32-bit loop runs.

Those objects also reference a divide-by-zero tail and a shift-count tail. The link pulls them in. They are `libsrc/error/z80/error_divide_by_zero_mc.asm`, `error_edom_mc.asm`, `errno_mc.asm`, `error_mc.asm`, `_errno.asm`, `error_lznc.asm`, and `error_znc.asm`. This image does not take either tail. The self-check divisor is 3, the HZ divisor is the measured product, and the shift count is 6. `_errno` is the two-byte `bss_error` packed in the flash image (`docs/sections.md`).

Kept. A helper does not fit:

- Decimal digits. `pdec16` (`startup/smoke.asm:339`) and `putdec` (`disk-filesystem/proof.asm:298`, `drives-consoles/tasks.asm:720`) subtract 10000, then 1000, then 100, then 10. The quotient of each step is 0 through 9, and every banner field this tree prints is below 10000, so the first subtract fails once. `l_divu_16_16x16` (`libsrc/math/integer/l_divu_16_16x16.asm`) is a general division. One failing `sbc hl, de` is fewer T-states than the call and that routine. The printers also drop leading zeros and always emit the units digit. That is the banner text.
- A constant factor of 16 or 32. `slot_addr` is the slot index times 16, four `add hl, hl`, in `disk-filesystem/nucleus.asm`. `cmp_ent` is the directory index times 32, five `add hl, hl`, in `drives-consoles/tasks.asm`. The Z180 has no barrel shift. `l_lsl_hl` (`libsrc/l/util/5-z80/integer/l_lsl_hl.asm`) is a counted loop plus a call. The four or five adds are the instructions that loop would execute.
- A hex nibble split. `phex8` and `puthex8` rotate four times (`startup/smoke.asm:321`, and the same four `rrca` in each later proof). That is not a variable shift.
- `sbc hl, de` in the nucleus and the proofs compares two values or subtracts two tick counts. It is not a quotient.
- Byte sums (the loader key, the RX sum, the directory checksum) add. They are not a multiply.
- The CPM-IDE ranges copied into `cpm-personality` and `drives-consoles` keep that ROM's own arithmetic. The generated ASCI bodies keep the driver's. Neither is a second copy of a z88dk math helper.
- The PRT reload and the baud divisor are constants in each component's `z180.inc`. The image does not divide at run time to make them.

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
bank-switch/build/
```

Those ten lines are `.gitignore`. `rom/build/` is the eleventh ignore line. `startup`, `bank-loader`, `kernel-switch`, and `interrupt-entry` assemble into `<component>/build/` (`startup/Makefile:6`, `bank-loader/Makefile:6`, `kernel-switch/Makefile:5`, `interrupt-entry/Makefile:5`). `tick-scheduler`, `console-io`, `cpm-personality`, `disk-filesystem`, and `drives-consoles` assemble into `/home/phillip/firstmate/data/mk-restructure/<component>/build` (`tick-scheduler/Makefile:8`, `console-io/Makefile:8`, `cpm-personality/Makefile:10`, `disk-filesystem/Makefile:9`, `drives-consoles/Makefile:9`). `bank-switch` defaults to `/home/phillip/firstmate/data/mk-bank-switch/bank-switch/build` (`bank-switch/Makefile:7–9`). A top-level `make` exports `PROOF_ROOT`, and that value replaces the component default. The ignore lines for the last six cover a build that is pointed at `<component>/build/` inside the tree. The generated fragments (`page0.inc`, `asci.inc`, `bank.inc`, the `bdos_*.inc` copies, maps, and binaries) are written into whichever directory that build uses (`bank-loader/host/z88dk_adapt.py:3–5`, `console-io/host/z88dk_adapt.py:3–5`, `drives-consoles/host/z88dk_adapt.py:248–259`). `disk-filesystem/sdconst.inc` is a source file. Minifat and CSI/O objects are assembler output under that same build directory (`mk/z88dk_link.py:7–8`).
