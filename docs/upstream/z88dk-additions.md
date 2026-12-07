# Additions for +scz180

The microkernel links published z88dk sources and does not patch that tree. Each item below is a gap +scz180 cannot fill. Every proposed symbol is opt-in. Leaving it undefined keeps the bytes an existing +scz180 program links today.

The product targets are the Small Computer Workshop boards in `docs/architecture/targets.md`. YAZ180 is not a target. The published +yaz180 preamble appears below only because this image does not link it. The running proofs stay on the SC131. They use the +scz180 CSI/O driver. The link list for classic minifat is `libsrc/classic/minifat/minifat.lst`.

## What this tree links

`tools/z88dk_link.py` passes these files to `z88dk-z80asm -mz180`. Paths are under `/home/phillip/src/z88dk`.

disk-filesystem:

- `libsrc/classic/minifat/fat_bss.asm`
- `libsrc/classic/minifat/z80/fatfs.asm`
- `libsrc/classic/minifat/z80/fat_mount.asm`
- `libsrc/classic/minifat/z80/dir_find.asm`
- `libsrc/classic/minifat/z80/fat_dir_open.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_read_byte.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_write_byte.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_read_block.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_write_block.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_clock.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_cs_lower.asm`
- `libsrc/target/scz180/device/csio/z180/csio_sd_cs_raise.asm`
- `libsrc/l/util/8-8080/l_mirror.asm`

The shipped system links the minifat subset the BDOS calls, and not the CSI/O files:

- `libsrc/classic/minifat/fat_bss.asm`
- `libsrc/classic/minifat/z80/fatfs.asm`
- `libsrc/classic/minifat/z80/fat_mount.asm`
- `libsrc/classic/minifat/z80/dir_create.asm`
- `libsrc/classic/minifat/z80/dir_zap.asm`
- `libsrc/classic/minifat/z80/fat_getfree.asm`

`z80asm -b` writes one binary per `ORG`, including when the next `ORG` begins at the previous tail, and a zero-length combined file once a second `ORG` exists. A section with no `ORG` is appended to the previous `ORG` file. `tools/section_image.py` copies those files to the addresses the sections already have and zero-fills the holes. It does not assign an origin. `tools/z88dk_link.py` no longer writes `place.asm`. `proof.asm` is linked first and introduces `code_lib`, `code_driver`, `code_clib`, `code_l`, and `bss_compiler` with no `ORG`, so the published objects pack after `code_bank0`. Two assembler passes remain, because `disk.asm` loads `FAT_BSS_BYTES` and that immediate is `__bss_compiler_size - 1`. The size is the same on both passes. That stitch, and that second pass, are the linker steps the section model does not replace. The per-image table is `docs/architecture/sections.md`.

The ASCI bodies are still copied by each case's `tools/adapt/*.py`, because of `asci-rx-wake`, `asci-isr-return`, and `asci-buffer-org`. The page-zero template is still copied because of `page0-reset-push`. The startup blocks in `src/boot/smoke.asm` and `src/boot/loader.asm` are still written out because of `preamble-mmu`, `preamble-timer`, and `preamble-device-init`.

These two preambles are the files those three gaps name. They are not linked:

- `libsrc/target/scz180/crt_preamble.asm`
- `libsrc/target/yaz180/crt_preamble.asm`

The page-zero file that is copied, not linked, is `lib/crt/newlib/crt_page_zero_z180.inc`.

The CPM-IDE disk ROM (`common/cpm22bdos.asm`) is a personality source. z88dk minifat is what that ROM calls. Keeping the ROM extract is not a z88dk omission.

`fat_bss.asm` publishes `_fat_bss_tail` only when `FAT_BSS_ORG` is set. This image does not set it. The link reads `__bss_compiler_size` from the map and passes `FAT_BSS_BYTES` as that size minus one. That is the linker's own section size.

## preamble-mmu

Files:

- `libsrc/target/scz180/crt_preamble.asm` (`ld a,$E0` / `out0 (CBAR),a`, then `ld a,$F0` / `out0 (CBR),a`, then `ld a,$00` / `out0 (BBR),a`)
- `libsrc/target/yaz180/crt_preamble.asm` (`ld a,$F0` / `out0 (CBAR),a`, then `ld a,$00` / `out0 (CBR),a`, then `ld a,$00` / `out0 (BBR),a`)

Both files are wrapped in `IF !(__page_zero_present)` and `SECTION code_crt_init`, so a flat `ORG` image cannot `INCLUDE` them.

