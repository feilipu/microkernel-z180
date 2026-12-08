# Method of operation

This is the machine in `src/`. The monitor is a task on this kernel. The command loop is `docs/architecture/monitor.md`.

![System image: common memory, the system bank, and a user bank](../diagrams/components.svg)

The frozen stages under `tests/` are complete images of the same mechanisms at the point each one was proved. They are listed in `docs/design/history.md`. A procedure below names the file that implements it.

The processor is a Z8S180. Internal I/O is relocated to `0xC0`. The clock is a prerequisite. Every image runs at 36.864 MHz from the doubled 18.432 MHz crystal. The PRT divides that by 20. Reload 7199 is a 256 Hz tick (`src/kernel/z180.inc`, `docs/architecture/targets.md`).

Both ASCI channels are 115200 baud, 8 data bits, no parity, 2 stop bits. The bit clock is `36864000 / 10 / 2 / 16`: PS = 0 is `/10`, `SS_DIV_2` is `/2`, DR = 0 is `/16`, so `CNTLB` is `0x01` on both ports. The frame is 11 bit times, `36864000 / 115200 * 11` = 3520 T-states (`src/kernel/z180.inc:62`, `CHAR_T`). The adapted init writes `CNTLA_MODE_8N2` (`0x05`). ASCI1's shipped init still loads the 9600 divisor; the image overwrites `CNTLB1` with `0x01` after that call.

## Sizes and times

The clock is 36.864 MHz.
The PRT counts that clock divided by 20.
Reload 7199 makes one tick 7200 counts.
That period is 144000 T-states and 256 Hz.
One tick is 3.90625 ms.
`TICK_T` and `TICK_HZ` are in `src/kernel/z180.inc`.

One character is 11 bit times.
That frame is 3520 T-states, which is 95.5 µs.
The receive holding register holds one byte.
Service must take that byte inside one character time.
`CHAR_T` is 3520.
The shell image programs this same reload.

| Priority | Band | Who runs |
| --- | --- | --- |
| 3 | Highest task | The monitor. Hardware service stays above every task. |
| 2 | Disk | The one disk thread. |
| 1 | Client | CP/M tasks. Round-robin stays inside this list. |
| 0 | Idle | Idle executes `HALT`. |

## Product banks

The product map is `src/kernel/z180.inc`. The same table is in `docs/architecture/targets.md`. The kernel has no RAM bank. SRAM holds the shell and seven CP/M clients.

| Bank | `BBR` | Role |
| --- | --- | --- |
| shell | `0xF0` | Shell. Physical `0xF0000`–`0xFEFFF`. Boot loads it from flash. |
| 1 | `0x80` | CP/M client 0. |
| 2 | `0x90` | CP/M client 1. |
| 3 | `0xA0` | CP/M client 2. |
| 4 | `0xB0` | CP/M client 3. |
| 5 | `0xC0` | CP/M client 4. |
| 6 | `0xD0` | CP/M client 5. |
| 7 | `0xE0` | CP/M client 6. |

The microkernel lives in common RAM. The shell is a task. The disk thread and idle run in the shell bank and share its page zero. A TRAP kills the task that is current. There is no recovery task when that task is the shell. `JP 0` while the shell is current drops the card hold, reloads the shell stack, and restarts the command loop. `JP 0` in the disk thread or in idle kills that task. The scheduler walk lives in the shell bank. A client cannot fetch it. The scheduler maps that bank before the walk.

The shell bank holds the shell program and the 512-byte disk buffer. The ASCI rings are in common RAM at `0xFB00`–`0xFE7F`. Serve does not switch `BBR` to touch them. Boot copies the disk server into the shell bank. A client calls the disk through the common syscall. The shell's own file commands take `FN_DLOCK` first, so the disk thread does not start a request while the shell touches the card.

Common RAM keeps the switch, the interrupt code, and the tick count. The ready lists and the TCBs stay at `0x0200` in the shell bank. They are not in common RAM.

Boot loads the shell into `BBR` `0xF0`. It leaves banks `0x80` through `0xE0` empty. `cpm` copies one client into the asked bank and returns to the shell prompt. The kernel stays in common RAM.

The CCP is linked at logical `0xE000`. The BDOS base is `0xE900`. The standard entry is the `JP` at `0xE906`. `cpm` DMA-copies `0x1000` bytes from the flash window at `BBR` 0, logical `0xE000`, into the asked bank. That window is not CP/M bank 0. `cpm 0` is refused. The task PC is the CCP. The task frame sits under `CCP_ORG`. That symbol is `0xE900` in `build/images/product/system.map`. The word at `0x0001` is the common BIOS warm slot at `0xFF03`. The word at `0x0006` is `0xE906`. Console programs enter the BIOS table. Disk calls use the BDOS.

The product disk thread mounts the card on the first request. Boot copies the ROM window into the shell bank. The disk task and the idle task run in that bank. A frame built in flash returns to address 0.

`disk_clear` zeros the FAT work area in that bank. `reap_tab` is in the shell bank. Its address is the symbol in `build/images/product/system.map`. A store with `BBR` 0 hits the ROM copy. That store does not change the RAM copy.

