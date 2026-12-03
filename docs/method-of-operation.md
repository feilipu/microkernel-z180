# Method of operation

This is the machine in `drives-consoles/`. The diagram is `docs/components.svg`. Earlier directories are complete images of the same mechanisms at the point each one was proved. They are listed in `README.md`. A procedure below names the file that implements it.

The processor is a Z8S180. Internal I/O is relocated to `0xC0`. The clock the image programs is the doubled 18.432 MHz crystal, 36.864 MHz. The PRT divides that by 20. Reload 7199 is a 256 Hz tick (`drives-consoles/z180.inc:33–38`).

Both ASCI channels are 115200 baud, 8 data bits, no parity, 2 stop bits. The bit clock is `36864000 / 10 / 2 / 16`: PS = 0 is `/10`, `SS_DIV_2` is `/2`, DR = 0 is `/16`, so `CNTLB` is `0x01` on both ports. The frame is 11 bit times, `36864000 / 115200 * 11` = 3520 T-states (`drives-consoles/z180.inc:36`, `CHAR_T`). The adapted init writes `CNTLA_MODE_8N2` (`0x05`). ASCI1's shipped init still loads the 9600 divisor; the image overwrites `CNTLB1` with `0x01` after that call.

## 1. Address space

`CBAR = 0xF0` splits the 64 KB logical space into two pieces (`drives-consoles/proof.asm:2–10`, `drives-consoles/z180.inc:40–42`):

| Logical range | What selects it | What lives there |
| --- | --- | --- |
| `0x0000`–`0xEFFF` | `BBR`, 4 KB pages | The bank window. Five banks each hold their own copy. |
| `0xF000`–`0xFFFF` | `CBR = 0xF0` | Common Area 1. One physical copy, visible in every bank. |

There is no Common Area 0. The bank boundary in `CBAR` is 0, so the whole window below `0xF000` moves when `BBR` changes.

`BANK_0` in the sources is the system bank, `BBR = 0x80` (`drives-consoles/z180.inc:48`). User banks are `0x90` (console A), `0xA0` (console B), and `0xB0` (task C). `0xC0` is a spare bank that spawn may write and that the filesystem does not occupy (`drives-consoles/spawn.asm:1–8`).

Inside one bank window the image is laid out as follows (`drives-consoles/proof.asm:6–10`):

| Logical range | Resident |
| --- | --- |
| `0x0000`–`0x01FF` | Reset stub, then the task DMA buffers. `plant_page0` then writes the CP/M jumps, the BIOS table, the RST slots, and the NMI jump into a user bank. The default FCB is zeroed and the NMI jump is planted again at `0x0066`, because the FCB overlaps that address. |
| `0x0200`–`0x03FF` | Ready lists and TCBs. The scheduler reads and writes these only while `BBR` is the system bank. |
| `0x0400` up to the BDOS stub | Mini-FAT, the disk ROM, the disk thread, spawn, and the task bodies. `CODE_ORIGIN` is `0x0400` (`drives-consoles/z180.inc:57`). |
| `CCP_ORG`–`0xEFFF` | The per-bank BDOS stub. `CCP_ORG` is `0xF000` minus the stub length, measured by `drives-consoles/size.asm`. |
| `0xF000`–`0xFFFF` | ASCI rings, the generated ASCI driver, the nucleus, the kernel stack, the vector table. |

The kernel stack grows down from `0xFFDE` and is 128 bytes (`drives-consoles/z180.inc:42–43`). The byte under that stack is the kernel canary. The interrupt table is at `0xFFE0`, with `I = 0xFF` and `IL = 0xE0`. PRT0, ASCI0, and ASCI1 vectors are `0xE4`, `0xEE`, and `0xF0` added to that base (`drives-consoles/z180.inc:104–106`).

A task stack lives in the bank window, so its saved SP is below `0xF000`. The entry path rejects a stack that has climbed into common (`drives-consoles/nucleus.asm:84–85`).

