# Section placement

The shell section table is in `docs/architecture/monitor.md`. This page is the placement rule for every image in the tree.

Every image is placed by `SECTION` and `ORG`. `tools/section_image.py` only copies the files `z88dk-z80asm -b` already wrote. The map symbols `__head`, `__size`, and `__tail` are the linker's span from address 0 through the highest byte. They are not a section and they are not code. An `addr` symbol with an empty section field is unsectioned. The maps from this tree have none.

Inside a section, `$` in `defs` is the section offset at assemble time. `ORG` is added at link time for labels. A pad of the form `defs ABS - $` is valid only in a section whose `ORG` is 0. Bridging pads that existed only to reach the next region's address were removed. The stitch writes zeros in the hole.

`z80asm -b` cannot emit one load file that contains a hole, and two sections that each have an `ORG` stay two files even when the addresses touch. That is why the stitch remains. The addresses below are the ones the host proofs require from the map.

![One load file per ORG, then the stitch](../diagrams/section-stitch.svg)

## What the previous images did

`src/boot`, the kernel-switch, kernel-interrupt, kernel-tick, io-console, and io-personality stages were one section at `ORG 0`. `defs ADDR - $` pushed the next label to `ADDR`. The map showed only `__head`, `__size`, and `__tail`, so the whole 64 KB looked like one unsectioned blob at 0. The zeros hid the BANK_0 TCB and list addresses. Those addresses are `defc` constants, written at runtime, which is why the proofs still passed.

The storage-disk stage and the shipped system named `code_reset`, `code_lib`, `code_common`, and (system) `code_bdos`. `code_reset` ran from 0 to `0x400` and included the `0x200`–`0x3FF` hole. Bank code and minifat shared `code_lib`. Rings, the nucleus, the canary, and the vector table shared `code_common` from `0xF000` to `0x10000`. `tools/z88dk_link.py` measured the library, wrote `place.asm` with an `ORG` per packed section, and stitched. The bytes were right. The section names were not the regions.

## startup

Flash-resident. `BBR` stays 0. This is not BANK_0.

| Section | Head | Tail |
| --- | --- | --- |
| `code_boot` | `0x0000` | `code_end` (`0x0321`) |
| `code_math` | that tail | `0x044F` |
| `code_l` | `0x044F` | `0x0463` |
| `code_error` | `0x0463` | `0x0488` |
| `bss_error` | `0x0488` | `0x048A` |
| `bss_common` | `0xF000` | `ca1_data_end` (`0xF017`) |
| `code_vectors` | `0xFFE0` | `0xFFF2` (9 words) |

`code_math`, `code_l`, `code_error`, and `bss_error` have no `ORG`. `src/boot/smoke.asm` introduces them after `code_boot` and before the common-area `ORG`, so the z88dk integer helpers pack there. `code_clib` and `bss_clib` are introduced in that same run and are empty. `bss_error` is `_errno`, two bytes in the flash image. The divider writes it only for a zero divisor, and this image's divisors are not zero. The image is 65536 bytes. Bytes after the nine vector words are the stitch hole.

## bank-loader

| Section | Head | Tail |
| --- | --- | --- |
| `code_bank0` | `0x0000` | `sys_image_end` (`0x1004`) |
| `code_user` | that tail | `app_image_end` (`0x1037`) |
| `code_common` | `0xF000` | `ca1_end` (`0xF69B`) |

`code_user` has no `ORG`. It appends because `proof` order introduces it immediately after `code_bank0`. The `defs 0x1000 - $` pad stays inside `code_bank0`: that section's `ORG` is 0, and the copier copies those bytes. The image length is `ca1_end`, not 64 KB.

`ASSERT` in this file sees a label as its section offset. Checks that compare a common-area label with `CA1_ORIGIN`, and the check that `app_image` follows `sys_image_end`, are in `tests/boot/loader/check.sh` against the linked map.

## kernel-switch, interrupt-entry, tick-scheduler

`code_reset` is the stub at 0 and ends before the BANK_0 block. `code_common` is `ORG CA1_ORIGIN`. `data_canary` is the byte at `0xFF5D`. `code_vectors` is 16 words at `0xFFE0` and ends at `0x10000`.