`nu_decision` walks `READY3` down to `READY0`.
The first list with a non-zero count runs.
`select_next` advances `LIST_INDEX` by one owner.
The index wraps when the next pointer is the end marker.
That marker value is `0xFFFF`.
A blocked task leaves its list, and a wake inserts it at the tail.

The product ready lists and TCBs sit in the shell bank at `0x0200`. The shell bank is `BBR` `0xF0`. Offsets from `KDATA` are in `src/kernel/z180.inc`. Link addresses are in `build/images/product/system.map`. The canary is `0xFF5D`. Boot binds ASCI0 to the shell and leaves ASCI1 unbound. Ctrl-[ and Ctrl-] move a port. `FN_BIND` readies a blocked task that gains the port, unless that task is the disk waiter or already on a console chain. The result byte is 0. `FN_PWAIT` ignores that byte and looks the port up again. A console call that blocked in the gate returns once with A = 0. A client is not bound until one of those keys moves the port onto it.

The addresses below are the proof image. That image has three client banks. Its shell uses spare `BBR` `0xC0`.

Each ready list is `LIST_SIZE` 10 bytes.
`KDATA` is `0x0200`.

| List | Address | Fields |
| --- | --- | --- |
| `READY0` | `0x0200` | Count at +0, index at +2, end marker at +4. |
| `READY1` | `0x020A` | Same ten bytes. |
| `READY2` | `0x0214` | Same ten bytes. |
| `READY3` | `0x021E` | Same ten bytes. The monitor is inserted here. |

A list item is 10 bytes.
Value is +0, next is +2, previous is +4, owner is +6, and list is +8.
Each of those fields is 2 bytes.

A TCB is `TCB_BYTES` 18.
SP is 2 bytes.
`BBR`, `I`, priority, state, the syscall flag, and the result are one byte each.
The list item occupies the last 10 bytes.
Ready state is 0.
Blocked state is 1.

| TCB | Address | Bank |
| --- | --- | --- |
| Disk | `0x0300` | System, `BBR` `0x80`. |
| A | `0x0312` | `0x90`. ASCI0 is bound here. |
| B | `0x0324` | `0xA0`. ASCI1 is bound here. |
| C | `0x0336` | `0xB0`. |
| Idle | `0x0348` | System bank. |
| Shell | `0x035A` | Spare bank `0xC0`. |

The disk queue lives in the system bank after the shell words.
`q_count` is `0x0373`.
`q_head` is `0x0374`.
`q_tail` is `0x0375`.
`q_waiters` is 4 bytes at `0x0376`.
`Q_SLOTS` is 2, so two callers can wait.
`disk_waiter` is the request in service, 2 bytes at `0x037A`.

A full disk queue resumes the caller with `A = 0xFF`.
The caller yields and tries the call again.
`fail_queue` stops the machine when a waiter chain does not end.
A dequeue stores zero in the slot it retires.

Disk arguments stay with the caller.
There is no copied message queue.
The ISR does not walk this queue.

Each port has a receive chain and a transmit chain.
`cq0_head` is `0x037C` and `cq1_head` is `0x037E`.
`conin_port` is `0x0380`.
`wait_tx0` is `0x0381` and `wait_tx1` is `0x0383`.
The next free byte is `0x0385`.
`CODE_ORIGIN` is `0x0400`.

A blocked task links through `TCB_LINK`.
The pending transmit byte is that task's `TCB_RES`.

Each receive ring is 256 bytes.
Each transmit ring is 128 bytes.
ASCI0 sets `/RTS` at count `0xF0` and clears it at count `0x08`.
Those sizes are the constants in `tools/adapt/cpm_personality.py`.

The kernel stack is 128 bytes and grows down from `0xFFDE`.
`STACK_LIMIT` is `0xFF5E`.
The kernel canary is `0x5A` at `0xFF5D`.
A task canary is `0xA5`.

`NEST_LIMIT` is 5.
Five frames are 120 bytes.
Depth 5 stops in `fail_nest` before a sixth frame can write the canary.
The interrupt body does not enable.
A transmit burst does not stack a frame per byte.
The saved register image is `FRAME_BYTES` 22.

The shell card waits use this same 256 Hz tick.
`SD_TICKS_4S` is 1024 and `SD_TICKS_1S` is 256.
1024 ticks are 4 seconds.
256 ticks are 1 second.
The symbols are in `src/monitor/z180.inc`.
The storage-disk proof uses the same two counts.

## 1. Address space

The ranges in this section are the proof image. The product map is under Product banks.

`CBAR = 0xF0` splits the 64 KB logical space into two pieces (`src/kernel/system.asm:26–34`, `src/kernel/z180.inc:40–42`):

| Logical range | What selects it | What lives there |
| --- | --- | --- |
| `0x0000`–`0xEFFF` | `BBR`, 4 KB pages | The bank window. Five banks each hold their own copy. |
| `0xF000`–`0xFFFF` | `CBR = 0xF0` | Common Area 1. One physical copy, visible in every bank. |

There is no Common Area 0. The bank boundary in `CBAR` is 0, so the whole window below `0xF000` moves when `BBR` changes.