Two writes of `BBR` switch banks. Both are in the nucleus. `task_bbr_system` maps `BANK_0` and the next instruction loads the kernel SP. `task_bbr_task` maps the task and the next instruction is `ld sp, hl`. Kernel-mode entry does neither write.

## 2. Boot

Three images cover boot. They are not linked into one binary. Each one starts at address 0 of its own image.

### 2.1 Flash, BBR left at 0

`startup/smoke.asm` is the image that runs from the socketed flash. It writes `CBAR = 0xF0` once and leaves `BBR` at `0x00`, which is the reset value (`startup/smoke.asm:1–9`). Writing `0x80` at that point would fetch the next instruction from RAM and leave the flash. The doubler, the 256 Hz PRT reload, and the ASCI0 banner are in this file. The bench sheet is `docs/bench-inventory.md`. The burn steps are `docs/first-burn.md`.

### 2.2 Copy into RAM, then commit BBR

`bank-loader/loader.asm` is the flash-to-RAM loader. Page zero is the z88dk Z180 template. Console output is `asm_asci0_init` / `asm_asci0_putc`. Flash at physical 0 and the system bank at physical `0x80000` are never in the logical window together, so the copier lives in Common Area 1. Each chunk is read into a bounce buffer there, then written to the destination bank (`bank-loader/loader.asm:12–17`). After both checksum pairs match, `bbr_commit` writes `BBR = 0x80` and jumps to the RAM copy.

`bank-loader` includes `startup/z180.inc`. That is the one cross-directory include in the tree (`bank-loader/Makefile:17`).

### 2.3 Install banks and enter the scheduler

Once `drives-consoles` is the loaded image, its reset stub is the boot of that image (`drives-consoles/proof.asm:22–38`):

1. Disable interrupts.
2. Relocate internal I/O to `0xC0`.
3. Write `CBAR = 0xF0`, `BBR = 0`, `CBR = 0xF0`.
4. Load the kernel stack, set `I = 0xFF`, `IL = 0xE0`, and select interrupt mode 2.
5. Jump to `proof_main`.

`proof_main` (`drives-consoles/proof.asm:71–193`) then:

1. Stores the kernel canary, maps the system bank, and sets `in_kernel`.
2. Initialises ASCI0 and ASCI1 and starts PRT0 at reload 7199.
3. Enables interrupts. The kernel stack is already `STACK_TOP` and `in_kernel` is already set, so a strike during the copy is kernel mode and does not save a task SP. The copy runs enabled so the host poll can advance the DMA.
4. `install_bank` cycle-steal DMA-copies logical `0x0000`–`0xEFFF` into the system bank and into `0x90`, `0xA0`, `0xB0`, and `0xC0`. Source bank base is 0, which is the image just loaded.
5. `spawn_prove` checks the refusal rules. `plant_page0` writes the CP/M page into banks A, B, and C. A successful `spawn_image` also plants that page in its destination, including the spare.
6. Four ready lists are initialised. Five threads are given a stacked register image and inserted: the disk thread at priority 2, tasks A, B, and C at priority 1, and the idle thread at priority 0.
7. `jp nu_decision` runs the first thread. That decision is the end of boot.

The cycle-steal DMA primitive that a warm boot uses is `cpm-personality/wboot.asm`. That entry starts with `di`, switches to the kernel stack, sets `in_kernel`, and only then enables interrupts for the copy. In `drives-consoles`, `wboot` is `FN_KILL` while `com_mode` is set, and `nu_fail` with `W` otherwise. Page zero still points at it. The copier to read for a real warm boot of a resident CCP is the one in `cpm-personality`.

## 3. Task life cycle

A thread is a TCB plus a register image on a stack in its bank. The TCB fields are SP, BBR, I, priority, state, a one-byte syscall result flag, the result byte, and a list item (`drives-consoles/z180.inc:80–88`). State is `READY` (0) or `BLOCKED` (1). TCBs sit at fixed addresses in the system bank: disk, A, B, C, idle (`drives-consoles/z180.inc:93–97`). `pxCurrentTCB` in common memory points at the running one.