Current behavior. +scz180 writes `CBAR = $E0` (common from `$E000`), `CBR = $F0`, `BBR = $00`. +yaz180 writes `CBAR = $F0` (common from `$F000`), `CBR = $00`, `BBR = $00`, and the `BBR` write is in the same block as `CBAR` with no way to skip it. The SC131 kernel needs `CBAR = $F0`, `CBR = $F0` (common at physical `$FF000`), and `BBR` left at the reset value until the loader's `bbr_commit`.

Needed behavior. Three opt-in constants, each `IFNDEF`, defaulting to the literal that file writes today:

- `__CRT_CBAR` default `$E0` on +scz180 and `$F0` on +yaz180
- `__CRT_CBR` default `$F0` on +scz180 and `$00` on +yaz180
- `__CRT_BBR` default `$00` on both
- `__CRT_SKIP_BBR_INIT` default 0. When it is 1, the preamble does not write `BBR`.

The `out0` instructions stay. Only the loaded immediate changes, and only when the program defines the symbol.

Safe for existing users. A program that does not define the symbols still assembles the same three `ld a,imm` bytes. `__CRT_SKIP_BBR_INIT` defaults off, so `BBR` is still written.

## preamble-timer

Files: the same two preambles. The reload is:

```
ld hl,__CPU_CLOCK/__CPU_TIMER_SCALE/__CLOCKS_PER_SECOND-1
```

`__CLOCKS_PER_SECOND` is a `defc` in the generated public header, not an `IFNDEF`. On +scz180 (`config_scz180_public.inc`) `__CPU_CLOCK` is 18432000 and `__CLOCKS_PER_SECOND` is 50, so the reload is 18431. On +yaz180 (`config_yaz180_public.inc`) `__CPU_CLOCK` is 36864000 and `__CLOCKS_PER_SECOND` is 256, so the reload is 7199. A `-D__CLOCKS_PER_SECOND=256` on the +scz180 command line does not override the later `defc`. The preamble then always enables the PRT (`TCR_TIE0|TCR_TDE0`).

Needed behavior. An opt-in `__CRT_TIMER_RELOAD`. When it is undefined, `defc` it to the formula above. The `ld hl` uses that symbol. Default output is the reload each target computes today. The SC131 kernel passes 7199 (PHI 36.864 MHz, divide 20, 256 Hz).

Safe for existing users. Undefined, the expression is the one already in the file. Defined, only that program's reload changes.

## preamble-device-init

Files: the same two preambles. After the timer they always enable PRT0 and call both `asm_asci0_init` and `asm_asci1_init`, still inside `IF !(__page_zero_present)`.

Needed behavior. `__CRT_INIT_PRT` and `__CRT_INIT_ASCI`, each defaulting to 1. When a symbol is 0, that preamble skips the matching instructions. The kernel's own images bring the timer and the ports up after the common area is in place.

Safe for existing users. Both default to 1, so the calls and the `TCR` write stay in every program that does not define them.

## asci1-init-baud

File: `libsrc/target/scz180/device/asci/z180/asm_asci1_init.asm`.

Current behavior. The header comment says BAUD = 115200 8n1. The `CNTLB1` write is `CNTLB1_PS|CNTLB1_DR|CNTLB1_SS_DIV_2`, which is `0x29`. The instruction comment says 9600 (`36864000 / 30 / 2 / 64`). `asm_asci0_init` writes `SS_DIV_2` alone (`0x01`), which is 115200 at PHI 36.864 MHz.

Needed behavior. Leave the shipped init alone. A program that calls `asm_asci1_init` and never touches `CNTLB1` stays at 9600. This kernel wants 115200 on both ports, so after every `call asm_asci1_init` it executes `ld a,0x01` / `out0 (CNTLB1),a`. The host checks require `CNTLB1=01`. The frame on both ports is `asci-frame-8n2`, not this baud overwrite.

Safe for existing users. The published routine's bytes do not change. Only this tree's images overwrite the port after the call. Changing the shipped init to `0x01` would move every current +scz180 program that uses ASCI1.

## asci-frame-8n2

Files:

- `libsrc/target/scz180/device/asci/z180/asm_asci0_init.asm`
- `libsrc/target/scz180/device/asci/z180/asm_asci1_init.asm`

Current behavior. Both inits write `CNTLAx_RE|CNTLAx_TE|CNTLAx_MODE_8N1`. `CNTLA0_MODE_8N1` and `CNTLA1_MODE_8N1` are `0x04` in `config_scz180_public.inc`. The header comment says 8n1. `asm_asci0_init` writes `CNTLB0_SS_DIV_2` (`0x01`). At PHI 36.864 MHz that divisor is 115200: `36864000 / 10 / 2 / 16`. PS = 0 selects `/10`, `SS_DIV_2` selects `/2`, DR = 0 selects `/16`.