In the proof, `BANK_0` is the system bank, `BBR = 0x80` (`src/kernel/z180.inc`). User banks are `0x90` (console A), `0xA0` (console B), and `0xB0` (task C). `0xC0` is a spare bank that spawn may write and that the filesystem does not occupy (`src/cpm/spawn.asm:23–34`). On the product `BBR` `0x80` is client 0. `task_bbr_system` writes `BBR_SHELL` there.

Inside one bank window the image is laid out as follows (`src/kernel/system.asm:29–34`):

| Logical range | Resident |
| --- | --- |
| `0x0000`–`0x01FF` | Reset stub, then the task DMA buffers. `plant_page0` then writes the CP/M jumps and the RST slots into a user bank. The default FCB is zeroed. Address `0x0066` is inside that block. NMI is not handled. The image does not write there. |
| `0x0200`–`0x03FF` | Ready lists and TCBs. The scheduler reads and writes these only while `BBR` is the system bank. |
| `0x0400`–`0xBFFF` | Mini-FAT, the disk ROM, the disk thread, spawn, and the task bodies. `CODE_ORIGIN` is `0x0400` (`src/kernel/z180.inc:84`). |
| `0xC000`–`0xC37F` | ASCI ring buffers. The live bytes are the system-bank copy. |
| `0xE900`–`0xEFFF` | The per-bank BDOS stub. The base is pinned at `0xE900`. The standard entry, `JP fbase`, is at `0xE906`. The stub is padded to `0x700` bytes and ends at `0xF000`. A longer stub fails the build. |
| `0xF000`–`0xFFFF` | The four count bytes, the ASCI driver, the nucleus, the kernel stack, and the vector table. |

The proof common section starts at `0xF000`. Its tail is the symbol in that image's map. The four count bytes stay in common memory. In the proof the ring buffers live in the system bank at `0xC000`. In the product the rings are common RAM at `0xFB00` through `0xFE7F`, and the product common tail is `common_code_end` in `build/images/product/system.map`.

A second link put the four rings at `0xF000` and common code at `0xF380`. Ticks moved the DMA bytes on both links. `MAX_CYCLES` stayed 37473536 and `FLOOD` stayed 241. `DMA_RUNS` stayed 497 and `DMA_BYTES` stayed 436248. The printed tick count stayed 32392. Every host-io field matched.

An earlier proof link moved the common tail and left the rings in the system bank. That move did not change serial throughput. `disk_ctx` was already a per-bank block and did not move. The product does not use that placement.

The proof tails are the symbols in `build/images/system/system.map`. Those names are `__code_bank0_tail`, `bank_code_end`, `__code_lib_tail`, `__code_common_tail`, and `CCP_ORG`. Do not copy those addresses into this file. The BDOS stub runs from `0xE900` to `0xF000`. Each client bank holds its own copy.

The program area in each proof client runs from `0x0100` to `0xE900`. In the proof the ring copy in that area is dead. The live proof rings are the system-bank copy at `0xC000`. On the product a store at `0xFB00` hits the live common rings. The product has no second copy.

Interrupt entry stays in common memory. The two `BBR` and SP pairs stay there. The ASCI driver, serve, the decision, and the resume epilogue stay there. Those paths run on every character and every tick. The waiter walk runs in bank 0 after the system bank is mapped. A call from common memory into bank 0 is valid while `BBR` is the system bank.

`install_bank`, `dma_span`, and `idle_task` run in bank 0. `plant_page0` and `build_frame` stay in common memory. Each of those two fetches an instruction after `out0 (BBR)` while another bank is mapped.

The UART service runs after the kernel stack load. The task frame already sits on the task stack at the `BBR` write. A call before that load uses the task stack. One character costs 3520 T-states. The `BBR` write and the stack load take a few T-states. That order stays.

This placement keeps the hot path in common memory. Bank 0 keeps the free bytes.

The kernel stack grows down from `0xFFDE` and is 128 bytes (`src/kernel/z180.inc:68–69`). The byte under that stack is the kernel canary. The interrupt table is at `0xFFE0`, with `I = 0xFF` and `IL = 0xE0`. PRT0, ASCI0, and ASCI1 vectors are `0xE4`, `0xEE`, and `0xF0` added to that base (`src/kernel/z180.inc:131–133`).

A task stack lives in the bank window, so its saved SP is below `0xF000`. The entry path rejects a stack that has climbed into common (`src/kernel/nucleus.asm:132–133`).

Two scheduler writes of `BBR` switch banks. Both are in the nucleus. `task_bbr_system` maps the bank that holds the ready lists. The proof uses `BBR_SYSTEM`. The product uses `BBR_SHELL`. The next instruction loads the kernel SP. `task_bbr_task` maps the task and the next instruction is `ld sp, hl`. Kernel-mode entry does neither scheduler write. The product serve path does not switch `BBR`. The ASCI rings are in common RAM. A product kill maps the shell bank to drop that task's port binding.

![The two BBR writes, each followed by a load of SP](../diagrams/bank-switch.svg)

## 2. Boot

The seated boot is sector 0, then the plan payload at physical `0x1000`. The loader in section 2.2 is a host proof. It is not the image in the socket.

![Flash, the loader, and the first nu_decision](../diagrams/boot-path.svg)

### 2.1 Sector 0