### 3.1 Create

`build_frame` (`drives-consoles/proof.asm:250`) maps the thread's bank, plants the task canary, and pushes a FreeRTOS Z180 register image: PC, AF, a synthesised IFF word, then the remaining registers. The IFF word is `ld a, 0x7F` / `inc a`, which sets the overflow flag. The restore treats overflow as "interrupts were enabled" (`drives-consoles/nucleus.asm:6–9`). The list item is inserted at the tail of that priority's ready list.

Spawn of a COM image is a placement, not a new TCB. `spawn_image` accepts a user bank or the spare bank, refuses a zero length, a length past `CCP_ORG - 0x0100`, and the system bank, and DMA-copies the bytes to `0x0100` of the destination. On success it calls `plant_page0` in that bank. Refusal returns `A = 0xFF` and writes nothing. The host proof then runs the planted COM on banks B and C, one console each. `jp 0` at the end of that COM is a warm boot. z88dk-ticks zeroes its cycle counter when PC returns to the start address, so the banner's last number is only the tail after that jump. `MAX_CYCLES` in the drives host-io file is the highest cycle count the model saw.

### 3.2 Run

`nu_decision` wakes any console whose ring has a byte, checks the kernel canary, then walks ready lists from `READY_TOP` downward (`drives-consoles/nucleus.asm:554–588`). The first list with a non-zero count is taken. `select_next` returns that list's next owner. A TCB whose state is blocked at that point stops in `fail_spin`. A blocked thread is removed from its list when it blocks, so a healthy list contains ready threads only.

`task_resume` loads SP, BBR, and I from the TCB, writes `BBR`, switches to that stack, pops the image, and rewrites `IL` to `0xE0` before the enable. The enable is `ei` / `ret` or `ei` / `reti`. A syscall return patches A in the image and uses `ret`. An interrupt return uses `reti`. `entry_syscall` rewrites `IL` before its own `ei`, because dispatch runs enabled. A task that stored another `IL` still vectors at the common table on the next interrupt.

### 3.3 Block and wake

`mark_blocked` sets `STATE_BLOCKED` and unlinks the list item. `wake_ready` sets `STATE_READY` and inserts the item at the tail of the thread's priority list.

Console input blocks on an empty ring and arms `wait0` or `wait1` with the caller's TCB. Before the decision runs, the nucleus reads the wake flag again. A byte that arrived in that window is taken and the thread stays ready. `wake_consoles` performs the same take for a thread that is already blocked.

`console-io` and `cpm-personality` wake a CONIN waiter on ASCI0 only. In `cpm-personality`, `sys_conin` on a nonzero port returns `A = 0x1A` and does not block. `console-io` `sys_conin` calls `asm_asci0_getc` only. The per-port queue is this image.

`FN_CONST` on an empty ring does not block. It leaves the caller ready and switches. `FN_YIELD` does the same with result 0.

A disk user blocks in `FN_DISK` until the disk thread executes `FN_DONE`.

### 3.4 Stop

This image has no thread-delete call. A proof ends by writing `PORT_STOP` and jumping to `proof_done`, or by `nu_fail` with a letter in E. The idle thread is the ready thread of last resort. An empty ready set stops in `fail_empty`.

## 4. Syscall path

Page zero of a user bank is `JP` at address 0 to `wboot`, and `JP` at address 5 to `_cpm_bdos_fbase` (`drives-consoles/proof.asm:230–247`). A task reaches BDOS with `call 0x0005` (`drives-consoles/tasks.asm:429–431`).

`_cpm_bdos_fbase` is the CPM-IDE fragment `cpm22bdos.asm` lines 170–217, copied unchanged into `bdos_fbase.inc`. It indexes `functns` in the stub (`drives-consoles/bdos.asm:37–43`).