Needed behavior. This board's console and second port are 115200 8N2. Leave the shipped files 8N1. The adapt scripts pin `CNTLA0_MODE_8N2` and `CNTLA1_MODE_8N2` (`0x05`) and rewrite the copied init so the `ld a` uses `MODE_8N2`. `tools/adapt/bank_loader.py` does the same rewrite on the ASCI0 init it copies. The boot, kernel-interrupt, and kernel-tick stages write `0x05` from their own headers. The bit clock is unchanged: `CNTLB` stays `0x01` on both channels, and the ASCI1 overwrite in `asci1-init-baud` stays.

8N2 is one start bit, eight data bits, no parity, and two stop bits. That is 11 bit times:

```
3520 = 36864000 / 115200 * 11
```

8N1 was 10 bit times, 3200 T-states. 3520 is `CHAR_T` and the host model's injection interval. `CNTLA` with receive and transmit enabled and this mode is `0x65` (`0x40|0x20|0x05`). The host checks require `CNTLA=65`.

Safe for existing users. The published init bytes do not change. Only a program built by these adapt scripts, or the three headers above, programs 8N2.

## page0-reset-push

File: `lib/crt/newlib/crt_page_zero_z180.inc`. The reset handler begins with `push af`.

Current behavior. That push stores through logical `$FFFE`. On the SC131, `CBR` is still 0 at reset, so logical `$FFFE` is flash.

Needed behavior. `__PAGE0_SKIP_RESET_PUSH`, default 0. When it is 1, the template omits that one `push af`. The rest of the page, including the trap path, stays.

The local adapter also replaces the NMI `jp l_retn` with `retn` at `0x0066` (`tools/adapt/bank_loader.py`). A `nop` fills the third byte so later addresses stay put. The published template keeps `jp l_retn`. `RETN` copies IFF2 to IFF1. That rewrite is local. It is not an upstream symbol.

Safe for existing users. Default 0 keeps the push. Only a program that defines the symbol loses that store. `tools/adapt/bank_loader.py` is the workaround and cites this id.

## asci-rx-wake

Files:

- `libsrc/target/scz180/device/asci/z180/asm_asci0_interrupt.asm`
- `libsrc/target/scz180/device/asci/z180/asm_asci1_interrupt.asm`

Current behavior. After `inc (hl)` on the Rx count (`atomically increment Rx buffer count`) the handler continues with the full-threshold check. There is no hook a nucleus can use to see that a byte landed.

Needed behavior. Under `IFNDEF __ASCI_RX_WAKE`, assemble nothing extra. When `__ASCI_RX_WAKE` is 1, store a 1 to `asci0_rx_wake` or `asci1_rx_wake` at that point. The symbols are the program's. The driver does not define them.

Safe for existing users. The default adds no instruction, so the interrupt timing of a program that does not define the symbol is unchanged.

## asci-isr-return

Files: the same two interrupt sources. The epilogue is `ei` / `ret`.

Current behavior. The handler returns with interrupts enabled. This nucleus owns the IM2 return and needs the body to end in `ret` so the entry that called the top half can `reti`.

Needed behavior. `__ASCI_ISR_NAKED_RET`, default 0. When it is 1, the epilogue is `ret` only. Default remains `ei` / `ret`.

Safe for existing users. Default 0 keeps both instructions. A program that sets the symbol is asking for the shorter epilogue.

## asci-buffer-org

Files:

- `libsrc/target/scz180/device/asci/z180/__asci0_data_Rx.asm`
- `libsrc/target/scz180/device/asci/z180/__asci0_data_Tx.asm`
- `libsrc/target/scz180/device/asci/z180/__asci1_data_Rx.asm`
- `libsrc/target/scz180/device/asci/z180/__asci1_data_Tx.asm`

Current behavior. The rings are `defs` in `SECTION data_align_256` (or a smaller align section). There is no origin hook. This image needs `asci0RxBuffer` at `$F000`, `asci0TxBuffer` at `$F100`, `asci1RxBuffer` at `$F200`, and `asci1TxBuffer` at `$F300`.

Needed behavior. Optional `__ASCI0_RX_ORG`, `__ASCI0_TX_ORG`, `__ASCI1_RX_ORG`, and `__ASCI1_TX_ORG`. When a symbol is undefined, the ring stays in its align section. When it is defined, that ring is a `SECTION` with `ORG` at the given address. The control bytes (`asci0RxCount` and the rest) stay in `data_driver`.

Safe for existing users. Undefined, placement is the align section those programs already link. Defined, only that program's rings move.

The remaining ASCI copy in the io-console, io-personality, and storage-disk stages and the shipped system cites `asci-rx-wake`, `asci-isr-return`, and `asci-buffer-org` together. Separate modules would also remove the ASCI1 putc label prefix, which exists only because both ports are concatenated into one module.