`src/boot/bootrom.asm` is sector 0 of the SST39SF040. Reset fetches it with `BBR` at 0. The code copies itself into RAM before it writes `BBR`, so the next fetch does not leave the flash. A valid header continues at physical `0x1000` (`src/boot/planload.asm`). The shell `flash` command enters at `0x0003` and programs from `0x1000`. That command does not erase sector 0. The clock gate is `docs/bench/bench-inventory.md`. The seated steps are `docs/bench/board-test.md`.

### 2.2 Copy into RAM, then commit BBR

`src/boot/loader.asm` is the flash-to-RAM loader. Page zero is the z88dk Z180 template. Console output is `asm_asci0_init` / `asm_asci0_putc`. Flash at physical 0 and the system bank at physical `0x80000` are never in the logical window together, so the copier lives in Common Area 1. Each chunk is read into a bounce buffer there, then written to the destination bank (`src/boot/loader.asm:34–39`). After both checksum pairs match, `bbr_commit` writes `BBR = 0x80` and jumps to the RAM copy.

The boot chain keeps one header: the loader assembles beside `src/boot/z180.inc` in the same directory (`src/boot/Makefile`).

### 2.3 Install banks and enter the scheduler

The steps below are the proof image. The product boot is the plan payload. It does not write `retn`. It does not create a client until `cpm`.

Once the system image is loaded, its reset stub is the boot of that image (`src/kernel/system.asm:54–96`):

1. Disable interrupts.
2. Relocate internal I/O to `0xC0`.
3. Write `CBAR = 0xF0`, `BBR = 0`, `CBR = 0xF0`.
4. Load the kernel stack, set `I = 0xFF`, `IL = 0xE0`, and select interrupt mode 2.
5. Jump to `proof_main`.

`proof_main` (`src/kernel/system.asm:161–260`) then:

1. Stores the kernel canary, loads the kernel stack, and sets `in_kernel`. `BBR` stays 0. `install_bank` still lives in the loaded bank.
2. Starts PRT0 at reload 7199 and enables interrupts. A strike during the copy is kernel mode and does not save a task SP.
3. `install_bank` copies logical `0x0000`–`0xEFFF` into the system bank. The source bank base is 0.
4. Maps the system bank. It does not store `retn` at `0x0066`. That address stays inside the zeroed FCB. It then initialises ASCI0 and ASCI1. `asm_asci1_init` programs 9600 baud. The next write sets `CNTLB1` to `0x01` so the port runs at 115200.
5. Copies the same window into `0x90`, `0xA0`, `0xB0`, and `0xC0`.
6. `spawn_prove` checks the refusal rules. `plant_page0` writes the CP/M page into banks A, B, and C. It does not run for the system bank. A successful `spawn_image` also plants that page in its destination, including the spare.
7. Four ready lists are initialised. Boot inserts the monitor at priority 3, the disk thread at priority 2, and idle at priority 0. The monitor starts ready. The proof monitor then creates tasks A, B, and C with `FN_CLIENT`. It binds ASCI0 to task A and ASCI1 to task B. The monitor then blocks.
8. `jp nu_decision` runs the first thread. That decision is the end of boot.

The cycle-steal DMA primitive that a warm boot uses is `tests/io/personality/image/wboot.asm`. That entry starts with `di`, switches to the kernel stack, sets `in_kernel`, and only then enables interrupts for the copy. A COM warm boot is `FN_KILL`. With no COM, the product jumps to the CCP. The other images stop with `W`. Page zero still points at `wboot`. The copier to read for a real warm boot of a resident CCP is the one in `tests/io/personality/image/wboot.asm`.

## 3. Task life cycle

A thread is a TCB plus a register image on a stack in its bank. The TCB fields are SP, BBR, I, priority, state, a one-byte syscall result flag, the result byte, and a list item (`src/kernel/z180.inc`). State is `READY` (0) or `BLOCKED` (1). In the proof image the TCBs sit in the system bank: disk, A, B, C, idle, and the shell. In the product image they sit in the shell bank at `0x0200`, and the clients are A through G. `pxCurrentTCB` in common memory points at the running one.

Boot inserts the monitor ready, with the disk server and idle. The proof shell creates banks A, B, and C with `FN_CLIENT`, then blocks on `FN_RELEASE`. The product shell leaves seven client banks empty until `cpm`. `cpm` creates one client and returns to the prompt. A bank that has never mounted still starts. The product does not print `no drives`. The shell then blocks in `FN_CONIN`, so the disk thread and the clients run. `rmb` clears a client while the shell is at that prompt. `FN_SHELL` and `FN_RELEASE` remain the proof take. A task bound to a serial port may call `FN_SHELL`. That call blocks the caller and readies the monitor. `FN_RELEASE` blocks the monitor, stores `SHELL_RAN`, and readies that caller.

A second `FN_SHELL` while one take is current returns `0xFF`. The first taker stays blocked. `FN_RELEASE` clears `SHELL_FROM`. A kill of the monitor wakes that taker and clears `SHELL_FROM`. A kill of the taker clears `SHELL_FROM` and does not wake it.

`sys_kill` detaches the caller from the disk waiter, the disk queue, and every console chain. It then blocks that caller. A later wake cannot insert the dead task. The storage proof still retries a kill. It does not park two readers on one port.