| Image | `bss_bank0` |
| --- | --- |
| kernel-switch | `0x0200`–`0x0208` (TCB1 and TCB2) |
| interrupt-entry | `0x0200`–`0x0204` |
| tick-scheduler | `0x0300`–`0x0430` |

kernel-switch also has `code_vec_a` at `0xFC00` and `code_vec_b` at `0xFD00`, one word each. Its common section ends before `0xFC00`.

## io-console

Same stub, then `bss_bank0` at `0x0300` through `0x0436`. The rings are `data_asci0_rx` `0xF000`, `data_asci0_tx` `0xF100` (128 bytes, so the section ends at `0xF180`), `data_asci1_rx` `0xF200`, `data_asci1_tx` `0xF300`. `code_common` is `ORG 0xF380`. Canary and the 16-word table are the same as the scheduler images.

## io-personality

No bss section. Ready lists (`0x0300`) and TCBs (`0x0400`) are written in the system bank on top of the per-bank program. A section at those addresses would overlap `code_task`. User banks keep the program. The system bank overwrites it after the copy.

| Section | Head | Tail |
| --- | --- | --- |
| `code_reset` | `0x0000` | before `0x0100` |
| `code_user` | `0x0100` | `0x0101` (the `nop`) |
| `data_user` | `0x0200` | before `0x0300` |
| `code_task` | `0x0300` | at or before `CCP_ORG` |
| `code_bdos` | `CCP_ORG` | `0xF000` |

Rings, `code_common` at `0xF380`, the canary, and the vector table match console-io. `CCP_ORG` comes from `tools/bank_org.py`. `size.asm` is `SECTION code_bdos` / `ORG 0`, so `bdos_block_end` is the stub length. The `ret` dummies stay in that section and are not part of the length.

## storage-disk and the shipped system

| Section | Head |
| --- | --- |
| `code_reset` | `0x0000`, ends at or before `0x0200` |
| `bss_bank0` | `0x0200`–`0x0400` |
| `code_bank0` | `0x0400` |
| `code_bdos` (drives) | `CCP_ORG`, tail `0xF000` |
| storage-disk rings and `code_common` | same as console-io |

`code_lib`, `code_driver`, `code_clib`, `code_l`, and `bss_compiler` are introduced with no `ORG`, in that order, so they pack from the `code_bank0` tail toward the ceiling. Disk's ceiling is `0xF000`. Drives' ceiling is `CCP_ORG - 0x800`. `code_clib` is empty on the disk link (`l_mirror.asm` opens it and then uses `code_l`). Drives does not link `code_driver`, `code_clib`, or `code_l`.

The shipped system map records these tails. The common section starts at `0xF000` and ends at `0xFAB6`. 1191 bytes remain before the canary at `0xFF5D`. `code_bank0` ends at `0x32B7`. `code_lib` ends at `0x4628` and FAT data ends at `0x48DD`. The BDOS stub runs from `0xE91D` to `0xF000`.

`bank_code_end` at `0x2F6B` is the start of the waiter walk. The section continues to `0x32B7`. Interrupt entry, the ASCI driver, serve, the decision, and the resume epilogue stay in `code_common`. The waiter walk, `install_bank`, `dma_span`, and `idle_task` run in bank 0. The four count bytes stay in common memory. The ring buffers live at `0xC000` in the system bank.

A second link with the rings at `0xF000` and common code at `0xF380` matched these cycle counts. The common tail on that link was `0xFE36`. The rings stay at `0xC000`. The method document records the counts.

The sources use the z88dk post-increment form for a load or a store plus `inc` or `dec` of that pointer. The sources use `ld de, hl` for a register-pair copy. Those forms expand to the same bytes as the hand sequence.

The second assembler pass exists because `ld bc, FAT_BSS_BYTES` is `__bss_compiler_size - 1`. The link refuses a bss size that changes between the passes. `fat_bss.asm` does not reference `FAT_BSS_BYTES`.

## What the stitch still cannot be

One `z88dk-ticks` load image with holes. `section_image.py` zero-fills a gap. It rejects an `addr` symbol with an empty section, a head that is not the `--at` address, a tail that misses `--tail`, and a size-bearing section the image did not name.
