# Solution report

The source of truth for the product map is `src/kernel/z180.inc`. The shell is `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. CP/M clients 0 to 6 are `BBR` `0x80` through `0xE0`. User banks are 1 to 7. Link addresses live in `build/images/product/system.map`. Copy a symbol from that file when a number is required. The address tables below this note are a snapshot. Where they name the shell as bank `0x80`, or banks 1 to 7 as `0x90` to `0xF0`, they disagree with `z180.inc` and they are wrong.

The seated chip is the burn recorded in `docs/bench/board-test.md`. This report is not that burn.

## What the image contains

The product is one kernel. The kernel code lives in common RAM. The kernel has no private RAM bank. The shell is the client at `BBR` `0xF0`. CCP and BDOS are one image. The `cpm` command copies that image into a free client bank, starts the CCP, and returns to the shell prompt.

Common RAM is physical `0xFF000` to `0xFFFFF`. Logical address `0xF000` in every bank is this window. Ready lists and task controls are not in that window. They sit at `0x0200` in the shell bank. Common code maps `BBR` `0xF0` before it reads them.

The shell bank holds yash, the disk thread, minifat, the SD driver, and the list walker. A client bank cannot fetch those bytes. A client reaches the card with `FN_DISK`. The disk thread runs in bank `0xF0`. The shell takes `FN_DLOCK` around its own card commands.

The four ASCI rings also sit in common RAM, at `0xFB00` to `0xFE7F`. An interrupt can store a byte without a change of `BBR`.

Bank 0 is not a CP/M bank. `cpm 0` prints `Bank 0 refused`. Banks 1 to 7 use `BBR` `0x80` to `0xE0`. Client 0 is bank 1. The task PC is the CCP.

## Diagrams

[Physical flash and RAM](solution-physical.svg)

[Shell bank 0xF0](solution-shell-bank.svg)

[Common RAM](solution-common.svg)

[Client bank](solution-client.svg)

[Boot and command flow](solution-boot.svg)

[ROM source and copy stage](solution-rom.svg)

[Syscall and interrupt flow](solution-syscall.svg)

## Control flow

Reset fetches the boot ROM at physical 0. Interrupts are off. A valid header at 0x1000 jumps to planload. planload copies the kernel to common RAM and the shell page to bank `0xF0`. It sets interrupt mode 2, I to 0xFF, and IL to 0xE0. It jumps to `proof_main`. The address is the symbol in `build/images/product/system.map`.

`proof_main` stores the kernel canary and starts PRT0. The reload value is 7199, so the tick is 256 Hz. It enables interrupts and copies flash BBR 0, for 0xF000 bytes, into the shell bank. ASCI0 and ASCI1 then start at 115200 8N2. The path disables interrupts, plants the shell page-zero jump, builds the ready lists, and frames the disk task, idle, and the shell. All three use bank `0xF0`. ASCI0 is bound to the shell. ASCI1 is unbound.

The disk task starts at `disk_thread` and does not mount. `shell_bind` sets the shell PC to `shell_task` and marks it ready. `nu_decision` then runs the shell.

yash prints the banner and the `>` prompt. `getc` calls `FN_CONIN` and blocks when the ring is empty. The disk thread and any client can run during that wait. A line ends on CR or LF. `dispatch` selects the command.

`cpm` calls `ccp_client`. The first `FN_CLIENT` copies the CCP and returns to the shell. A second `FN_CLIENT` of that same bank returns busy because the slot is held. The shell does not call `FN_RELEASE`. `client_load` reads the CCP image for 0x1000 bytes. `plant_page0` writes the warm jump and the BDOS jump. The client runs because the shell is blocked in `FN_CONIN`, not because the shell gave up the machine.

A BDOS disk function calls `disk_go`. That routine leaves interrupts enabled, stages the FCB, and calls `FN_DISK`. The disk thread is blocked in `FN_ACCEPT` until that call, unless the shell holds the card with `FN_DLOCK`. It then does the FAT and SD work with interrupts on. `__Exit` disables interrupts, sets CBR to 0xF0, and jumps to `client_exit`. `client_exit` drops that client's port. The shell is already in its command loop.

`flash` disables interrupts, sets BBR to 0 and CBR to 0xF0, and jumps to ROM 0x0003. The kernel holds only that trampoline. `burn_enter` at 0x00C3 copies its 4 KB sector to physical 0x80000 and continues from that RAM. A finished program cold-boots through `fl_reset`. Cold boot does not take the burner path. `xget` stays in the shell bank.

## Initial boot

Cold boot fetches flash until `planload`. Reset reads physical address 0. That instruction is `jp boot_main`. Interrupts are off. `boot_main` sets the clock and the MMU before the jump to 0x1000. CBAR is 0xF0, CBR is 0xF0, and BBR is 0. ICR, the clock doubler, and the wait states are programmed there.

The stack pointer is 0xFF00. `boot_main` calls `check_flash`. A matching header at flash 0x1000 returns with carry set. `boot_main` then jumps to 0x1000.

Address 0x1000 is `planload`. It runs from flash. Its first instruction jumps to `plan_start`. `plan_start` leaves interrupts off. It does not use a stack. It starts two DMA copies.

The kernel source is flash 0x0F000. The destination is physical 0xFF000. The length is 0x1000 bytes. `plan_kern` waits until that DMA ends. Common RAM then holds the kernel. `proof_main` is inside that copy. Its address is the symbol in `build/images/product/system.map`.

The shell source is flash 0x10000. The destination is physical 0xF0000. The length is 0xF000 bytes, so the copy stops at 0xFEFFF. A 64 KB copy would write the kernel at 0xFF000. `plan_shell` waits until that DMA ends. Bank `0xF0` then holds the linked product image. Logical 0xF000 in that bank stays hidden by common RAM.

`planload` sets I to 0xFF and IL to 0xE0. It selects interrupt mode 2. The jump enters `proof_main`. That fetch uses common RAM. The boot ROM and planload remain in flash. Address 0x0003 is not on this path.

`proof_main` writes the canary at 0xFF5D. It sets SP to 0xFFDE and starts PRT0. The reload value is 7199. The tick is 256 Hz. `install_ei` then enables interrupts and calls `install_bank` with `BBR` `0xF0`. BBR is still 0 for that call, so the routine fetches from flash. It copies logical address 0 for 0xF000 bytes into the shell bank. The copy stops at 0xF000. The ASCI rings sit above that address. The copy does not replace them.

That copy also writes the boot ROM over shell addresses 0x0000 to 0x0FFF, and planload over 0x1000 to 0x1FFF. Cold boot never calls `shell_main`. Kernel list storage at 0x0200 is inside this overwrite. `proof_main` then disables interrupts, maps `BBR` `0xF0`, clears that block, and plants the shell page-zero jump. A set ITC bit 7 kills the shell. A clear bit restarts the command loop.

`proof_main` calls `asm_asci0_init` and `asm_asci1_init` in common RAM. Both ports run at 115200 8N2. NMI is not handled. Address 0x0066 is inside the 36-byte default FCB. The product does not write that address.

The disk, idle, and shell frames all use bank `0xF0`. ASCI0 is bound to the shell. ASCI1 is unbound. `nu_decision` selects the shell. `shell_task` prints the banner and calls `mon_prompt`. The first syscall return enables interrupts. `getc` calls `FN_CONIN` and blocks on an empty ring.

## ROM source of each function

Every later function row uses one row of this table. The flash offset is a byte address in `socket.bin`. Two shell copies hold the same product bytes from 0x2000 to 0xEFFF. The `install_bank` write is the one that remains.

| Final home | Flash source | Stage | What runs there |
| --- | --- | --- | --- |
| Common 0xF000 to 0xFFFF | 0x0F000 to 0x0FFFF | planload kernel DMA, before the jump to `proof_main` | Kernel, ASCI driver, syscall, `proof_main`, serial rings, vectors |
| Shell 0x2000 to 0xEFFF | 0x02000 to 0x0EFFF | Final write is `install_bank`. The same bytes were copied from 0x12000 | yash, disk, minifat, `nu_decision`, and the shell copy of CCP and BDOS |
| Shell 0x0000 to 0x0FFF | 0x00000 to 0x00FFF | `install_bank`, after planload | Boot ROM image. Cold boot already ran the flash original |
| Shell 0x1000 to 0x1FFF | 0x01000 to 0x01FFF | `install_bank`, after planload | planload image. Not the linked `shell_main` |
| Lists 0x0200 to 0x02F6 | Rebuilt in RAM | After `install_bank`, by `list_init`, `build_frame`, and `shell_bind` | Live task controls. The product BSS image does not remain |
| Client 0xE000 to 0xEFFF | 0x0E000 for 0x1000 bytes | `client_load`, when `cpm` runs | CCP and BDOS in that client bank |
| Socket 0x20000 for 0x0F7E bytes | CCP bytes, shorter than 0x1000 | Not copied by boot or by `client_load` | CRC coverage only |

A common-code address is also its flash offset. The planload kernel DMA is its only move. A shell address at or above 0x2000 is also its flash offset. `install_bank` is the final move. The earlier shell page holds that function at flash 0x10000 plus the address. `shell_main` is the exception below 0x2000.

These rows show the rule.

| Function | Runs from | Stage |
| --- | --- | --- |
| `proof_main` | Common RAM. Address in `system.map` | planload kernel DMA |
| `shell_task` | Shell bank `0xF0`. Address in `system.map` | `install_bank` |
| `nu_decision` | Shell bank `0xF0`. Address in `system.map` | `install_bank` |
| `install_bank` | Flash, while BBR is still 0 | Runs in place, then the RAM copy is the same bytes |

FAT BSS arrives with the shell copy. The disk task clears it before the request loop. The ASCI rings are linked in common RAM at 0xFB00, so the shell copy does not hold them. Port init does not replace the rings. The shell, disk, and idle stack addresses are the symbols in `build/images/product/system.map`. The flash CCP at 0x0E000 stays intact.

`client_load` does not read socket 0x20000. It reads BBR 0 at logical 0xE000, which is flash 0x0E000. The shell priority is 3 and the client priority is 1. The first `FN_CLIENT` therefore returns before the client runs.

`__Exit` is in common RAM. Its address is the symbol in `build/images/product/system.map`. The CCP exit clears CBR before that jump, so the first fetches use the flash copy. `__Exit` sets CBR to 0xF0 and BBR to 0. `client_exit` then maps the shell bank `0xF0`, drops that client's port, and continues from that RAM. The shell is already in its command loop.

A host ticks run does not follow this boot. It enters `system-raw.bin` at `start`. `start` copies common with `copy_ca1` and jumps to `proof_main`. It does not execute `boot_main` or `planload`. The list above is the socket path.

## How to read the tables

The byte count is the span to the next symbol. A function with internal labels is split at those labels. A row shorter than the whole routine is one of those pieces. Data fields are listed even when they are shorter than 20 bytes. A function row is present when the span is more than 20 bytes, or when the routine changes boot, scheduling, or the console.

Each later row belongs to one move in the ROM source section. A common address is also its flash offset. The planload kernel DMA copies that row. A shell address at or above 0x2000 is also its flash offset. `install_bank` writes the final copy. The shell page holds the same bytes at flash 0x10000 plus that address.

Interrupts mean the state while that entry runs.

`on` means the caller is a task and the entry does not disable interrupts.

`off` means the entry runs only with interrupts clear, or it disables them and does not enable them.

`off, then on` means the entry disables interrupts and enables them before it leaves.

`short off` means a few instructions around an ASCI status write run with interrupts clear.

The product flash path is the trampoline and it runs with interrupts off. `disk_go` leaves interrupts enabled while it stages the FCB. A disabled 128-byte copy is longer than one ASCI character at 115200. The disk thread then runs with interrupts on.

## Address ranges

| Range | Bank | Contents |
| --- | --- | --- |
| 0x0000 to 0x0FFF | shell, after `install_bank` | Boot ROM copy. Cold boot ran the flash original |
| 0x1000 to 0x1FFF | shell, after `install_bank` | planload copy. Linked `shell_main` does not remain |
| 0x2032 to 0x330B | shell | BDOS disk gate |
| 0x330C to 0x39A1 | shell | Disk thread and drive map |
| 0x3833 to 0x39A1 | shell | BIOS and trap helpers, overlapping the disk map |
| 0x39A2 to 0x4E0A | shell | Host proof bodies, not started at boot |
| 0x4E0B to 0xA04E | shell | yash monitor |
| 0xA04E to 0xA45E | shell | Kernel list walker and `nu_decision` |
| 0xA45E to 0xB7CF | shell | minifat |
| 0xB7CF to 0xBA84 | shell | FAT BSS. `fat_bss_end` is 0xBA84 |
| 0xC000 to 0xDFFF | shell | Free RAM. The product rings are not here |
| 0xE000 to 0xEFFF | shell and each client | CCP and BDOS image. The stub origin is 0xE91E |
| 0xF000 to 0xFA48 | common | Kernel and ASCI driver |
| 0xFB00 to 0xFE7F | common | Four ASCI rings. RX is 256 bytes and TX is 128 bytes |
| 0xFF5D | common | Kernel canary |
| 0xFF5E to 0xFFDE | common | Kernel stack |
| 0xFFE0 to 0xFFFF | common | Interrupt vectors |

The BIOS block and the disk block can share addresses in an old link. Both labels live in the shell bank. That bank is `BBR` `0xF0`. The numbers in the tables below are that old link. Read `build/images/product/system.map`.

## Common code

### Common RAM code

| Address | Bytes | Function | Association | Interrupts | File |
| --- | ---: | --- | --- | --- | --- |
| 0xF018 | 10 | `asm_asci0_interrupt` | asci | off | asci.inc |
| 0xF022 | 47 | `asci0_rx_get` | asci | off | asci.inc |
| 0xF05A | 33 | `asci0_tx_check` | asci | off | asci.inc |
| 0xF092 | 10 | `asm_asci1_interrupt` | asci | off | asci.inc |
| 0xF09C | 32 | `asci1_rx_get` | asci | off | asci.inc |
| 0xF0C5 | 33 | `asci1_tx_check` | asci | off | asci.inc |
| 0xF120 | 23 | `asm_asci1_getc` | asci | on | asci.inc |
| 0xF137 | 21 | `asm_asci0_putc` | asci | short off | asci.inc |
| 0xF14D | 30 | `put_buffer_tx` | asci | short off | asci.inc |
| 0xF17E | 21 | `asm_asci1_putc` | asci | short off | asci.inc |
| 0xF194 | 30 | `asci1_put_buffer_tx` | asci | short off | asci.inc |
| 0xF1C5 | 21 | `asm_asci0_init` | asci | short off | asci.inc |
| 0xF1DA | 21 | `asm_asci1_init` | asci | short off | asci.inc |
| 0xF207 | 10 | `prt0_isr` | kernel | off | nucleus.asm |
| 0xF216 | 5 | `asci0_isr` | kernel | off | nucleus.asm |
| 0xF21B | 3 | `asci1_isr` | kernel | off | nucleus.asm |
| 0xF21E | 23 | `isr_frame` | kernel | off | nucleus.asm |
| 0xF235 | 32 | `syscall` | kernel | off, then on | nucleus.asm |
| 0xF26D | 26 | `task_bbr_system` | kernel | off | nucleus.asm |
| 0xF287 | 28 | `tick_flag` | kernel | off | nucleus.asm |
| 0xF2A3 | 37 | `kmode_entry` | kernel | off | nucleus.asm |
| 0xF2C8 | 29 | `kmode_pop` | kernel | off, then on | nucleus.asm |
| 0xF2EB | 24 | `serve` | kernel | off | nucleus.asm |
| 0xF303 | 4 | `serve0` | kernel | off | nucleus.asm |
| 0xF307 | 4 | `serve1` | kernel | off | nucleus.asm |
| 0xF30B | 33 | `rx_keep` | kernel | off | nucleus.asm |
| 0xF336 | 61 | `svc_dispatch` | kernel | on | nucleus.asm |
| 0xF3AC | 61 | `sys_kill` | kernel | on | nucleus.asm |
| 0xF3FB | 27 | `kill_counted` | kernel | on | nucleus.asm |
| 0xF42B | 143 | `sys_com` | kernel | on | nucleus.asm |
| 0xF4BF | 30 | `sys_done` | kernel | on | nucleus.asm |
| 0xF575 | 9 | `conin_sleep` | kernel | off, then on | nucleus.asm |
| 0xF598 | 21 | `sys_disk` | kernel | on | nucleus.asm |
| 0xF5B2 | 37 | `disk_enq` | kernel | on | nucleus.asm |
| 0xF602 | 25 | `mark_blocked` | kernel | on | nucleus.asm |
| 0xF635 | 30 | `wake_ready` | kernel | on | nucleus.asm |
| 0xF653 | 23 | `load_current` | kernel | on | nucleus.asm |
| 0xF686 | 53 | `task_resume` | kernel | on | nucleus.asm |
| 0xF6CE | 41 | `resume_no_patch` | kernel | on | nucleus.asm |
| 0xF704 | 21 | `task_iff0` | kernel | on | nucleus.asm |
| 0xF723 | 41 | `list_init` | kernel | off | nucleus.asm |
| 0xF74C | 72 | `insert_end` | kernel | off | nucleus.asm |
| 0xF7CE | 26 | `task_canary_check` | kernel | on | nucleus.asm |
| 0xF7E8 | 32 | `enqueue_waiter` | kernel | on | nucleus.asm |
| 0xF808 | 36 | `dequeue_waiter` | kernel | on | nucleus.asm |
| 0xF82C | 26 | `nu_fail` | kernel | on | nucleus.asm |
| 0xF894 | 28 | `proof_main` | system | off | system.asm |
| 0xF8B0 | 142 | `install_ei` | system | off, then on | system.asm |
| 0xF93E | 49 | `plant_page0` | system | on | system.asm |
| 0xF96F | 21 | `plant_rst` | system | on | system.asm |
| 0xF991 | 51 | `build_frame` | system | off | system.asm |
| 0xF9C4 | 45 | `build_push` | system | off | system.asm |
| 0xF9F1 | 16 | `__Exit` | system | off | system.asm |
| 0xFA01 | 13 | `flash_enter` | system | off | system.asm |
| 0xFA48 | 184 | `common_code_end` | system | on | system.asm |

### Shell bank code

The `shell_main` row is the linked symbol at 0x1000. `install_bank` replaces RAM 0x1000 to 0x1FFF with planload. Cold boot does not call `shell_main`. Rows at and above 0x2000 remain the linked code.

| Address | Bytes | Function | Association | Interrupts | File |
| --- | ---: | --- | --- | --- | --- |
| 0x1000 | 4096 | `shell_main` | system | on | system.asm |
| 0x2012 | 32 | `ide_sector` | disk | on | ramdisk.asm |
| 0x2032 | 82 | `romfns` | bdos-disk | on | bdos_disk.inc |
| 0x2084 | 27 | `bdos_warm` | bdos-disk | on | bdos_disk.inc |
| 0x20B4 | 26 | `drv_mounted` | bdos-disk | on | bdos_disk.inc |
| 0x2107 | 37 | `gate` | bdos-disk | on | bdos_disk.inc |
| 0x212C | 26 | `srch_gate` | bdos-disk | on | bdos_disk.inc |
| 0x2146 | 25 | `sg_num` | bdos-disk | on | bdos_disk.inc |
| 0x21C1 | 21 | `nm_m` | bdos-disk | on | bdos_disk.inc |
| 0x2202 | 23 | `nmr_lp` | bdos-disk | on | bdos_disk.inc |
| 0x222B | 26 | `next_match` | bdos-disk | on | bdos_disk.inc |
| 0x2252 | 30 | `load_clst` | bdos-disk | on | bdos_disk.inc |
| 0x2281 | 23 | `zero_clst` | bdos-disk | on | bdos_disk.inc |
| 0x22B8 | 36 | `ext_rc` | bdos-disk | on | bdos_disk.inc |
| 0x2353 | 31 | `synth` | bdos-disk | on | bdos_disk.inc |
| 0x23AC | 31 | `sy_ex` | bdos-disk | on | bdos_disk.inc |
| 0x23D9 | 34 | `cursor_after` | bdos-disk | on | bdos_disk.inc |
| 0x241E | 33 | `sf_emit` | bdos-disk | on | bdos_disk.inc |
| 0x244E | 38 | `sf_slot` | bdos-disk | on | bdos_disk.inc |
| 0x2474 | 34 | `sf_ex` | bdos-disk | on | bdos_disk.inc |
| 0x24BA | 28 | `fn_search` | bdos-disk | on | bdos_disk.inc |
| 0x24D6 | 31 | `fn17_save` | bdos-disk | on | bdos_disk.inc |
| 0x24F5 | 22 | `fn_next` | bdos-disk | on | bdos_disk.inc |
| 0x250B | 36 | `fn_open` | bdos-disk | on | bdos_disk.inc |
| 0x253D | 23 | `op_hit` | bdos-disk | on | bdos_disk.inc |
| 0x2554 | 25 | `fn_close` | bdos-disk | on | bdos_disk.inc |
| 0x256D | 34 | `cl_wr` | bdos-disk | on | bdos_disk.inc |
| 0x2598 | 32 | `cl_at` | bdos-disk | on | bdos_disk.inc |
| 0x25BF | 38 | `store_size` | bdos-disk | on | bdos_disk.inc |
| 0x25E5 | 42 | `ss_sh` | bdos-disk | on | bdos_disk.inc |
| 0x2637 | 35 | `ss_shl` | bdos-disk | on | bdos_disk.inc |
| 0x2660 | 21 | `apply_attr` | bdos-disk | on | bdos_disk.inc |
| 0x26A5 | 34 | `del_lp` | bdos-disk | on | bdos_disk.inc |
| 0x26C7 | 35 | `del_zap` | bdos-disk | on | bdos_disk.inc |
| 0x26FA | 105 | `fn_make` | bdos-disk | on | bdos_disk.inc |
| 0x2774 | 32 | `mk_nm` | bdos-disk | on | bdos_disk.inc |
| 0x2799 | 30 | `mk_leg1` | bdos-disk | on | bdos_disk.inc |
| 0x27DB | 38 | `rn1` | bdos-disk | on | bdos_disk.inc |
| 0x2815 | 40 | `rn2` | bdos-disk | on | bdos_disk.inc |
| 0x285D | 26 | `ex_lp` | bdos-disk | on | bdos_disk.inc |
| 0x2893 | 41 | `col_lp` | bdos-disk | on | bdos_disk.inc |
| 0x28DF | 22 | `at_lp` | bdos-disk | on | bdos_disk.inc |
| 0x28FF | 22 | `at_end` | bdos-disk | on | bdos_disk.inc |
| 0x2939 | 42 | `fatal_go` | bdos-disk | on | bdos_disk.inc |
| 0x29BC | 36 | `io_go` | bdos-disk | on | bdos_disk.inc |
| 0x29F8 | 30 | `io_body` | bdos-disk | on | bdos_disk.inc |
| 0x2A16 | 21 | `io_read` | bdos-disk | on | bdos_disk.inc |
| 0x2A2B | 34 | `prep_pos` | bdos-disk | on | bdos_disk.inc |
| 0x2A4D | 33 | `pos_ran` | bdos-disk | on | bdos_disk.inc |
| 0x2A6E | 34 | `pos_hi0` | bdos-disk | on | bdos_disk.inc |
| 0x2A9E | 67 | `set_fptr` | bdos-disk | on | bdos_disk.inc |
| 0x2AE1 | 38 | `load_info` | bdos-disk | on | bdos_disk.inc |
| 0x2B07 | 30 | `open_hit` | bdos-disk | on | bdos_disk.inc |
| 0x2B47 | 34 | `open_save` | bdos-disk | on | bdos_disk.inc |
| 0x2B9D | 37 | `end128` | bdos-disk | on | bdos_disk.inc |
| 0x2BDF | 21 | `add_fptr_bc` | bdos-disk | on | bdos_disk.inc |
| 0x2BF4 | 29 | `fptr_plus_bc` | bdos-disk | on | bdos_disk.inc |
| 0x2C34 | 46 | `ex1_cmp` | bdos-disk | on | bdos_disk.inc |
| 0x2C6A | 40 | `map_sector` | bdos-disk | on | bdos_disk.inc |
| 0x2C92 | 21 | `map_walk` | bdos-disk | on | bdos_disk.inc |
| 0x2CA7 | 50 | `map_have` | bdos-disk | on | bdos_disk.inc |
| 0x2CD9 | 22 | `map_do` | bdos-disk | on | bdos_disk.inc |
| 0x2D0A | 42 | `bad_wait` | bdos-disk | on | bdos_disk.inc |
| 0x2D3F | 40 | `zero_gap` | bdos-disk | on | bdos_disk.inc |
| 0x2D67 | 61 | `zg_lp` | bdos-disk | on | bdos_disk.inc |
| 0x2DD3 | 23 | `xfer_read` | bdos-disk | on | bdos_disk.inc |
| 0x2DEA | 21 | `xr_short` | bdos-disk | on | bdos_disk.inc |
| 0x2E01 | 41 | `xr_cp` | bdos-disk | on | bdos_disk.inc |
| 0x2E39 | 24 | `xfer_write` | bdos-disk | on | bdos_disk.inc |
| 0x2E51 | 30 | `dir_update` | bdos-disk | on | bdos_disk.inc |
| 0x2E6F | 24 | `du_keep` | bdos-disk | on | bdos_disk.inc |
| 0x2E87 | 55 | `du_do` | bdos-disk | on | bdos_disk.inc |
| 0x2EC2 | 44 | `du_sz` | bdos-disk | on | bdos_disk.inc |
| 0x2EF4 | 31 | `seq_place` | bdos-disk | on | bdos_disk.inc |
| 0x2F36 | 32 | `seq_ext2` | bdos-disk | on | bdos_disk.inc |
| 0x2F5F | 36 | `seq_adv` | bdos-disk | on | bdos_disk.inc |
| 0x2F8F | 40 | `ran_place` | bdos-disk | on | bdos_disk.inc |
| 0x2FF0 | 64 | `fn_size` | bdos-disk | on | bdos_disk.inc |
| 0x3030 | 31 | `sz_sh` | bdos-disk | on | bdos_disk.inc |
| 0x3081 | 60 | `fn_tell` | bdos-disk | on | bdos_disk.inc |
| 0x30EC | 31 | `dol_lp` | bdos-disk | on | bdos_disk.inc |
| 0x317A | 38 | `fn_logoff` | bdos-disk | on | bdos_disk.inc |
| 0x31A4 | 35 | `fn_vec` | bdos-disk | on | bdos_disk.inc |
| 0x31D7 | 21 | `vec_div` | bdos-disk | on | bdos_disk.inc |
| 0x324B | 32 | `vu_ent` | bdos-disk | on | bdos_disk.inc |
| 0x3273 | 68 | `vec_one` | bdos-disk | on | bdos_disk.inc |
| 0x32D2 | 31 | `clr_bit` | bdos-disk | on | bdos_disk.inc |
| 0x330C | 22 | `disk_thread` | disk | on | disk.asm |
| 0x3322 | 26 | `disk_loop` | disk | on | disk.asm |
| 0x334F | 38 | `disk_ready` | disk | on | disk.asm |
| 0x33BD | 21 | `disk_dispatch_call` | disk | on | disk.asm |
| 0x33D2 | 27 | `disk_reg` | disk | on | disk.asm |
| 0x341E | 95 | `disk_letters` | disk | on | disk.asm |
| 0x348B | 25 | `expect_cl` | disk | on | disk.asm |
| 0x34CC | 31 | `ctx_dma` | disk | on | disk.asm |
| 0x34EB | 27 | `drives_install` | disk | on | disk.asm |
| 0x3518 | 24 | `bank_index` | disk | on | disk.asm |
| 0x3532 | 31 | `disk_ensure` | disk | on | disk.asm |
| 0x3559 | 27 | `drive_publish` | disk | on | disk.asm |
| 0x358D | 64 | `drive_map` | disk | on | disk.asm |
| 0x35CD | 112 | `ow_tab` | disk | on | disk.asm |
| 0x364D | 23 | `ow_id` | disk | on | disk.asm |
| 0x3677 | 29 | `ow_drv` | disk | on | disk.asm |
| 0x36A7 | 22 | `ow_take` | disk | on | disk.asm |
| 0x36C0 | 34 | `ow_alloc` | disk | on | disk.asm |
| 0x3709 | 28 | `ow_rename_go` | disk | on | disk.asm |
| 0x3738 | 33 | `ow_ren_call` | disk | on | disk.asm |
| 0x3759 | 31 | `ow_ren_take` | disk | on | disk.asm |
| 0x3778 | 26 | `ow_drop_if_fail` | disk | on | disk.asm |
| 0x37F6 | 21 | `of_lp` | disk | on | disk.asm |
| 0x38BB | 33 | `spawn_image` | system | on | spawn.asm |
| 0x38DF | 34 | `spawn_yes` | system | on | spawn.asm |
| 0x3901 | 115 | `spawn_prove` | system | on | spawn.asm |
| 0x3983 | 30 | `probe_bank` | system | on | spawn.asm |
| 0x39A2 | 512 | `task_a` | system-proof | on | tasks.asm |
| 0x3BAD | 243 | `pair_b_ready` | system | on | tasks.asm |
| 0x3CA0 | 28 | `ren_lp` | system-proof | on | tasks.asm |
| 0x3CCE | 220 | `ren_do` | system-proof | on | tasks.asm |
| 0x3DB9 | 32 | `kill_try` | system | on | tasks.asm |
| 0x3E06 | 49 | `com_done` | system | on | tasks.asm |
| 0x3E37 | 134 | `task_b` | system-proof | on | tasks.asm |
| 0x3EBD | 45 | `b_count_lp` | system-proof | on | tasks.asm |
| 0x3EFC | 77 | `b_dir` | system-proof | on | tasks.asm |
| 0x3F57 | 369 | `share_prove_b` | system-proof | on | tasks.asm |
| 0x40EE | 45 | `task_c` | system-proof | on | tasks.asm |
| 0x4176 | 52 | `srca_prove` | system-proof | on | tasks.asm |
| 0x41B1 | 142 | `mp_lp` | system-proof | on | tasks.asm |
| 0x423F | 100 | `page_prove` | system-proof | on | tasks.asm |
| 0x42A8 | 58 | `shell_bind` | system | off | tasks.asm |
| 0x42E2 | 31 | `shell_svc` | system | on | tasks.asm |
| 0x4301 | 51 | `sys_client` | system | on | tasks.asm |
| 0x4334 | 57 | `client_new` | system | on | tasks.asm |
| 0x4377 | 28 | `client_link` | system | on | tasks.asm |
| 0x4393 | 29 | `sys_shell` | system | on | tasks.asm |
| 0x43BC | 22 | `shell_take` | system | on | tasks.asm |
| 0x43D2 | 47 | `sys_release` | system | on | tasks.asm |
| 0x4401 | 27 | `shell_load` | system | on | tasks.asm |
| 0x44A3 | 33 | `client_load` | system | on | tasks.asm |
| 0x44C4 | 48 | `client_exit` | system | off, then on | tasks.asm |
| 0x4570 | 39 | `sys_look` | system | on | tasks.asm |
| 0x45CB | 56 | `sys_clear` | system | on | tasks.asm |
| 0x4614 | 34 | `clear_not1` | system | on | tasks.asm |
| 0x4663 | 24 | `scan_dir` | system | on | tasks.asm |
| 0x4727 | 504 | `prove_grow` | system-proof | on | tasks.asm |
| 0x4955 | 387 | `report` | system-proof | on | tasks.asm |
| 0x4B09 | 35 | `putdec` | system | on | tasks.asm |
| 0x4B43 | 36 | `fcb_work` | system | on | tasks.asm |
| 0x4B67 | 128 | `saved_rec` | system-proof | on | tasks.asm |
| 0x4D76 | 66 | `com_image` | system-proof | on | tasks.asm |
| 0x4DB8 | 21 | `com_kb` | system | on | tasks.asm |
| 0x4E0B | 27 | `shell_task` | monitor | on | monitor.asm |
| 0x4E26 | 14 | `mon_prompt` | monitor | on | monitor.asm |
| 0x553B | 7 | `getline` | monitor | on | monitor.asm |
| 0x5542 | 47 | `gl_lp` | monitor | on | monitor.asm |
| 0x5573 | 30 | `gl_bs` | monitor | on | monitor.asm |
| 0x5599 | 10 | `getc` | monitor | on | monitor.asm |
| 0x55A3 | 21 | `rx_poll` | monitor | on | monitor.asm |
| 0x55DF | 23 | `rx_clear_err` | monitor | on | monitor.asm |
| 0x55FF | 207 | `dispatch` | monitor | on | monitor.asm |
| 0x5763 | 25 | `parse_bank` | monitor | on | monitor.asm |
| 0x57D4 | 25 | `ph_got` | monitor | on | monitor.asm |
| 0x57F6 | 24 | `do_help` | monitor | on | monitor.asm |
| 0x5819 | 39 | `dbk_l` | monitor | on | monitor.asm |
| 0x5861 | 31 | `led_enter` | monitor | on | monitor.asm |
| 0x589A | 34 | `do_rmb` | monitor | on | monitor.asm |
| 0x58BC | 34 | `rmb_stk` | monitor | on | monitor.asm |
| 0x58F2 | 36 | `do_cd` | monitor | on | monitor.asm |
| 0x5962 | 31 | `pg_tok` | monitor | on | monitor.asm |
| 0x5A0A | 36 | `pd_cut` | monitor | on | monitor.asm |
| 0x5A31 | 26 | `path_push` | monitor | on | monitor.asm |
| 0x5A7B | 26 | `pwn_s` | monitor | on | monitor.asm |
| 0x5AA4 | 24 | `do_ls` | monitor | on | monitor.asm |
| 0x5ABC | 23 | `ls_one` | monitor | on | monitor.asm |
| 0x5AEF | 29 | `ls_ispath` | monitor | on | monitor.asm |
| 0x5B3B | 36 | `yls_go` | monitor | on | monitor.asm |
| 0x5B5F | 44 | `yls_lp` | monitor | on | monitor.asm |
| 0x5B97 | 54 | `yls_end` | monitor | on | monitor.asm |
| 0x5BD3 | 21 | `yls_u16` | monitor | on | monitor.asm |
| 0x5BFD | 121 | `yls_show` | monitor | on | monitor.asm |
| 0x5C92 | 85 | `ff_need` | monitor | on | monitor.asm |
| 0x5CE7 | 22 | `ff_sec` | monitor | on | monitor.asm |
| 0x5CFD | 32 | `ff_ent` | monitor | on | monitor.asm |
| 0x5D8D | 28 | `wp_n` | monitor | on | monitor.asm |
| 0x5DB8 | 25 | `wp_sf` | monitor | on | monitor.asm |
| 0x5DE4 | 26 | `wp_e` | monitor | on | monitor.asm |
| 0x5E0D | 21 | `wp_ef` | monitor | on | monitor.asm |
| 0x5E2B | 40 | `do_cpm` | monitor | on | monitor.asm |
| 0x5E53 | 31 | `cpm_dir` | monitor | on | monitor.asm |
| 0x5E8F | 40 | `cw_go` | monitor | on | monitor.asm |
| 0x5EE1 | 29 | `cpm_go` | monitor | on | monitor.asm |
| 0x5EFE | 22 | `cpm_enter` | monitor | on | monitor.asm |
| 0x5F25 | 21 | `cpm_commit` | monitor | on | monitor.asm |
| 0x5F56 | 26 | `cpm_store` | monitor | on | monitor.asm |
| 0x5FBE | 35 | `cpm_cold` | monitor | on | monitor.asm |
| 0x5FF3 | 51 | `do_format` | monitor | on | monitor.asm |
| 0x6037 | 39 | `do_mkcpm` | monitor | on | monitor.asm |
| 0x60C9 | 3 | `do_flash` | monitor | on | monitor.asm |
| 0x60CC | 52 | `do_xget` | monitor | on | monitor.asm |
| 0x6108 | 44 | `xg_wait` | monitor | on | monitor.asm |
| 0x614B | 26 | `xg_stop` | monitor | on | monitor.asm |
| 0x617E | 26 | `xg_eot` | monitor | on | monitor.asm |
| 0x61B1 | 40 | `xmp_d` | monitor | on | monitor.asm |
| 0x625E | 61 | `xms_go` | monitor | on | monitor.asm |
| 0x62FD | 23 | `spi_tx` | disk | on | disk.asm |
| 0x6317 | 28 | `spi_rx` | disk | on | disk.asm |
| 0x63CA | 52 | `sdc_go` | disk | on | disk.asm |
| 0x642E | 32 | `sd_acmd41` | disk | on | disk.asm |
| 0x645D | 26 | `sd_init` | disk | on | disk.asm |
| 0x64B4 | 50 | `sdi_cmd8` | disk | on | disk.asm |
| 0x64E6 | 53 | `sdi_41` | disk | on | disk.asm |
| 0x6520 | 21 | `sd_capacity` | disk | on | disk.asm |
| 0x653A | 56 | `sdc_b` | disk | on | disk.asm |
| 0x6584 | 29 | `disk_show` | disk | on | disk.asm |
| 0x65A4 | 71 | `vbr_fat32` | disk | on | disk.asm |
| 0x65F7 | 36 | `disk_fs` | disk | on | disk.asm |
| 0x661B | 25 | `dfs_ee` | disk | on | disk.asm |
| 0x6649 | 198 | `vol_mount` | disk | on | disk.asm |
| 0x670F | 39 | `vm_fats` | disk | on | disk.asm |
| 0x6736 | 59 | `vm_root` | disk | on | disk.asm |
| 0x677F | 112 | `vm_add` | disk | on | disk.asm |
| 0x6811 | 34 | `vm_set` | disk | on | disk.asm |
| 0x6835 | 21 | `ensure_vol` | disk | on | disk.asm |
| 0x6864 | 23 | `dg_sig` | disk | on | disk.asm |
| 0x68A4 | 71 | `dg_hi` | disk | on | disk.asm |
| 0x68EB | 33 | `dg_ent` | disk | on | disk.asm |
| 0x6942 | 39 | `dg_sh` | disk | on | disk.asm |
| 0x6979 | 45 | `sd_read` | disk | on | disk.asm |
| 0x69BF | 44 | `srb_lo` | disk | on | disk.asm |
| 0x69F3 | 64 | `sd_write` | disk | on | disk.asm |
| 0x6A33 | 72 | `sdw_b` | disk | on | disk.asm |
| 0x6B17 | 56 | `geom_step` | disk | on | disk.asm |
| 0x6B5B | 108 | `geom_nd` | disk | on | disk.asm |
| 0x6BC7 | 32 | `geom_need` | disk | on | disk.asm |
| 0x6BE7 | 23 | `geom_ok` | disk | on | disk.asm |
| 0x6BFE | 25 | `geom_fit` | disk | on | disk.asm |
| 0x6C19 | 137 | `geom_take` | disk | on | disk.asm |
| 0x6CC4 | 138 | `vbr_store` | disk | on | disk.asm |
| 0x6D4E | 69 | `fsinfo_store` | disk | on | disk.asm |
| 0x6DBC | 42 | `fat_head` | disk | on | disk.asm |
| 0x6E03 | 31 | `fg_haz` | disk | on | disk.asm |
| 0x6E32 | 151 | `format_go` | disk | on | disk.asm |
| 0x6EC9 | 24 | `fmt_z` | disk | on | disk.asm |
| 0x6EE1 | 56 | `fmt_rest` | disk | on | disk.asm |
| 0x6F19 | 30 | `fmt_loop` | disk | on | disk.asm |
| 0x6F37 | 87 | `fmt_second` | disk | on | disk.asm |
| 0x6F8E | 31 | `fmt_loop2` | disk | on | disk.asm |
| 0x6FBC | 47 | `fmt_r` | disk | on | disk.asm |
| 0x7044 | 144 | `fsi_seed` | disk | on | disk.asm |
| 0x70D4 | 33 | `fsi_keep` | disk | on | disk.asm |
| 0x70F5 | 68 | `fsi_sig` | disk | on | disk.asm |
| 0x713B | 88 | `fsi_one` | disk | on | disk.asm |
| 0x71BC | 57 | `fsi_cgo` | disk | on | disk.asm |
| 0x7205 | 23 | `fsi_take` | disk | on | disk.asm |
| 0x7234 | 22 | `fsi_flush` | disk | on | disk.asm |
| 0x725A | 27 | `np_n` | monitor | on | fatfile.asm |
| 0x727B | 25 | `np_e` | monitor | on | fatfile.asm |
| 0x72C2 | 22 | `df_lp` | monitor | on | fatfile.asm |
| 0x72F0 | 33 | `dir_load` | monitor | on | fatfile.asm |
| 0x7311 | 36 | `dir_store` | monitor | on | fatfile.asm |
| 0x733E | 50 | `dla_sh` | monitor | on | fatfile.asm |
| 0x7370 | 22 | `dla_root` | monitor | on | fatfile.asm |
| 0x7386 | 67 | `dla_step` | monitor | on | fatfile.asm |
| 0x73C9 | 52 | `dla_in` | monitor | on | fatfile.asm |
| 0x73FD | 35 | `clus_lba` | monitor | on | fatfile.asm |
| 0x742E | 55 | `cl_add` | monitor | on | fatfile.asm |
| 0x7495 | 50 | `fp_c` | monitor | on | fatfile.asm |
| 0x74C7 | 50 | `fat_point` | monitor | on | fatfile.asm |
| 0x74F9 | 63 | `fp_sh` | monitor | on | fatfile.asm |
| 0x7538 | 28 | `alloc_clus` | monitor | on | fatfile.asm |
| 0x7554 | 36 | `ac_lp` | monitor | on | fatfile.asm |
| 0x7578 | 52 | `ac_take` | monitor | on | fatfile.asm |
| 0x75B4 | 34 | `fc_lp` | monitor | on | fatfile.asm |
| 0x75D6 | 69 | `fc_go` | monitor | on | fatfile.asm |
| 0x761B | 25 | `fc_low` | monitor | on | fatfile.asm |
| 0x7634 | 25 | `fc_more` | monitor | on | fatfile.asm |
| 0x765B | 49 | `file_make` | monitor | on | fatfile.asm |
| 0x7692 | 25 | `fb_scan` | monitor | on | fatfile.asm |
| 0x76BB | 36 | `fb_al` | monitor | on | fatfile.asm |
| 0x76EB | 96 | `fb_z` | monitor | on | fatfile.asm |
| 0x7759 | 33 | `fp_fit` | monitor | on | fatfile.asm |
| 0x777A | 34 | `file_advance` | monitor | on | fatfile.asm |
| 0x779C | 152 | `fa_new` | monitor | on | fatfile.asm |
| 0x7841 | 22 | `fe_empty` | monitor | on | fatfile.asm |
| 0x786D | 39 | `fe_trim` | monitor | on | fatfile.asm |
| 0x7894 | 22 | `file_load` | monitor | on | fatfile.asm |
| 0x78B6 | 39 | `fl_sz` | monitor | on | fatfile.asm |
| 0x78DD | 23 | `fl_sec` | monitor | on | fatfile.asm |
| 0x78F4 | 48 | `fl_one` | monitor | on | fatfile.asm |
| 0x7924 | 39 | `fl_next` | monitor | on | fatfile.asm |
| 0x794B | 32 | `fl_use` | monitor | on | fatfile.asm |
| 0x797A | 68 | `load_slice` | monitor | on | fatfile.asm |
| 0x79CF | 66 | `ls_go` | monitor | on | fatfile.asm |
| 0x7A38 | 25 | `mk_pscan` | monitor | on | fatfile.asm |
| 0x7A51 | 137 | `mk_pslot` | monitor | on | fatfile.asm |
| 0x7AFA | 89 | `mk_nsp` | monitor | on | fatfile.asm |
| 0x7B5D | 32 | `mk_apsl` | monitor | on | fatfile.asm |
| 0x7B92 | 31 | `mk_apfull` | monitor | on | fatfile.asm |
| 0x7BB1 | 168 | `mk_apnext` | monitor | on | fatfile.asm |
| 0x7C59 | 25 | `mk_aphave` | monitor | on | fatfile.asm |
| 0x7C8F | 36 | `mk_secload` | monitor | on | fatfile.asm |
| 0x7CBC | 30 | `mk_initdir` | monitor | on | fatfile.asm |
| 0x7CDA | 95 | `mk_zlp` | monitor | on | fatfile.asm |
| 0x7D49 | 33 | `mk_dz` | monitor | on | fatfile.asm |
| 0x7D7C | 37 | `mk_szl` | monitor | on | fatfile.asm |
| 0x7DA1 | 25 | `clus_ge2m` | monitor | on | fatfile.asm |
| 0x7DD0 | 35 | `fat_cont` | monitor | on | fatfile.asm |
| 0x7DF3 | 25 | `fco_low` | monitor | on | fatfile.asm |
| 0x7E10 | 21 | `ent_clus` | monitor | on | fatfile.asm |
| 0x7E25 | 23 | `dir_use_cwd` | monitor | on | fatfile.asm |
| 0x7E65 | 24 | `cpm_mount` | monitor | on | fatfile.asm |
| 0x7E7D | 38 | `cmm_lp` | monitor | on | fatfile.asm |
| 0x7ED0 | 27 | `file_open` | monitor | on | fatfile.asm |
| 0x7EEB | 39 | `fol_sz` | monitor | on | fatfile.asm |
| 0x7F22 | 40 | `pul_go` | monitor | on | fatfile.asm |
| 0x7F61 | 27 | `pul_pick` | monitor | on | fatfile.asm |
| 0x7F82 | 26 | `pul_rd` | monitor | on | fatfile.asm |
| 0x7F9C | 24 | `pul_sub` | monitor | on | fatfile.asm |
| 0x7FB4 | 21 | `pul_step` | monitor | on | fatfile.asm |
| 0x7FCB | 100 | `bd_rom` | bdos-disk | on | bdosdisk.asm |
| 0x8075 | 42 | `bdr_dir` | bdos-disk | on | bdosdisk.asm |
| 0x80BF | 21 | `bdr_select` | bdos-disk | on | bdosdisk.asm |
| 0x80D4 | 70 | `bdr_open` | bdos-disk | on | bdosdisk.asm |
| 0x811A | 28 | `bdr_rc` | bdos-disk | on | bdosdisk.asm |
| 0x8160 | 28 | `lfr_lp` | bdos-disk | on | bdosdisk.asm |
| 0x81A2 | 32 | `bn_lp` | bdos-disk | on | bdosdisk.asm |
| 0x81CE | 50 | `bn_ent` | bdos-disk | on | bdosdisk.asm |
| 0x8200 | 26 | `bn_wild` | bdos-disk | on | bdosdisk.asm |
| 0x82B9 | 28 | `ltk_lp` | bdos-disk | on | bdosdisk.asm |
| 0x8315 | 34 | `lck_fill` | bdos-disk | on | bdosdisk.asm |
| 0x8340 | 28 | `ll_lp` | bdos-disk | on | bdosdisk.asm |
| 0x8386 | 48 | `rec_off` | bdos-disk | on | bdosdisk.asm |
| 0x83CE | 63 | `rec_load` | bdos-disk | on | bdosdisk.asm |
| 0x840F | 49 | `rl_set` | bdos-disk | on | bdosdisk.asm |
| 0x8440 | 61 | `rl_walk` | bdos-disk | on | bdosdisk.asm |
| 0x8484 | 32 | `rl_pad` | bdos-disk | on | bdosdisk.asm |
| 0x84A4 | 56 | `rl_sec` | bdos-disk | on | bdosdisk.asm |
| 0x84F3 | 27 | `rl_got` | bdos-disk | on | bdosdisk.asm |
| 0x8523 | 34 | `rl_cp` | bdos-disk | on | bdosdisk.asm |
| 0x8547 | 25 | `bdr_hold` | bdos-disk | on | bdosdisk.asm |
| 0x8560 | 21 | `bh_fcb` | bdos-disk | on | bdosdisk.asm |
| 0x8581 | 26 | `bdr_roff` | bdos-disk | on | bdosdisk.asm |
| 0x85A4 | 30 | `bdr_rrd` | bdos-disk | on | bdosdisk.asm |
| 0x85F0 | 78 | `bdr_size` | bdos-disk | on | bdosdisk.asm |
| 0x863E | 30 | `bsz_sh` | bdos-disk | on | bdosdisk.asm |
| 0x865C | 67 | `bdr_make` | bdos-disk | on | bdosdisk.asm |
| 0x86B0 | 39 | `bdr_del` | bdos-disk | on | bdosdisk.asm |
| 0x86E1 | 44 | `bw_lp` | bdos-disk | on | bdosdisk.asm |
| 0x8721 | 31 | `bdr_kill` | bdos-disk | on | bdosdisk.asm |
| 0x8740 | 102 | `bdr_ren` | bdos-disk | on | bdosdisk.asm |
| 0x87C1 | 29 | `rec_store` | bdos-disk | on | bdosdisk.asm |
| 0x8820 | 44 | `rs_walk` | bdos-disk | on | bdosdisk.asm |
| 0x8869 | 124 | `rs_got` | bdos-disk | on | bdosdisk.asm |
| 0x88E7 | 98 | `rs_ext` | bdos-disk | on | bdosdisk.asm |
| 0x894B | 28 | `lo_lp` | bdos-disk | on | bdosdisk.asm |
| 0x897D | 29 | `ldp_lp` | bdos-disk | on | bdosdisk.asm |
| 0x89B5 | 28 | `lsz_lp` | bdos-disk | on | bdosdisk.asm |
| 0x89F6 | 29 | `lrn_lp` | bdos-disk | on | bdosdisk.asm |
| 0x8A46 | 55 | `bdr_recs` | bdos-disk | on | bdosdisk.asm |
| 0x8A7D | 35 | `brc_r` | bdos-disk | on | bdosdisk.asm |
| 0x8AED | 26 | `bo_z` | bdos-disk | on | bdosdisk.asm |
| 0x8B07 | 63 | `bo_nm` | bdos-disk | on | bdosdisk.asm |
| 0x8B56 | 36 | `bo_s2` | bdos-disk | on | bdosdisk.asm |
| 0x8BAB | 46 | `fcb_store` | bdos-disk | on | bdosdisk.asm |
| 0x8BD9 | 24 | `fcb_grow` | bdos-disk | on | bdosdisk.asm |
| 0x8C0C | 50 | `fcb_take` | bdos-disk | on | bdosdisk.asm |
| 0x8C3E | 80 | `bdr_alv` | bdos-disk | on | bdosdisk.asm |
| 0x8CA1 | 41 | `ba_div` | bdos-disk | on | bdosdisk.asm |
| 0x8CE3 | 88 | `ba_lp` | bdos-disk | on | bdosdisk.asm |
| 0x8D3B | 70 | `ba_sz` | bdos-disk | on | bdosdisk.asm |
| 0x8D98 | 56 | `ba_mix` | bdos-disk | on | bdosdisk.asm |
| 0x8DD3 | 41 | `ba_bits` | bdos-disk | on | bdosdisk.asm |
| 0x8DFC | 35 | `ba_some` | bdos-disk | on | bdosdisk.asm |
| 0x8E31 | 27 | `ba_copy` | bdos-disk | on | bdosdisk.asm |
| 0x8E97 | 32 | `dr_do` | disk | on | dma.asm |
| 0x8F21 | 80 | `fmt_mbr` | monitor | on | monitor.asm |
| 0x8F71 | 182 | `fm_lay` | monitor | on | monitor.asm |
| 0x9027 | 24 | `fm_z` | monitor | on | monitor.asm |
| 0x903F | 87 | `fm_rest` | monitor | on | monitor.asm |
| 0x9096 | 30 | `fm_loop` | monitor | on | monitor.asm |
| 0x90B4 | 118 | `fm_second` | monitor | on | monitor.asm |
| 0x912A | 31 | `fm_loop2` | monitor | on | monitor.asm |
| 0x9158 | 52 | `fm_r` | monitor | on | monitor.asm |
| 0x918C | 35 | `fm_fit` | monitor | on | monitor.asm |
| 0x91AF | 94 | `fm_abs` | monitor | on | monitor.asm |
| 0x920D | 35 | `fm_vol` | monitor | on | monitor.asm |
| 0x9230 | 62 | `fm_mbr` | monitor | on | monitor.asm |
| 0x9272 | 76 | `do_rm` | monitor | on | monitor.asm |
| 0x92BE | 140 | `do_cp` | monitor | on | monitor.asm |
| 0x9353 | 128 | `do_mv` | monitor | on | monitor.asm |
| 0x93D3 | 58 | `mv_new` | monitor | on | monitor.asm |
| 0x940D | 61 | `mv_xdir` | monitor | on | monitor.asm |
| 0x9474 | 32 | `cw_dn` | monitor | on | monitor.asm |
| 0x94FC | 31 | `cp_chain` | monitor | on | monitor.asm |
| 0x951B | 77 | `cp_sec` | monitor | on | monitor.asm |
| 0x9568 | 113 | `cp_sub` | monitor | on | monitor.asm |
| 0x9607 | 29 | `cp_putent` | monitor | on | monitor.asm |
| 0x9624 | 31 | `cp_repl` | monitor | on | monitor.asm |
| 0x964B | 27 | `cps_l` | monitor | on | monitor.asm |
| 0x9683 | 38 | `cp_fill` | monitor | on | monitor.asm |
| 0x96AF | 27 | `mvs_l` | monitor | on | monitor.asm |
| 0x96DA | 49 | `mvs_z` | monitor | on | monitor.asm |
| 0x9763 | 30 | `copy_to_bank` | monitor | on | monitor.asm |
| 0x9781 | 30 | `copy_from_bank` | monitor | on | monitor.asm |
| 0x97B6 | 35 | `ccp_client` | monitor | on | monitor.asm |
| 0x9813 | 25 | `led_svc` | monitor | on | monitor.asm |
| 0x9893 | 80 | `line` | monitor | on | monitor.asm |
| 0x98E3 | 512 | `secbuf` | monitor | on | monitor.asm |
| 0x9B1E | 32 | `dirent` | monitor | on | monitor.asm |
| 0x9B85 | 128 | `xm_pkt` | monitor | on | monitor.asm |
| 0x9C2C | 88 | `cwd_path` | monitor | on | monitor.asm |
| 0x9CA2 | 512 | `drv_tab` | monitor | on | monitor.asm |
| 0x9EA2 | 192 | `lck_tab` | monitor | on | monitor.asm |
| 0x9F77 | 36 | `bd_fcb` | monitor | on | monitor.asm |
| 0x9F9B | 128 | `bd_rec` | monitor | on | monitor.asm |
| 0xA05F | 27 | `wf_loop` | kernel | on | nucleus.asm |
| 0xA09F | 21 | `wa_walk` | kernel | on | nucleus.asm |
| 0xA0BE | 23 | `wq_pop` | kernel | on | nucleus.asm |
| 0xA0D8 | 21 | `wu_loop` | kernel | on | nucleus.asm |
| 0xA107 | 23 | `wq_push_head` | kernel | on | nucleus.asm |
| 0xA142 | 23 | `drop_conin` | kernel | on | nucleus.asm |
| 0xA15E | 29 | `tx_block` | kernel | on | nucleus.asm |
| 0xA17B | 22 | `detach_chains` | kernel | on | nucleus.asm |
| 0xA191 | 27 | `dc_queue` | kernel | on | nucleus.asm |
| 0xA1AC | 21 | `dc_chain` | kernel | on | nucleus.asm |
| 0xA1C1 | 30 | `dc_unqueue` | kernel | on | nucleus.asm |
| 0xA1DF | 28 | `dc_tail` | kernel | on | nucleus.asm |
| 0xA217 | 79 | `com_target` | kernel | on | nucleus.asm |
| 0xA269 | 27 | `wake_consoles` | kernel | on | nucleus.asm |
| 0xA295 | 29 | `wp_got` | kernel | on | nucleus.asm |
| 0xA2B8 | 48 | `wake_tx0` | kernel | on | nucleus.asm |
| 0xA2F1 | 48 | `wake_tx1` | kernel | on | nucleus.asm |
| 0xA32A | 20 | `nu_decision` | kernel | on | nucleus.asm |
| 0xA36E | 56 | `list_remove` | kernel | on | nucleus.asm |
| 0xA3BF | 32 | `select_next` | kernel | on | nucleus.asm |
| 0xA3EE | 25 | `install_bank` | system | on | system.asm |
| 0xA407 | 9 | `idle_task` | system | on | system.asm |
| 0xA414 | 66 | `dma_span` | system | on | system.asm |

### minifat in the shell bank

| Address | Bytes | Function | Association | Interrupts | File |
| --- | ---: | --- | --- | --- | --- |
| 0xA45E | 36 | `clst2sect` | minifat | on | fatfs.asm |
| 0xA492 | 22 | `clst2sect_base` | minifat | on | fatfs.asm |
| 0xA4AA | 105 | `_fat_sync` | minifat | on | fatfs.asm |
| 0xA51F | 49 | `fat_fsi_write` | minifat | on | fatfs.asm |
| 0xA556 | 30 | `fat_fsi_free` | minifat | on | fatfs.asm |
| 0xA574 | 21 | `fat_fsi_nxt` | minifat | on | fatfs.asm |
| 0xA595 | 24 | `fat_move_window` | minifat | on | fatfs.asm |
| 0xA5AD | 33 | `fat_move_do` | minifat | on | fatfs.asm |
| 0xA5CE | 47 | `fat_fatent` | minifat | on | fatfs.asm |
| 0xA5FD | 24 | `fat_fatent32` | minifat | on | fatfs.asm |
| 0xA615 | 29 | `fat_fatent_sec` | minifat | on | fatfs.asm |
| 0xA632 | 44 | `get_fat` | minifat | on | fatfs.asm |
| 0xA663 | 37 | `get_fat32` | minifat | on | fatfs.asm |
| 0xA68C | 31 | `fat12_range` | minifat | on | fatfs.asm |
| 0xA6AD | 92 | `fat12_load` | minifat | on | fatfs.asm |
| 0xA73D | 21 | `fat12_value` | minifat | on | fatfs.asm |
| 0xA757 | 34 | `get_fat12` | minifat | on | fatfs.asm |
| 0xA77E | 62 | `fat12_store` | minifat | on | fatfs.asm |
| 0xA800 | 32 | `fat12_st_back` | minifat | on | fatfs.asm |
| 0xA868 | 30 | `put_fat` | minifat | on | fatfs.asm |
| 0xA89A | 25 | `put_fat_wrote` | minifat | on | fatfs.asm |
| 0xA8C0 | 23 | `put_fat32` | minifat | on | fatfs.asm |
| 0xA914 | 26 | `fat_nfree_dec` | minifat | on | fatfs.asm |
| 0xA945 | 31 | `clst_from_off` | minifat | on | fatfs.asm |
| 0xA977 | 26 | `cfo_ci` | minifat | on | fatfs.asm |
| 0xA991 | 71 | `cfo_ci_ok` | minifat | on | fatfs.asm |
| 0xA9E6 | 24 | `cfo_loop` | minifat | on | fatfs.asm |
| 0xAA0F | 28 | `cfo_have` | minifat | on | fatfs.asm |
| 0xAA2D | 26 | `create_chain` | minifat | on | fatfs.asm |
| 0xAA59 | 31 | `cc_hint_hi` | minifat | on | fatfs.asm |
| 0xAA88 | 72 | `cc_scan` | minifat | on | fatfs.asm |
| 0xAAD0 | 70 | `cc_look` | minifat | on | fatfs.asm |
| 0xAB16 | 22 | `cc_ok` | minifat | on | fatfs.asm |
| 0xAB48 | 36 | `cc_wrap` | minifat | on | fatfs.asm |
| 0xAB9E | 25 | `cc_wipe_clr` | minifat | on | fatfs.asm |
| 0xAC00 | 93 | `rc_cmp` | minifat | on | fatfs.asm |
| 0xAC7D | 50 | `frm_clamp` | minifat | on | fatfs.asm |
| 0xACB6 | 42 | `dir_sdi` | minifat | on | fatfs.asm |
| 0xACE0 | 26 | `dsdi_root16` | minifat | on | fatfs.asm |
| 0xACFB | 53 | `dsdi_root` | minifat | on | fatfs.asm |
| 0xAD30 | 61 | `dsdi_chain` | minifat | on | fatfs.asm |
| 0xAD6D | 31 | `dsdi_sec` | minifat | on | fatfs.asm |
| 0xADB0 | 30 | `dir_next_sect` | minifat | on | fatfs.asm |
| 0xADE2 | 39 | `dir_next_dyn` | minifat | on | fatfs.asm |
| 0xAE09 | 37 | `dir_next_got` | minifat | on | fatfs.asm |
| 0xAE2E | 22 | `dir_next_win` | minifat | on | fatfs.asm |
| 0xAE4A | 50 | `fat_check_vbr` | minifat | on | fat_mount.asm |
| 0xAEC8 | 74 | `fat_mount_up` | minifat | on | fat_mount.asm |
| 0xAF12 | 23 | `fat_mount_lba0` | minifat | on | fat_mount.asm |
| 0xAF49 | 32 | `fat_mount_trypt` | minifat | on | fat_mount.asm |
| 0xAF7F | 36 | `fat_parse_bpb` | minifat | on | fat_mount.asm |
| 0xAFA6 | 35 | `fat_mount_fsz32` | minifat | on | fat_mount.asm |
| 0xAFCC | 36 | `fat_mount_tsz` | minifat | on | fat_mount.asm |
| 0xAFF0 | 22 | `fat_mount_volok` | minifat | on | fat_mount.asm |
| 0xB013 | 41 | `fat_mount_sy1` | minifat | on | fat_mount.asm |
| 0xB03C | 23 | `fat_mount_r32root` | minifat | on | fat_mount.asm |
| 0xB05C | 40 | `fat_mount_sy2` | minifat | on | fat_mount.asm |
| 0xB0A0 | 38 | `fat_mount_ncl` | minifat | on | fat_mount.asm |
| 0xB0C6 | 27 | `fat_mount_band` | minifat | on | fat_mount.asm |
| 0xB103 | 22 | `fat_mount_type` | minifat | on | fat_mount.asm |
| 0xB119 | 25 | `fat_mount_nfe` | minifat | on | fat_mount.asm |
| 0xB139 | 24 | `fat_mount_need12` | minifat | on | fat_mount.asm |
| 0xB164 | 126 | `fat_mount_needc` | minifat | on | fat_mount.asm |
| 0xB1E2 | 125 | `fat_mount_r32` | minifat | on | fat_mount.asm |
| 0xB264 | 38 | `fat_mount_ok` | minifat | on | fat_mount.asm |
| 0xB2F5 | 92 | `fat_mount_gsig` | minifat | on | gpt.inc |
| 0xB353 | 28 | `fat_mount_gesz` | minifat | on | gpt.inc |
| 0xB36F | 75 | `fat_mount_gwalk` | minifat | on | gpt.inc |
| 0xB3D8 | 36 | `fat_mount_goff` | minifat | on | gpt.inc |
| 0xB40B | 156 | `fat_seed_fsinfo` | minifat | on | fat_mount.asm |
| 0xB4A7 | 37 | `seed_nxt_hi` | minifat | on | fat_mount.asm |
| 0xB4CE | 31 | `seed_free` | minifat | on | fat_mount.asm |
| 0xB4ED | 38 | `seed_ncl` | minifat | on | fat_mount.asm |
| 0xB516 | 21 | `_dir_create` | minifat | on | dir_create.asm |
| 0xB52B | 40 | `dc_loop` | minifat | on | dir_create.asm |
| 0xB576 | 26 | `dc_z` | minifat | on | dir_create.asm |
| 0xB5A3 | 73 | `ds_32` | minifat | on | dir_create.asm |
| 0xB5EC | 86 | `ds_moved` | minifat | on | dir_create.asm |
| 0xB663 | 49 | `gf_scan` | minifat | on | fat_getfree.asm |
| 0xB694 | 46 | `gf_loop` | minifat | on | fat_getfree.asm |
| 0xB6CF | 36 | `gf_wide` | minifat | on | fat_getfree.asm |
| 0xB6F3 | 34 | `gf_full` | minifat | on | fat_getfree.asm |
| 0xB715 | 27 | `gf_scanned` | minifat | on | fat_getfree.asm |
| 0xB751 | 52 | `gf12_lp` | minifat | on | fat_getfree.asm |

### BDOS image at 0xE91E

| Address | Bytes | Function | Association | Interrupts | File |
| --- | ---: | --- | --- | --- | --- |
| 0xE92F | 53 | `fbase` | bdos | on | bdos_fbase.inc |
| 0xE964 | 82 | `functns` | bdos | on | bdos.asm |
| 0xE9C6 | 30 | `go_line` | bdos | on | bdos.asm |
| 0xEA14 | 39 | `disk_go` | bdos | on | bdos.asm |
| 0xEA59 | 31 | `dg_sorted` | bdos | on | bdos.asm |
| 0xEA81 | 21 | `dg_open` | bdos | on | bdos.asm |
| 0xEAC6 | 44 | `fcb_copyback` | bdos | on | bdos.asm |
| 0xEB1A | 29 | `ckconsol` | bdos | on | bdos_char.inc |
| 0xEB3D | 25 | `outchar` | bdos | on | bdos_char.inc |
| 0xEB56 | 22 | `outchr1` | bdos | on | bdos_char.inc |
| 0xEC04 | 21 | `ed_get` | bdos | on | bdos_edit.inc |
| 0xEC9D | 22 | `ed_ch` | bdos | on | bdos_edit.inc |
| 0xED22 | 258 | `bdos_line` | bdos | on | bdos.asm |
| 0xEE2E | 161 | `charbuf` | bdos | on | bdos.asm |
| 0xEECF | 32 | `bdos_stack` | bdos | on | bdos.asm |
| 0xEF07 | 36 | `srch_fcb` | bdos | on | bdos.asm |
| 0xEF5B | 36 | `bdos_fcb` | bdos | on | bdos.asm |
| 0xEF7F | 128 | `bdos_rec` | bdos | on | bdos.asm |

### Kernel lists in the shell bank

| Address | Bytes | Field | Association | File |
| --- | ---: | --- | --- | --- |
| 0x0200 | 10 | `READY0` | kernel-data | system.asm |
| 0x020A | 10 | `READY1` | kernel-data | system.asm |
| 0x0214 | 10 | `READY2` | kernel-data | system.asm |
| 0x021E | 10 | `READY_TOP` | kernel-data | system.asm |
| 0x0228 | 8 | `TCB_DISK` | kernel-data | system.asm |
| 0x0230 | 10 | `TCB_DISK_ITEM` | kernel-data | system.asm |
| 0x023A | 8 | `TCB_A` | kernel-data | system.asm |
| 0x0242 | 10 | `TCB_A_ITEM` | kernel-data | system.asm |
| 0x024C | 8 | `TCB_B` | kernel-data | system.asm |
| 0x0254 | 10 | `TCB_B_ITEM` | kernel-data | system.asm |
| 0x025E | 8 | `TCB_C` | kernel-data | system.asm |
| 0x0266 | 10 | `TCB_C_ITEM` | kernel-data | system.asm |
| 0x0270 | 8 | `TCB_D` | kernel-data | system.asm |
| 0x0278 | 10 | `TCB_D_ITEM` | kernel-data | system.asm |
| 0x0282 | 8 | `TCB_E` | kernel-data | system.asm |
| 0x028A | 10 | `TCB_E_ITEM` | kernel-data | system.asm |
| 0x0294 | 8 | `TCB_F` | kernel-data | system.asm |
| 0x029C | 10 | `TCB_F_ITEM` | kernel-data | system.asm |
| 0x02A6 | 8 | `TCB_G` | kernel-data | system.asm |
| 0x02AE | 10 | `TCB_G_ITEM` | kernel-data | system.asm |
| 0x02B8 | 8 | `TCB_IDLE` | kernel-data | system.asm |
| 0x02C0 | 10 | `TCB_IDLE_ITEM` | kernel-data | system.asm |
| 0x02CA | 8 | `TCB_SHELL` | kernel-data | system.asm |
| 0x02D2 | 10 | `TCB_SHELL_ITEM` | kernel-data | system.asm |
| 0x02DC | 2 | `PORT_TASK0` | kernel-data | system.asm |
| 0x02DE | 2 | `PORT_TASK1` | kernel-data | system.asm |
| 0x02E0 | 2 | `SHELL_FROM` | kernel-data | system.asm |
| 0x02E2 | 1 | `SHELL_RAN` | kernel-data | system.asm |
| 0x02E3 | 1 | `q_count` | kernel-data | system.asm |
| 0x02E4 | 1 | `q_head` | kernel-data | system.asm |
| 0x02E5 | 1 | `q_tail` | kernel-data | system.asm |
| 0x02E6 | 4 | `q_waiters` | kernel-data | system.asm |
| 0x02EA | 2 | `disk_waiter` | kernel-data | system.asm |
| 0x02EC | 2 | `cq0_head` | kernel-data | system.asm |
| 0x02EE | 2 | `cq1_head` | kernel-data | system.asm |
| 0x02F0 | 1 | `conin_port` | kernel-data | system.asm |
| 0x02F1 | 2 | `wait_tx0` | kernel-data | system.asm |
| 0x02F3 | 2 | `wait_tx1` | kernel-data | system.asm |
| 0x02F5 | 1 | `SHELL_WAIT` | kernel-data | system.asm |
| 0x02F6 | 3338 | `CLIENT_HAVE` | kernel-data | system.asm |

### Common and shell data fields

| Address | Bytes | Field | Association | File |
| --- | ---: | --- | --- | --- |
| 0x9893 | 80 | `line` | monitor | monitor.asm |
| 0x98E3 | 512 | `secbuf` | monitor | monitor.asm |
| 0x9B1E | 32 | `dirent` | monitor | monitor.asm |
| 0x9B85 | 128 | `xm_pkt` | monitor | monitor.asm |
| 0x9C2C | 88 | `cwd_path` | monitor | monitor.asm |
| 0x9CA2 | 512 | `drv_tab` | monitor | monitor.asm |
| 0x9EA2 | 192 | `lck_tab` | monitor | monitor.asm |
| 0x9F77 | 36 | `bd_fcb` | bdos-disk | monitor.asm |
| 0x9F9B | 128 | `bd_rec` | bdos-disk | monitor.asm |
| 0xFB00 | 256 | `asci0RxBuffer` | asci | system.asm |
| 0xFC00 | 128 | `asci0TxBuffer` | asci | system.asm |
| 0xFD00 | 256 | `asci1RxBuffer` | asci | system.asm |
| 0xFE00 | 128 | `asci1TxBuffer` | asci | system.asm |
| 0xF000 | 1 | `asci0RxCount` | asci | asci.inc |
| 0xF001 | 2 | `asci0RxIn` | asci | asci.inc |
| 0xF003 | 2 | `asci0RxOut` | asci | asci.inc |
| 0xF005 | 1 | `asci0RxLock` | asci | asci.inc |
| 0xF006 | 1 | `asci0TxCount` | asci | asci.inc |
| 0xF007 | 2 | `asci0TxIn` | asci | asci.inc |
| 0xF009 | 2 | `asci0TxOut` | asci | asci.inc |
| 0xF00B | 1 | `asci0TxLock` | asci | asci.inc |
| 0xF00C | 1 | `asci1RxCount` | asci | asci.inc |
| 0xF00D | 2 | `asci1RxIn` | asci | asci.inc |
| 0xF00F | 2 | `asci1RxOut` | asci | asci.inc |
| 0xF011 | 1 | `asci1RxLock` | asci | asci.inc |
| 0xF012 | 1 | `asci1TxCount` | asci | asci.inc |
| 0xF013 | 2 | `asci1TxIn` | asci | asci.inc |
| 0xF015 | 2 | `asci1TxOut` | asci | asci.inc |
| 0xF017 | 1 | `asci1TxLock` | asci | asci.inc |
| 0xF86E | 2 | `pxCurrentTCB` | kernel-data | nucleus.asm |
| 0xF870 | 1 | `in_kernel` | kernel-data | nucleus.asm |
| 0xF872 | 1 | `nest_depth` | kernel-data | nucleus.asm |
| 0xF873 | 1 | `entry_kind` | kernel-data | nucleus.asm |
| 0xF878 | 2 | `spur_hits` | kernel-data | nucleus.asm |
| 0xF87A | 1 | `asci0_rx_wake` | asci | nucleus.asm |
| 0xF87B | 1 | `asci1_rx_wake` | asci | nucleus.asm |
| 0xF87C | 1 | `svc_slot` | kernel-data | nucleus.asm |
| 0xF87D | 1 | `svc_port` | kernel-data | nucleus.asm |
| 0xF87E | 2 | `svc_arg` | kernel-data | nucleus.asm |
| 0xFA10 | 1 | `dma_src_bbr` | kernel-data | system.asm |
| 0xFA11 | 1 | `dma_dst_bbr` | kernel-data | system.asm |
| 0xFA12 | 2 | `dma_src` | kernel-data | system.asm |
| 0xFA14 | 2 | `dma_dst` | kernel-data | system.asm |
| 0xFA16 | 2 | `dma_len` | kernel-data | system.asm |
| 0xFA46 | 2 | `tick_count` | kernel-data | system.asm |

### FAT BSS

| Address | Bytes | Field | Association | File |
| --- | ---: | --- | --- | --- |
| 0xB82F | 512 | `fatwin` | minifat | fat_bss.asm |
| 0xBA2F | 4 | `fat_winsect` | minifat | fat_bss.asm |
| 0xBA33 | 1 | `fat_wflag` | minifat | fat_bss.asm |
| 0xBA34 | 4 | `dir_sclust` | minifat | fat_bss.asm |
| 0xBA38 | 4 | `dir_clust` | minifat | fat_bss.asm |
| 0xBA3C | 4 | `dir_sect` | minifat | fat_bss.asm |
| 0xBA40 | 2 | `dir_ofs` | minifat | fat_bss.asm |
| 0xBA42 | 2 | `dir_ptr` | minifat | fat_bss.asm |
| 0xBA44 | 4 | `fat_found_sclust` | minifat | fat_bss.asm |
| 0xBA48 | 4 | `fat_found_size` | minifat | fat_bss.asm |
| 0xBA4C | 4 | `clst_cache_sclust` | minifat | fat_bss.asm |
| 0xBA50 | 2 | `clst_cache_ci` | minifat | fat_bss.asm |
| 0xBA52 | 4 | `clst_cache_clst` | minifat | fat_bss.asm |
| 0xBA56 | 4 | `fat_cwd` | minifat | fat_bss.asm |
| 0xBA5A | 16 | `fat_work` | minifat | fat_bss.asm |
| 0xBA6A | 1 | `fat_gptmark` | minifat | fat_bss.asm |
| 0xBA6B | 16 | `pack_sv` | minifat | fat_bss.asm |
| 0xBA7B | 4 | `fat_last_clst` | minifat | fat_bss.asm |
| 0xBA7F | 4 | `fat_fsi_lba` | minifat | fat_bss.asm |
| 0xBA83 | 1 | `fat_fsi_dirty` | minifat | fat_bss.asm |
| 0xBA84 | 9596 | `fat_bss_end` | minifat | bss_end.asm |

### Monitor strings longer than 20 bytes

| Address | Bytes | Field | Association | File |
| --- | ---: | --- | --- | --- |
| 0x4E40 | 86 | `s_hw` | monitor | monitor.asm |
| 0x4E96 | 47 | `s_yright` | monitor | monitor.asm |
| 0x4EC5 | 37 | `s_hint` | monitor | monitor.asm |
| 0x4EEA | 846 | `s_help_head` | monitor | monitor.asm |
| 0x5238 | 77 | `s_led` | monitor | monitor.asm |
| 0x52A8 | 25 | `s_need` | monitor | monitor.asm |
| 0x52DB | 23 | `s_unk` | monitor | monitor.asm |
| 0x538C | 43 | `s_nofmt` | monitor | monitor.asm |
| 0x53C0 | 20 | `s_wait` | monitor | monitor.asm |
| 0x5402 | 56 | `s_gpthaz` | monitor | monitor.asm |
| 0x543A | 46 | `s_gptask` | monitor | monitor.asm |
| 0x608C | 34 | `s_mkuse` | monitor | monitor.asm |

## Vector table

| Address | Target | Source |
| --- | --- | --- |
| 0xFFE0 | 0xF794 `spur_isr` | INT1 |
| 0xFFE2 | 0xF794 `spur_isr` | INT2 |
| 0xFFE4 | 0xF207 `prt0_isr` | PRT0 |
| 0xFFE6 | 0xF794 `spur_isr` | PRT1 |
| 0xFFE8 | 0xF794 `spur_isr` | DMA0 |
| 0xFFEA | 0xF794 `spur_isr` | DMA1 |
| 0xFFEC | 0xF794 `spur_isr` | CSI/O |
| 0xFFEE | 0xF216 `asci0_isr` | ASCI0 |
| 0xFFF0 | 0xF21B `asci1_isr` | ASCI1 |
| 0xFFF2 to 0xFFFE | 0xF794 `spur_isr` | Unused internal slots |

## Stacks and page zero

| Item | Address | Association | Interrupts |
| --- | --- | --- | --- |
| Disk stack top | 0xE11E | disk | on, except in a syscall |
| Idle stack top | 0xE51E | kernel | on, then halt |
| Shell stack top | 0xE91E | monitor | on, except in a syscall |
| BIOS WBOOT | 0xFF03 | bios | on |
| Kernel stack top | 0xFFDE | kernel | off during the frame |
| Task canary | 129 bytes under the task top | kernel | |
| Kernel canary | 0xFF5D, byte 0x5A | kernel | |
| Warm jump | client 0x0000 to 0xE000 | ccp | on |
| BDOS jump | client 0x0005 to 0xE924 | bdos | on |
| NMI byte | 0x0066 is inside the FCB. NMI is not handled | system | off on entry |

## Limits of this report

The byte counts come from the symbol map. They are not a disassembly of each routine. The product BIOS table is at `0xFF00`. `WBOOT` is at `0xFF03`. `0xE900` is not the product CCP stack. The shell stack top is `CCP_ORG` in `build/images/product/system.map`. Host proof bodies between 0x39A2 and 0x4E0A are in the product bank and are not the boot task. The seated chip is the burn recorded in `docs/bench/board-test.md`. It does not match this map. This file is not a pass record for the host check. A host ticks run enters `start` and does not run planload.

A host help run printed the flash help line and a prompt, then hit the tick counter. A host flash run stopped at ROM 0x0003 with `rom flash entry`. Neither run is a pass record. The full product check was not run.