The yash file in `build/images/monitor/monitor.bin` keeps its shell in flash and rotates warm banks with Ctrl-[ and Ctrl-]. That file is not the product. The product shell is `BBR` `0xF0`. In the proof nucleus `BBR` `0x80` is the system bank, and it is not a client. Ctrl-[ and Ctrl-] move an ASCI port across the shell and the started clients. The shell may be left with no port. There is no `con` command.
This nucleus has no detach primitive.
Compute and disk work continue.
A task blocked on the console stays parked until a byte arrives or that task is killed.
A ready task at priority 3 runs before the disk thread.
A yield from that task does not run the disk thread.

### 3.1 Create

`build_frame` (`src/kernel/system.asm:344`) maps the thread's bank, plants the task canary, and pushes a FreeRTOS Z180 register image: PC, AF, a synthesised IFF word, then the remaining registers. The IFF word is `ld a, 0x7F` / `inc a`, which sets the overflow flag. The restore treats overflow as "interrupts were enabled" (`src/kernel/nucleus.asm:29–32`). The list item is inserted at the tail of that priority's ready list.

Spawn of a COM image is a placement, not a new TCB. `spawn_image` accepts a user bank or the spare bank, refuses a zero length, a length past `CCP_ORG - 0x0100`, and the system bank, and DMA-copies the bytes to `0x0100` of the destination. On success it calls `plant_page0` in that bank. Refusal returns `A = 0xFF` and writes nothing. The host proof then runs the planted COM on banks B and C, one console each. `jp 0` at the end of that COM is a warm boot. z88dk-ticks zeroes its cycle counter when PC returns to the start address, so the banner's last number is only the tail after that jump. `MAX_CYCLES` in the drives host-io file is the highest cycle count the model saw.

### 3.2 Run

`nu_decision` wakes any console whose ring has a byte, checks the kernel canary, then walks ready lists from `READY_TOP` downward (`src/kernel/nucleus.asm:1437–1482`). The first list with a non-zero count is taken. `select_next` returns that list's next owner. A TCB whose state is blocked at that point stops in `fail_spin`. A blocked thread is removed from its list when it blocks, so a healthy list contains ready threads only.

`task_resume` loads SP and BBR from the TCB and forces `I` to `0xFF`.
It writes `BBR`, switches to that stack, and pops the image.
It rewrites `IL` to `0xE0` before the enable.
The enable is `ei` / `ret` or `ei` / `reti`. A syscall return patches A in the image and uses `ret`. An interrupt return uses `reti`.
The kernel loads `I` with `0xFF` and `IL` with `0xE0` before each enable.
A task may change `I` while it runs. The next kernel enable restores the common table.

### 3.3 Block and wake

`mark_blocked` sets `STATE_BLOCKED` and unlinks the list item. `wake_ready` sets `STATE_READY` and inserts the item at the tail of the thread's priority list.

Console input takes a byte when that port's chain is empty.
A second reader blocks behind the chain and does not take the byte.
The slow path arms, disables, and reads the wake flag again.
A byte that arrived in that window is taken and the thread stays ready.
`wake_consoles` gives queued readers the bytes already in the ring.

The io-console and io-personality stages wake a CONIN waiter on ASCI0 only. In the io-personality stage, `sys_conin` on a nonzero port returns `A = 0x1A` and does not block. The io-console `sys_conin` calls `asm_asci0_getc` only. The per-port queue is the shipped image.

`FN_CONST` on an empty ring does not block. It leaves the caller ready and switches. `FN_YIELD` does the same with result 0.

A disk user blocks in `FN_DISK` until the disk thread executes `FN_DONE`.

### 3.4 Stop

This image has no thread-delete call. A proof ends by writing `PORT_STOP` and jumping to `proof_done`, or by `nu_fail` with a letter in E. The idle thread is the ready thread of last resort. An empty ready set stops in `fail_empty`.

## 4. Syscall path

Page zero of a user bank is `JP` at address 0 to `wboot`, and `JP` at address 5 to `_cpm_bdos_fbase` (`src/kernel/system.asm`). On the shipped image that address is `0xE906`. A task reaches BDOS with `call 0x0005` (`src/cpm/tasks.asm`).

`_cpm_bdos_fbase` is the CPM-IDE fragment `cpm22bdos.asm` lines 170–217, copied unchanged into `bdos_fbase.inc`. It indexes `functns` in the stub (`src/cpm/bdos.asm`).

BDOS entry shape matches CPM-IDE 3.0 (and classic BDOS): 6 serial bytes at +0 (`00 16 00 00 00 00`: `SNH=0`, `VER*10+REL=0x16` for 2.2, `REV=0`, `SNL=0`), `JP fbase` at +6 (callers enter at +6 via `CALL 5`), 4 error vectors at +9 (`badsctr`, `badslct`, `rodisk`, `rofile` into the disk ROM), then `fbase`. `ccp` equals `_cpm_bdos_head`/`bdos` at `0xE900`; same offsets, same jumps, same error bytes as `common/cpm22bdos.asm`. Page zero `CALL 5` lands at `0xE906`. `CALL 0` enters via `bios_wboot`.