| BDOS function | Where it runs |
| --- | --- |
| 0 warm boot | `wboot` in the stub. In this image that stops the proof. |
| 1, 2, 11 console | `const`, `conin`, `conout` call `syscall` with `FN_CONST`, `FN_CONIN`, `FN_CONOUT`. |
| 10 line editor | `go_line` calls the CPM-IDE `ed_line` in this bank (`drives-consoles/bdos.asm:50–68`). |
| 13–24 and 33–35 | `disk_go`. The disk thread runs the ROM. |
| 25, 26, 32 | Stay in this bank: current drive, DMA address, user number (`drives-consoles/bdos.asm:8–9`). |
| 27–31, 36–37, 40 | `not_ready`, status `0x00FF`. |
| 38, 39 | Return the zero status the fbase stored. |

`bind_port` selects the console. Bank `0xA0` is ASCI1. Every other bank, including console A, is ASCI0 (`drives-consoles/bdos.asm:100–107`). Register C of a console syscall is the function. Register B is the port. Register E is the small argument (`drives-consoles/z180.inc:113–121`).

`syscall` (`drives-consoles/nucleus.asm:49–70`) disables interrupts, saves B and E, and pushes the same register image an interrupt pushes. `task_join` then:

- If `in_kernel` is already set, takes `kmode_entry`. A syscall from kernel mode stops in `fail_svc` (`drives-consoles/nucleus.asm:138–139`).
- Otherwise saves the task SP, BBR, and I, maps `BANK_0`, loads the kernel stack, sets `in_kernel`, enables interrupts, and enters `svc_dispatch` (`drives-consoles/nucleus.asm` `entry_syscall`).

`svc_dispatch` (`drives-consoles/nucleus.asm:202–218`) selects one of `sys_accept`, `sys_done`, `sys_const`, `sys_conin`, `sys_conout`, `sys_disk`, `sys_yield`. Any other function stops in `fail_svc`.

A result returns through `return_a`, which stores the byte in the TCB and resumes that same thread, or through `return_switch`, which stores the byte and calls `nu_decision` so another ready thread can run. On resume the byte is written into the stacked A (`drives-consoles/nucleus.asm:708–714`).

Console output calls `asm_asci0_putc` or `asm_asci1_putc`. Console input calls `asm_asci0_getc` or `asm_asci1_getc`. Those bodies are the z88dk SCZ180 driver, generated into `asci.inc` by `drives-consoles/host/z88dk_adapt.py`. The nucleus calls them and does not reimplement the ring.

## 5. Interrupt path

Mode 2 delivers PRT0, ASCI0, and ASCI1 through the table at `0xFFE0`. The stubs `prt0_isr`, `asci0_isr`, and `asci1_isr` push AF, record the source, and build the register image (`drives-consoles/nucleus.asm:18–46`).

On the task path, a PRT source clears the timer before the bank switch: `in0 TCR`, then `in0 TMDR0L` (`drives-consoles/nucleus.asm:94–96`). That pair is the `asm_system_tick` clear, written at this site. The task stack is still the mapped stack. Then `task_bbr_system` maps `BANK_0`.

After `in_kernel` is set (`drives-consoles/nucleus.asm` `tick_flag`):

- Source syscall enables and enters `svc_dispatch`.
- Any other source calls `serve` while interrupts are still off, then enables and enters `nu_decision`. The ASCI driver enables after `in0 RDR` and at the transmit label. The status/data pair stays off. PRT's count stays off until the `ei` after `serve`.

`serve` (`drives-consoles/nucleus.asm:177–197`) is the top half:

- ASCI0 calls `asm_asci0_interrupt`. ASCI1 calls `asm_asci1_interrupt`. The generated driver stores the byte and sets `asci0_rx_wake` or `asci1_rx_wake`, then `ret`. The driver's own `ei` / `ret` pair is not what returns from the interrupt. The nucleus returns.
- PRT counts `prt_ticks` and issues the TCR / TMDR0L clear pair again.

