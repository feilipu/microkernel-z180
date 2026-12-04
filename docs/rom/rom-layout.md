# SC131 ROM layout

This page describes the committed file `rom/sc131.bin`. The device in U1, and the packed shell image, are `docs/architecture/monitor.md`. Reset of this committed file is the smoke image. It does not enter the shell.

The file is 524288 bytes, the whole `SST39SF040` (`docs/design/microkernel-z180-design.md:377`). Physical addresses and file offsets are the same numbers. `make rom` builds it (top-level `Makefile`, `rom/Makefile`). `rom/pack.py` is the only writer. It copies three built images, one slice of the loader, and `0xFF` padding, then writes a directory. It does not assemble code and it does not edit a byte inside a landed image.

Reset fetches physical 0 with `BBR` at 0 (`docs/design/microkernel-z180-design.md:272`, `src/boot/smoke.asm:33`). The first 64 KB is therefore `build/images/boot-smoke/smoke.bin`, unchanged. That image halts (`docs/bench/first-burn.md:39`). It does not jump to the loader. The other slots are on the chip so one file is the handoff. With `BBR` left at 0 the bank window is physical `0x00000`–`0x0EFFF`. Nothing in this ROM sets `BBR` to reach `0x10000` or above. First power runs the smoke image and stops.

A slot is 64 KB because that is the `BBR` stride and the size of the smoke image (`src/boot/Makefile`). Short payloads are followed by `0xFF`, which is the erased state of the `SST39SF040`. A gap inside a landed image stays `0x00`, because `tools/section_image.py` zero-fills between sections (`docs/architecture/sections.md`). Those zeros are part of the proven file.

## Reset / smoke image — `reset` at `0x00000`

`build/images/boot-smoke/smoke.bin`, 65536 bytes, filling `0x00000`–`0x0FFFF`. This is the image `docs/bench/first-burn.md` burns. The vector table ends at `0xFFF2` and the bytes after it, through `0xFFFF`, are the stitch hole inside that file (`docs/architecture/sections.md`). They are `0x00` in the smoke image. They are not replaced with `0xFF`.

Why this slot: the CPU executes it. The banner in `docs/bench/first-burn.md:44–46` is the silicon pass for this region.

## Loader — `loader` at `0x10000`

`build/images/boot-loader/loader.bin`. The file is `ca1_end` bytes, 63131 (`0xF69B`), which is the length `section_image.py` writes when `--length` is 0 (`src/boot/Makefile`). `rom/pack.py` rejects a file whose length is not `ca1_end` (`rom/pack.py:170–173`). The bytes from `0x1F69B` through `0x1FFFF` are `0xFF` padding, not part of the loader file.

Why this slot: the landed loader is the flash-resident copier (`src/boot/loader.asm:34–43`). It is linked at address 0. It runs only when it is the image at physical 0. In this ROM the smoke image occupies physical 0, so this copy does not run on first power. After the smoke banner matches `docs/bench/first-burn.md`, a later session can program this file at device address 0. That program replaces the smoke image. It is a different burn.

The loader file has four parts. The directory records them as slices. A slice is not a second copy. It names bytes that already sit in the loader slot. `app0` is the one exception, below.

| Slice | ROM offset | Length | What it is |
| --- | --- | --- | --- |
| `ldsys` | `0x10000` | payload of `sys_image` | `sys_image` through `sys_image_end`. The loader copies this to RAM at `BBR = 0x80` (`src/boot/loader.asm:289–297`). |
| `ldapp` | follows `ldsys` | payload of `app_image` | `app_image` through `app_image_end`. The loader copies this to RAM at `BBR = 0x90` (`src/boot/loader.asm:298–306`). |
| `hole` | follows `ldapp` | bytes up to `loader_main` | `0x00` from `app_image_end` to `loader_main`. The stitch (`rom/pack.py:179–181`). |
| `copier` | `0x1F000` | through `ca1_end` | `loader_main` through `ca1_end`. Common Area 1, the copier (`src/boot/loader.asm:273–280`). |

`sys_image` is 0, `app_image` follows `sys_image_end`, and `loader_main` is `0xF000` (`rom/pack.py:157–169`). The packer reads those addresses from `build/images/boot-loader/loader.map`. A map that moves them fails the build instead of packing a stale offset.