| BDOS function | Where it runs |
| --- | --- |
| 0 warm boot | `wboot` in the stub. In this image that stops the proof. |
| 1, 2, 11 console | `const`, `conin`, `conout` call `syscall` with `FN_CONST`, `FN_CONIN`, `FN_CONOUT`. |
| 10 line editor | `go_line` calls the CPM-IDE `ed_line` in this bank (`src/cpm/bdos.asm:88–109`). |
| 13–24 and 33–35 | `disk_go`. The disk thread runs the ROM. |
| 25, 26, 32 | Stay in this bank: current drive, DMA address, user number (`src/cpm/bdos.asm:33–34`). |
| 27–31, 36–37, 40 | `not_ready`, status `0x00FF`. |
| 38, 39 | Return the zero status the fbase stored. |

`bind_port` selects the console. Bank `0xA0` is ASCI1. Every other bank, including console A, is ASCI0 (`src/cpm/bdos.asm:156–165`). Register C of a console syscall is the function. Register B is the port. Register E is the small argument (`src/kernel/z180.inc:139–148`).

`syscall` (`src/kernel/nucleus.asm:85–113`) disables interrupts, saves B and E, and pushes the same register image an interrupt pushes. `task_join` then:

- If `in_kernel` is already set, takes `kmode_entry`. A syscall from kernel mode stops in `fail_svc` (`src/kernel/nucleus.asm:192–193`).
- Otherwise saves the task SP and BBR, stores `I` as `0xFF`, maps `BANK_0`, loads the kernel stack, sets `in_kernel`, enables interrupts, and enters `svc_dispatch` (`src/kernel/nucleus.asm` `entry_syscall`).

The frame records interrupts enabled.
Return from a syscall always enables.
A program that entered with `DI` resumes with `EI`.

`svc_dispatch` (`src/kernel/nucleus.asm:286`) selects the disk, console, yield, pause, kill, and COM calls. `shell_svc` selects `FN_CLIENT`, `FN_SHELL`, and `FN_RELEASE`. The product image also selects `FN_LOOK`, `FN_CLEAR`, `FN_BIND`, `FN_DLOCK`, `FN_DUNLOCK`, and `FN_PWAIT`. Any other function stops in `fail_svc`.

A caller that is not the disk thread gets `A = 0xFF` from `FN_ACCEPT`, `FN_PAUSE`, and `FN_DONE`.
`FN_COM` returns `A = 0xFF` unless banks B and C are blocked and off every waiter chain. A zero-filled TCB is not blocked, so that call is refused.

A result returns through `return_a`, which stores the byte in the TCB and resumes that same thread, or through `return_switch`, which stores the byte and calls `nu_decision` so another ready thread can run. On resume the byte is written into the stacked A (`src/kernel/nucleus.asm:1612–1615`).

Console output calls `asm_asci0_putc` or `asm_asci1_putc`. Console input calls `asm_asci0_getc` or `asm_asci1_getc`. Those bodies are the z88dk SCZ180 driver, generated into `asci.inc` by `tools/adapt/drives_consoles.py`. The nucleus calls them and does not reimplement the ring.

Transmit is interrupt-driven in normal operation on both channels under the same top/bottom-half discipline as receive: `sys_conout` queues via `putc` (which arms `TIE` when queuing), the `serve` top half drains one byte per `TIE`+`TDRE`, and `wake_tx` in `nu_decision` sends the pending byte and readies that writer when the ring has space. When the ring is full, or a writer is already waiting, the caller blocks on that port's chain and keeps the byte in `TCB_RES`. There is no polling spin. Boot stays polled (sector 0, the loader, install, and the host-port `putc` use direct `TDR` writes with no `TIE` and no ISR) because the rings, TCBs, vectors, and `in_kernel` are not up yet. Enabling `TIE` before those exist reads an uninitialised `TxCount` and writes `TDR` while `TDRE` is clear. Handover is after `proof_main` sets `in_kernel`, kernel SP, rings, `IL`/`IM2`, and PRT: tasks use `sys_conout`, which arms `TIE` only when queuing, and the ISR owns the drain. Tick/char budgets stay consistent: `CHAR_T` 3520 T-states per byte, `TICK_T` 144000 per 256 Hz tick.

## 5. Interrupt path

Mode 2 delivers PRT0, ASCI0, and ASCI1 through the table at `0xFFE0`. The stubs `prt0_isr`, `asci0_isr`, and `asci1_isr` push AF, record the source, and build the register image (`src/kernel/nucleus.asm:43–83`).

![PRT0 through the decision and back](../diagrams/tick-path.svg)

On the task path, `task_bbr_system` maps `BANK_0` before the timer clear. `serve` then reads `TCR` and `TMDR0L` once (`src/kernel/nucleus.asm:255–256`). The entry path does not clear PRT0 a second time.

After `in_kernel` is set (`src/kernel/nucleus.asm` `tick_flag`):

- Source syscall enables and enters `svc_dispatch`.
- Any other source calls `serve` while interrupts are still off, then enables and enters `nu_decision`. The receive drain stores each byte before it returns. The interrupt body does not enable. The status and data pair stays off. PRT's count stays off until the `ei` after `serve`.

`serve` (`src/kernel/nucleus.asm:244–270`) is the top half:

- ASCI0 calls `asm_asci0_interrupt`. ASCI1 calls `asm_asci1_interrupt`. The generated driver stores the byte and sets `asci0_rx_wake` or `asci1_rx_wake`, then `ret`. The driver's own `ei` / `ret` pair is not what returns from the interrupt. The nucleus returns.
- PRT reads `TCR` and `TMDR0L` once.

Kernel-mode entry runs when `in_kernel` is already set (`src/kernel/nucleus.asm`). The image was pushed on the kernel stack. This path does not write a TCB and does not write `BBR`. It increments `nest_depth`, calls `serve`, decrements the depth, pops the image, and `reti`. Depth at or above `NEST_LIMIT` stops in `fail_nest`. The shipped nucleus compares with 5. Five frames fit in the 128 byte stack. The frozen proof images compare with 4. The ASCI top half does not touch a TCB.

A kernel enable runs only after the kernel stack is the live stack and `in_kernel` is already 1. Task resume clears `in_kernel` before its `ei`. The epilogue is `ei` / `ret` or `ei` / `reti`. `docs/architecture/ei-landing.md` is the map of which regions are critical and why each enable has the shape it has.

`PORT_OFF` and `PORT_HOLD` assemble only when `HOST_BUILD` is 1. The storage proof sets that symbol. A burn image leaves it clear. Do not flash the proof image.

## 6. Disk path

One disk thread owns the BDOS filesystem. Its body is `disk_thread` in `src/disk/disk.asm`. It is priority 2. A ready monitor at priority 3 runs first. A ready disk thread runs before a client at priority 1. This thread is the only caller of the BDOS mini-FAT. It runs one request at a time, and it does not take record locks. The product shell's file commands call `src/monitor/fatfile.asm` and the SD driver directly. They take `FN_DLOCK` first. On the product, open (function 15) and read (function 20) refuse when another bank holds that file. They do not take a claim. The proof still shares those two calls.

A zero FCB drive byte means the current drive. `ow_id` writes that letter back into the FCB. A later close names the same directory. The reap table holds five bank bytes. A full table does not overwrite a recorded bank.

### 6.1 From the user bank

`disk_go` in `src/cpm/bdos.asm` runs in the caller's bank. Interrupts stay enabled while it stages the request:

- Functions 13, 14, and 24 pass E and do not copy an FCB.
- Function 18 does not stage DE.
- Functions 21 and 34 copy the 128-byte DMA record in before the call.
- Other staged calls copy 36 bytes of FCB into `bdos_fcb` inside `disk_ctx`.
- Then `syscall` with `FN_DISK`.

`sys_disk` queues the caller's TCB. `disk_waiter` is the one request in service. Up to `Q_SLOTS` (2) further callers wait in `q_waiters`. A further caller resumes with `A = 0xFF`, yields, and tries the call again. If the disk thread is blocked in `FN_ACCEPT`, the oldest queued TCB becomes `disk_waiter` and the thread is woken with `A = 1`. If the disk thread is already running, the new caller stays queued. The user is marked blocked either way. The storage-disk stage is one client: its `sys_done` always wakes `TCB_CLIENT` and does not use this queue.

### 6.2 On the disk thread

The thread clears the FAT bss, calls `fat_mount`, then `disk_letters`. v1 does not scan A: through P:. It records cluster 2 and cluster 6, calls the linked `clst2sect` and `fat_move_window`, and requires the window to start with `H` for cluster 2 and `O` for cluster 6. Those are HELLO and ONLYB in the host fixture from `mkfat.py`. A mismatch is `nu_fail` with `L`. `fat_mount` does not write that table. A later function 13 sees the volume already mounted, so the letters stay. The clear length is `__bss_compiler_size - 1` from the link map.

The loop is `FN_ACCEPT`.

`disk_pulled` calls `disk_reap` before `ctx_pull`.
The loop also reaps at the top.
A request that arrived while the thread was blocked is reaped before service.

On a request, `ctx_pull` DMA-copies `disk_ctx` from the user bank into the system bank at the same logical address (`src/disk/disk.asm:360–396`). `rom_go` indexes `romfns` with the function number and jumps to the CPM-IDE disk ROM (`src/disk/disk.asm:59–71`). `ctx_push` copies the context back. `FN_DONE` wakes the user with result 0 from the disk thread's point of view. The user's BDOS status is the HL the ROM returned, stored in `disk_ctx` before the copy back.

After `FN_DISK` returns, the stub copies an opened FCB or a read record back to the caller's addresses (`src/cpm/bdos.asm:221–298`).

### 6.3 Sectors, and the card

In this image `ide_read_sector` and `ide_write_sector` are `src/disk/ramdisk.asm`. A write increments `write_hits` and then both calls write the LBA and a command byte to host ports. Command 1 reads. Command 2 writes. Carry is set when the model accepts the command (`src/disk/ramdisk.asm:47–84`). The ticks model supplies the bytes from a FAT16 image built by `tests/fixtures/mkfat_system.py`.

Mini-FAT is the z88dk classic sources linked by `tools/z88dk_link.py`. This image links `libsrc/classic/minifat/fat_bss.asm`, `z80/fatfs.asm`, `z80/fat_mount.asm`, `z80/dir_create.asm`, `z80/dir_zap.asm`, and `z80/fat_getfree.asm`.