Kernel-mode entry runs when `in_kernel` is already set (`drives-consoles/nucleus.asm:133–149`). The image was pushed on the kernel stack. This path does not write a TCB and does not write `BBR`. It increments `nest_depth`, calls `serve`, decrements the depth, pops the image, and `reti`. Depth at or above `NEST_LIMIT` (4) stops in `fail_nest`. The ASCI top half does not touch a TCB (`drives-consoles/nucleus.asm:14`).

A kernel enable runs only after the kernel stack is the live stack and `in_kernel` is already 1. Task resume clears `in_kernel` before its `ei`. The epilogue is `ei` / `ret` or `ei` / `reti`. `docs/ei-landing.md` is the map of which regions are critical and why each enable has the shape it has.

## 6. Disk path

One disk thread owns the filesystem. Its body is `disk_thread` in `drives-consoles/disk.asm`. It is priority 2, so a ready disk thread runs ahead of users and behind nobody in this image (list 3 exists and stays empty). The comment at the top of that file is the rule: this thread is the only caller of mini-FAT, it runs one request at a time, and it does not take record locks.

### 6.1 From the user bank

`disk_go` (`drives-consoles/bdos.asm:113–145`) runs in the caller's bank with interrupts disabled while it stages the request:

- Functions 13, 14, and 24 pass E and do not copy an FCB.
- Function 18 does not stage DE.
- Functions 21 and 34 copy the 128-byte DMA record in before the call.
- Other staged calls copy 36 bytes of FCB into `bdos_fcb` inside `disk_ctx`.
- Then `syscall` with `FN_DISK`.

`sys_disk` queues the caller's TCB. `disk_waiter` is the one request in service. Up to `Q_SLOTS` (2) further callers wait in `q_waiters`. Another caller stops in `fail_queue`. If the disk thread is blocked in `FN_ACCEPT`, the oldest queued TCB becomes `disk_waiter` and the thread is woken with `A = 1`. If the disk thread is already running, the new caller stays queued. The user is marked blocked either way. `disk-filesystem` is one client: its `sys_done` always wakes `TCB_CLIENT` and does not use this queue.

### 6.2 On the disk thread

The thread clears the FAT bss, calls `fat_mount`, then `disk_letters`. v1 does not scan A: through P:. It records cluster 2 and cluster 6, calls the linked `clst2sect` and `fat_move_window`, and requires the window to start with `H` for cluster 2 and `O` for cluster 6. Those are HELLO and ONLYB in the host fixture from `mkfat.py`. A mismatch is `nu_fail` with `L`. `fat_mount` does not write that table. A later function 13 sees the volume already mounted, so the letters stay. The clear length is `__bss_compiler_size - 1` from the link map.

The loop is `FN_ACCEPT`. On a request, `ctx_pull` DMA-copies `disk_ctx` from the user bank into the system bank at the same logical address (`drives-consoles/disk.asm:104–133`). `rom_go` indexes `romfns` with the function number and jumps to the CPM-IDE disk ROM (`drives-consoles/disk.asm:19–28`). `ctx_push` copies the context back. `FN_DONE` wakes the user with result 0 from the disk thread's point of view. The user's BDOS status is the HL the ROM returned, stored in `disk_ctx` before the copy back.

After `FN_DISK` returns, the stub copies an opened FCB or a read record back to the caller's addresses (`drives-consoles/bdos.asm:146–210`).

### 6.3 Sectors, and the card

In this image `ide_read_sector` and `ide_write_sector` are `drives-consoles/ramdisk.asm`. A write increments `write_hits` and then both calls write the LBA and a command byte to host ports. Command 1 reads. Command 2 writes. Carry is set when the model accepts the command (`drives-consoles/ramdisk.asm:15–47`). The ticks model supplies the bytes from a FAT16 image built by `drives-consoles/host/mkfat.py`.

Mini-FAT is the z88dk classic sources linked by `mk/z88dk_link.py`. This image links `libsrc/classic/minifat/fat_bss.asm`, `z80/fatfs.asm`, `z80/fat_mount.asm`, `z80/dir_create.asm`, `z80/dir_zap.asm`, and `z80/fat_getfree.asm`.