`ldsys` is the system payload this loader checksums. It is not the shipped system image. The 16-bit sum of `ldsys` is `0x8132` and the 16-bit sum of `ldapp` is `0x0E9C`. Those are the `SYS` and `APP` fields of the loader banner (`tests/README.md`, boot-loader). The sum is the loop in `src/boot/loader.asm:498–512`: add each byte into a 16-bit total.

## System image — `system` at `0x20000`

`build/images/system/system.bin`, 65536 bytes, filling `0x20000`–`0x2FFFF`. This is the landed machine (`README.md`, what ships). The file is the whole 64 KB image `tools/z88dk_link.py` writes. There is no `0xFF` pad inside it. Its internal holes are the zeros of that image.

Why this slot: one ROM file carries the full machine the chain landed. Reset does not fetch `0x20000`. The current loader does not copy this file. It copies `ldsys`. Burning the system image at device address 0 is a later session, and that burn replaces the smoke image. First power does not do it.

`src/kernel/z180.inc` is not `src/boot/z180.inc`. The two-wait edit in `docs/bench/first-burn.md:60–91` changes the smoke image and the loader, because both include `src/boot/z180.inc` (`src/boot/loader.asm`, `src/boot/Makefile`). It does not change this region.

## App images — `app0`, `app1`, `app2`

`app0` at `0x30000` is the 51 bytes of `app_image`, then `0xFF` through `0x3FFFF`. The 51 bytes are the same bytes as `ldapp` (`rom/pack.py:187`, `rom/pack.py:195`). The slot exists so that payload has its own offset and its own checksum, and so a later image can be written at `0x30000` without rewriting the copier. The landed loader does not read `0x30000`. It reads `ldapp` inside its own file. The 16-bit sums match: both are `0x0E9C`.

`app1` at `0x40000` and `app2` at `0x50000` are erased slots, 65536 bytes of `0xFF` each. The tree builds one application payload. User banks `BBR = 0xA0` and `BBR = 0xB0` (`src/kernel/z180.inc:77–78`) have no separate flash image. The two consoles in the shipped system are task bodies inside the system image (`README.md`, migration note). An empty slot is the place a later binary goes. Until then the bytes are the erased state, written by the packer as padding (`rom/pack.py:196–197`).

## Padding — `pad` at `0x60000`

`0x60000`–`0x6FFFF` is 65536 bytes of `0xFF` (`rom/pack.py:198`). No landed image is stored here. The same `0xFF` fills the tail of `loader` after byte `0xF69B` and the tail of `app0` after byte `0x33`.

A 16-bit sum of 65536 identical bytes is 0, because `65536 * 0xFF = 0xFF0000`. `sum16` of `app1`, `app2`, and `pad` is `0x0000` and does not show that the slot is erased. The 32-bit span sum does: `0x00FF0000`. The check compares the bytes to `0xFF` (`rom/pack.py:340–341`).

## Checksums — directory at `0x70000`

The last 64 KB is the directory, then `0xFF`. Magic is the eight bytes `SC131ROM` at file offset `0x70000` (`rom/pack.py:217`, `rom/pack.py:217–232`). The header and the records are little-endian. Unused header bytes are `0x00`. Bytes after the last record, through `0x7FFFF`, are `0xFF`.

Header, 64 bytes at `0x70000`:

| Offset | Type | Value |
| --- | --- | --- |
| `0x00` | 8 bytes | `SC131ROM` |
| `0x08` | uint16 | version `1` |
| `0x0A` | uint16 | header length `64` |
| `0x0C` | uint16 | record length `48` |
| `0x0E` | uint16 | record count `11` |
| `0x10` | uint32 | `0x00080000` |
| `0x14` | uint32 | directory offset `0x00070000` |
| `0x18` | uint32 | directory span `0x00010000` |
| `0x1C` | uint32 | `body_sum32` |
| `0x20` | 32 bytes | `0x00` |

Each record is 48 bytes, starting at `0x70040`:

| Offset | Type | Meaning |
| --- | --- | --- |
| `0x00` | 8 bytes | name, ASCII, NUL padded |
| `0x08` | uint8 | `1` span, `2` slice |
| `0x09` | 3 bytes | `0x00` |
| `0x0C` | uint32 | file offset |
| `0x10` | uint32 | span, or 0 for a slice |
| `0x14` | uint32 | payload length |
| `0x18` | uint16 | `sum16` of the payload |
| `0x1A` | uint16 | `0x00` |
| `0x1C` | uint32 | `sum32` of the payload |
| `0x20` | uint32 | `sum32` of the whole span, or 0 for a slice |
| `0x24` | 12 bytes | `0x00` |