## asci-rx-pair

Files: `asm_asci0_interrupt.asm` and `asm_asci1_interrupt.asm`. The receive path is `in0 STAT`, `tst RDRF`, then later `in0 RDR`, with no `di` / `ei` between them. The epilogue is the only enable.

Current behavior. A nested entry between the status test and the data read consumes the byte. The whole service running with IFF clear also works, and it is what a hardware acknowledge already provides, but a `di` across that whole service is longer than the host poll. z88dk-ticks consumes a poll that lands while IFF is clear. On the cpm proof that costs about 1100 states.

Needed behavior. Hold IFF clear from the status read through `in0 RDR`. Enable once the byte is in L. The branch that finds no byte lands on the transmit label, and that label enables first, so the status byte is still in A. The FIFO recheck disables again, because the byte path has enabled. `ei` stays after the committing `in0`: z88dk-ticks can strike the next instruction, and the byte has to be in a register before that. The four `tools/adapt/*.py` scripts insert this. The storage-disk stage and the shipped system skip the entry `di` because `serve` is called with IFF already clear. The recheck `di` stays.

Safe for existing users. This is applied only by those adapt scripts. The shipped driver is unchanged.

The shipped system image then drops the transmit-label enable.
`tools/tx_nest.py` does that after the receive-order pass.
An enable there re-enters before the byte is sent.
Each re-entry pushes a kernel frame.

## asci-tx-publish

Files: `asm_asci0_putc.asm` and `asm_asci1_putc.asm` in the same directory. The buffer path is `di` / `inc (hl)` on `TxCount` / `ld hl,(TxIn)` / `ei` / `ld (hl),a`.

Current behavior. The count becomes visible before the byte is stored. A TX interrupt with TIE already set reads that slot and transmits whatever is still there.

Needed behavior. Store the byte and advance `TxIn` first. Then `inc (hl)` on the count. That increment is the publish. It is one instruction, and the ISR's `dec (hl)` is one instruction, so the two do not tear each other and the pair does not need `di` / `ei`. The immediate-TX path stays `di` / status / `out` / `ei` / `ret`, and the TIE arm stays `di` / read-modify-write / `out` / `ei` / `ret`. Those are multi-instruction updates of a register the ISR also writes. `ei` stays after the `out`: z88dk-ticks can strike the instruction after `ei`, and striking before the `out` double-transmits or loses the TIE bit. That window is one `out` longer than the hardware minimum.

The four `tools/adapt/*.py` scripts apply this reorder when they copy putc. `getc` is left as shipped. It decrements `RxCount` before reading the byte. The ISR refuses a store at `count >= SIZE-1`, so one slot stays empty and that read is not the slot the ISR writes. `RxOut` is private to the consumer. The pointer load inside the `di` is longer than a lone `dec (hl)`; it is not a stale publish.

## diskio-bounded-wait

File: `/home/phillip/src/z88dk-libraries/diskio_sd/source/diskio_sd.c`. It is not in the z88dk tree. `wait_ready` is `while(true)`, and the deadlines are `endTime += 200` (4 seconds at a 20 ms HBIOS tick) and `endTime += 50` (1 second).

Current behavior. A missing card spins. The tick source is HBIOS. This nucleus counts a 256 Hz PRT, and a miss must return `STA_NODISK` (`0x02`).

Needed behavior. An opt-in deadline. Default stays the current loop and the current `endTime` adds, so HBIOS callers do not change. When the program defines a tick source and the two limits, `wait_ready` returns after that many ticks with `STA_NODISK`. An assembly entry with the same contract is enough; this image does not compile the C file.

Safe for existing users. The new arguments are off unless the program asks. The HBIOS loop and the 200/50 adds remain the default.

Workaround: `tests/storage/disk/image/sdtime.asm` and `tests/storage/disk/image/sdconst.inc` (1024 and 256 PRT ticks, `ERR_CARD_REMOVED = 0x02`). The build does not write a patched `diskio_sd.c`.

## minifat-no-mkfs

File: `libsrc/classic/minifat/mini-fat.md`. It says `f_mkfs`, `f_fdisk`, and `f_setcp` stay outside the library. There is no host tool that writes a FAT image.

Current behavior. A program can mount and walk a volume. Nothing in the library builds the volume image the host proof mounts.

Needed behavior. An additive host tool, or an `f_mkfs` that is not linked unless the program names it. The existing `f_*` objects and `fatfs.asm` stay as they are.

Safe for existing users. A new tool or a new file does not change a program that does not link it. No current `f_*` contract changes.

Workaround: `tests/fixtures/mkfat_disk.py` and `tests/fixtures/mkfat_system.py` write the FAT16 image the proofs mount.