The card-ready wait is host-proven in `disk-filesystem`. `proof.asm` includes `sdtime.asm`. `wait_ready` polls `asm_sd_read_byte` until the byte is `0xFF` or the elapsed tick count reaches 1024. `prt_ticks` is a 16-bit word. `load_ticks` and `store_ticks` read and write it with interrupts off. Elapsed time is `now - start` in modular arithmetic, so a wrap does not expire the wait early and does not extend it. The client starts that wait at the natural phase, at a counter of `0xFF00`, and at `0x00FF`. Each result has to land in the slack band around 1024. 1024 ticks at 256 Hz is 4 seconds. 256 ticks is 1 second. A miss stores `ERR_CARD_REMOVED` (`0x02`), which is `STA_NODISK`, from `disk-filesystem/sdconst.inc`.

`asm_sd_read_byte` is the routine that wait calls. `asm_sd_read_block`, `asm_sd_write_block`, and the published `diskio_sd.c` glue are linked or named and are not called by the proof. The block transfer is silicon and port work. The published C wait is the gap `diskio-bounded-wait` in `docs/z88dk-additions.md`. The named-file bytes the client checks come from `ramdisk.asm` (`ide_read_sector`).

The sector backend `drives-consoles` links is `ramdisk.asm`. That image does not link the CSI/O modules.

## 7. Where a shipped file is included

| Shipped source | Generated name | Linked by |
| --- | --- | --- |
| z88dk `crt_page_zero_z180.inc`, reset `push af` removed | `page0.inc` | `bank-loader` only |
| z88dk ASCI0 init and putc, buffers | `asci_ca1.inc` | `bank-loader` only |
| z88dk SCZ180 ASCI interrupt, getc, putc, init, both ports | `asci.inc` | `console-io` and every later image |
| CPM-IDE `cpm22bdos.asm` lines 170–217, 411–597, 2278–2459 | `bdos_fbase.inc`, `bdos_char.inc`, `bdos_edit.inc` | `cpm-personality` and `drives-consoles`, in the user-bank stub |
| CPM-IDE `cpm22bdos.asm` lines 731–2271 and 2461–4024, then the e2d17b2 grown-size publish and `zero_gap` fill | `bdos_disk.inc` | `drives-consoles`, in `BANK_0` |
| z88dk classic minifat, the file list in `docs/z88dk-additions.md` | linked objects | `disk-filesystem`, and the BDOS subset in `drives-consoles`, in `BANK_0` |
| z88dk `libsrc/target/scz180/device/csio/z180/csio_sd_*.asm` and `libsrc/l/util/8-8080/l_mirror.asm` | linked objects | `disk-filesystem` |
| `disk-filesystem/sdconst.inc` | source file (`diskio-bounded-wait`) | `disk-filesystem` (`sdtime.asm` reads the constants) |

ASCI and page zero are still generated by `host/z88dk_adapt.py` in the component that includes the fragment. Minifat and CSI/O are linked by `mk/z88dk_link.py`. The z88dk tree is `/home/phillip/src/z88dk`. The CPM-IDE tree is `/home/phillip/src/CPM-IDE`. `docs/reuse.md` is the line-by-line account. `docs/z88dk-additions.md` is the list of gaps.

## 8. Finding the line

Open `drives-consoles/` for the procedure in sections 3 through 6. Open the directory named in section 7 when the line is a generated include or the card wait. Open `startup/` or `bank-loader/` for section 2. The same label in an earlier directory is that mechanism on the day it was proved. The copy the full machine runs is the one in `drives-consoles`.

## 9. Console switch, drive map, relog

Switching consoles, choosing which directories a bank sees, and restarting one failed bank are proved in `bank-switch/`. That image is not the socket image. `rom/sc131.bin` still packs `drives-consoles`. The operator answers and the line references are `docs/console-and-disks.md`.