`sum16` is the loader's checksum (`rom/pack.py`, `src/boot/loader.asm:498–512`). `sum32` is the same addition held in 32 bits, so a 64 KB span does not wrap. `body_sum32` is the 32-bit sum of the file with `0x70000`–`0x7FFFF` read as `0xFF` (`rom/pack.py:206–207`). The directory's own bytes are not in that sum. The SHA-256 below is of the finished file, directory included. It is not stored in the image.

A span's payload is the first `payload` bytes of its slot. The rest of the slot is `0xFF`. A slice has span 0 and names bytes inside the loader payload.

`tests/rom/check.sh` rebuilds the file twice from clean build directories and requires both results to match `rom/sc131.bin` and this table.

## Record block

`make rom-check` fails if this block is not the block `rom/pack.py` prints for the image it just built.

<!-- BEGIN ROM RECORDS -->
| Region | Offset | Span | Payload | Sum16 | Sum32 | Span sum32 | Kind | Source |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| reset | 0x00000 | 0x10000 | 0x10000 | 0x0FF3 | 0x00020FF3 | 0x00020FF3 | span | build/images/boot-smoke/smoke.bin |
| loader | 0x10000 | 0x10000 | 0x0F69B | 0x9720 | 0x00029720 | 0x000BF2BB | span | build/images/boot-loader/loader.bin |
| system | 0x20000 | 0x10000 | 0x10000 | 0x66A1 | 0x001D66A1 | 0x001D66A1 | span | build/images/system/system.bin |
| app0 | 0x30000 | 0x10000 | 0x00033 | 0x0EA2 | 0x00000EA2 | 0x00FEDBD5 | span | build/images/boot-loader/loader.bin app_image |
| app1 | 0x40000 | 0x10000 | 0x00000 | 0x0000 | 0x00000000 | 0x00FF0000 | span | erased 0xFF |
| app2 | 0x50000 | 0x10000 | 0x00000 | 0x0000 | 0x00000000 | 0x00FF0000 | span | erased 0xFF |
| pad | 0x60000 | 0x10000 | 0x00000 | 0x0000 | 0x00000000 | 0x00FF0000 | span | erased 0xFF |
| ldsys | 0x10000 | 0x00000 | 0x01004 | 0x8236 | 0x00008236 | 0x00000000 | slice | build/images/boot-loader/loader.bin sys_image |
| ldapp | 0x11004 | 0x00000 | 0x00033 | 0x0EA2 | 0x00000EA2 | 0x00000000 | slice | build/images/boot-loader/loader.bin app_image |
| hole | 0x11037 | 0x00000 | 0x0DFC9 | 0x0000 | 0x00000000 | 0x00000000 | slice | section_image zero fill |
| copier | 0x1F000 | 0x00000 | 0x0069B | 0x0648 | 0x00020648 | 0x00000000 | slice | build/images/boot-loader/loader.bin loader_main |
| body_sum32 | 0x05264524 |
| sha256 | ff751aa41c2193d3eaa0a5cc99747a6b1310b75ca323e43a3e64573fe39ce246 |
<!-- END ROM RECORDS -->

## What is not in the ROM

The kernel-switch, kernel-interrupt, kernel-tick, io-console, io-personality, and storage-disk stages are host proofs. Each of those images is 64 KB. Ten 64 KB images do not fit in 512 KB. A later image already carries the earlier mechanisms (`README.md`, migration note). The consoles-bank-switch stage is the host proof of console switching, per-bank drive maps, and one-bank relog. It is not packed into `rom/sc131.bin`. The socket image keeps the reset image, the loader, the one application payload, and the shipped system machine.

## Rebuild

From the repository root, with `z88dk-z80asm` on `PATH` and the trees in `docs/architecture/reuse.md`:

```
make rom
make rom-check
```

`make rom` writes `rom/sc131.bin`. `make rom-check` is the byte-identical rebuild. Its last line is `PASS`. `BUILD_ROOT` selects the build directory; the rebuilds land under `build/rom/`, which is gitignored. The check refuses a ROM whose directory, padding, or record block disagrees with the images it just assembled.
