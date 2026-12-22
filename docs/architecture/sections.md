# Sections

The operating image is the product link of `src/kernel/system.asm`. The shell bank is `BBR` `0xF0`. Common RAM is logical `0xF000` to `0xFFFF`.

## Shell bank

Address 0 is `JP shell_trap` after `proof_main`. `bss_bank0` is the kernel data at `0x0200`. It holds the four ready lists, the task control blocks, the port words, and the disk queue. `proof_main` clears that block through `0x03FF`.

`code_bank0` is linked at `0x1000`. The running bank does not keep those linked bytes below `0x2000`. From `0x0400` through `0x1FFF` the bank holds the boot ROM and `planload`. Bank code starts at `0x2000`.

That code is the shell (`shell_task`), the disk thread, `install_bank`, `dma_span`, `idle_task`, the console waiter chains, and `nu_decision`.

`code_lib` follows `code_bank0`. It is the mini-FAT code. That code mounts a volume, creates a directory, deletes a directory, and counts free space. `bss_compiler` follows `code_lib` and holds the FAT workspace. The ends move. Read `__code_lib_head` and `__bss_compiler_tail` in `build/images/product/system.map`. The pack must end at or before `0xE100`.

`rodata_lib` is the CCP at `0xE000`. It ends at `0xE900`.

`code_bdos` is the BDOS stub at `0xE900`. It is `0x700` bytes and ends at `0xF000`. The stub begins with six serial bytes. The standard entry is `_cpm_bdos_fbase` at `0xE906`.

`code_reset` is `start` at address 0 of the linked image. The running shell bank does not keep it. Reset enters the boot ROM. `planload` jumps to `proof_main`.

## Common RAM

`code_common` starts at `0xF000`. It holds the ASCI driver, interrupt entry, `serve`, `task_resume`, `proof_main`, `flash_enter`, `__Exit`, `tick_count`, and the BIOS call bodies. `common_code_end` must stay at or before `0xFB80`. The link rejects a build when the label is above that address. In the current map the label is `0xFB7C`, so 4 bytes remain before the rings. The hole at `0xFC80` holds `alv_gen`, the eight-byte `port_cache`, and the in-bank bodies that must run with the client bank mapped.

| Section | Origin | Bytes |
| --- | --- | --- |
| `data_asci0_rx` | `0xFB80` | 128 |
| `data_asci0_tx` | `0xFC00` | 128 |
| hole | `0xFC80` | `alv_gen`, `port_cache`, and the in-bank bodies, through `0xFCFF` |
| `data_asci1_rx` | `0xFD00` | 256 |
| `data_asci1_tx` | `0xFE00` | 128 |

`code_bios` starts at `0xFF00`. The jump table runs through `0xFF32`. `cpm_bios_wboot` is `0xFF03`. The warm-boot tail follows the table and stops before the canary at `0xFF5F`. The call bodies are in `code_common`.

`data_canary` is one byte at `0xFF5F`. The value is `0x5A`. The kernel stack is `0xFF60` through `0xFFDF`. `STACK_TOP` is `0xFFE0`.

`code_vectors` starts at `0xFFE0` and ends at `0x10000`. `I` is `0xFF`. `IL` is `0xE0`. PRT0 is at `0xFFE4`. ASCI0 is at `0xFFEE`. ASCI1 is at `0xFFF0`.