The card-ready wait is host-proven in the storage-disk stage. Its `proof.asm` includes `sdtime.asm`. `wait_ready` polls `asm_sd_read_byte` until the byte is `0xFF` or the elapsed tick count reaches 1024. `prt_ticks` is a 16-bit word. `load_ticks` and `store_ticks` read and write it with interrupts off. Elapsed time is `now - start` in modular arithmetic, so a wrap does not expire the wait early and does not extend it. The client starts that wait at the natural phase, at a counter of `0xFF00`, and at `0x00FF`. Each result has to land in the slack band around 1024. 1024 ticks at 256 Hz is 4 seconds. 256 ticks is 1 second. A miss stores `ERR_CARD_REMOVED` (`0x02`), which is `STA_NODISK`, from `tests/storage/disk/image/sdconst.inc`.

`asm_sd_read_byte` is the routine that wait calls. `asm_sd_read_block`, `asm_sd_write_block`, and the published `diskio_sd.c` glue are linked or named and are not called by the proof. The block transfer is silicon and port work. The published C wait is the gap `diskio-bounded-wait` in `docs/upstream/z88dk-additions.md`. The named-file bytes the client checks come from `ramdisk.asm` (`ide_read_sector`).

The sector backend the shipped system links is `ramdisk.asm`. That image does not link the CSI/O modules.

## 7. Where a shipped file is included

| Shipped source | Generated name | Linked by |
| --- | --- | --- |
| z88dk `crt_page_zero_z180.inc`, reset `push af` removed | `page0.inc` | boot-loader only |
| z88dk ASCI0 init and putc, buffers | `asci_ca1.inc` | boot-loader only |
| z88dk SCZ180 ASCI interrupt, getc, putc, init, both ports | `asci.inc` | io-console and every later stage, plus the shipped system |
| CPM-IDE `cpm22bdos.asm` lines 170–217, 411–597, 2278–2459 | `bdos_fbase.inc`, `bdos_char.inc`, `bdos_edit.inc` | io-personality stage and the shipped system, in the user-bank stub |
| CPM-IDE `cpm22bdos.asm` lines 731–2271 and 2461–4029, then the e2d17b2 grown-size publish and `zero_gap` fill | `bdos_disk.inc` | shipped system, in `BANK_0` |
| z88dk classic minifat, the file list in `docs/upstream/z88dk-additions.md` | linked objects | storage-disk stage, and the BDOS subset in the shipped system, in `BANK_0` |
| z88dk `libsrc/target/scz180/device/csio/z180/csio_sd_*.asm` and `libsrc/l/util/8-8080/l_mirror.asm` | linked objects | storage-disk stage |
| `tests/storage/disk/image/sdconst.inc` | source file (`diskio-bounded-wait`) | storage-disk stage (`sdtime.asm` reads the constants) |

ASCI and page zero are still generated by `tools/adapt/*.py` for the case that includes the fragment. Minifat and CSI/O are linked by `tools/z88dk_link.py`. The z88dk tree is `/home/phillip/src/z88dk`. The CPM-IDE tree is `/home/phillip/src/CPM-IDE`. `docs/architecture/reuse.md` is the case-by-case account. `docs/upstream/z88dk-additions.md` is the list of gaps.

## 8. Finding the line

Open `src/` for the procedure in sections 3 through 6. Open the directory named in section 7 when the line is a generated include or the card wait. Open `src/boot/` for section 2. The same label in a frozen stage is that mechanism on the day it was proved. The copy the full machine runs is the one in `src/`.

## 9. Console switch, drive map, relog

Switching consoles, choosing which directories a bank sees, and restarting one failed bank are proved in `tests/consoles/bank-switch/`. That stage is not the socket image. The operator answers and the line references are `docs/architecture/console-and-disks.md`.

## 10. FreeRTOS and MP/M

FreeRTOS is a reference for the switch and for the list and queue shapes. It is not the product. The port is FreeRTOS 11.1.0 for `+scz180`. Its save does not store `BBR` or `I`. Its tick calls the scheduler with interrupts still off. PRT outranks ASCI, so that walk can miss a serial byte. The port also enables a timer task, eight priorities, stream buffers, and event groups.

This nucleus keeps the register image and adds `BBR` and `I`. The tick clears PRT0, maps the system bank, and sets `in_kernel` before it enables interrupts. The ready-list walk then runs with interrupts on. An interrupt in that walk takes the kernel-mode entry and does not store a task stack. There are four priority bands. There is no budget and no period.

MP/M II is the client model. One resident system serves many banks. A console is not a memory bank. MP/M II is not a second dispatcher. An XIOS, if one is built, is a client on this nucleus. MP/M II wants about 13 KB to 16 KB of common memory. This machine keeps `CBAR` at `0xF0`, so common memory is 4 KB. MP/M II stays reserved until a later common size is chosen.

The shape is a small trusted nucleus and a set of servers. The nucleus owns the switch, the interrupt entry, the two `out0 (BBR)` sequences, and the ready-list decision. The disk server owns the filesystem. The CP/M personality owns the COM file view. A client reaches a server by a short handoff. The Z180 has no user mode and no MPU. The nucleus does not claim isolation it cannot enforce.
