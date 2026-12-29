# Method of operation

This is the machine in `src/`. The monitor is a task on this kernel. The command loop is `docs/architecture/monitor.md`.

![Common memory, the shell bank, and a CP/M bank](../diagrams/components.svg)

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
| 1 | `0x80` | CP/M bank 1. |
| 2 | `0x90` | CP/M bank 2. |
| 3 | `0xA0` | CP/M bank 3. |
| 4 | `0xB0` | CP/M bank 4. |
| 5 | `0xC0` | CP/M bank 5. |
| 6 | `0xD0` | CP/M bank 6. |
| 7 | `0xE0` | CP/M bank 7. |

The microkernel lives in common RAM. The shell is a task. The disk thread and idle run in the shell bank and share its page zero. A TRAP kills the task that is current. There is no recovery task when that task is the shell. `JP 0` while the shell is current reloads the shell stack and restarts the command loop. `JP 0` in the disk thread or in idle kills that task. The scheduler walk lives in the shell bank and the scheduler maps that bank before the walk; a client that writes `BBR` can map it too — clients are trusted CP/M programs (see §7).

The shell bank holds the shell program and the disk server. The host sector buffer is `secbuf`, 512 bytes, in that bank. The seated map places it at `0xADE4`. The symbol in `build/images/product/system.map` is that address. The CP/M record buffer is `bdos_rec`, 128 bytes, inside the client BDOS stub. A sector lands in `secbuf`. The product record DMA is one burst from the shell `bdos_rec` to the caller's `bdos_dma`. Function 27 uses the same logical address, so that burst lands in the caller's `bdos_rec`. The ASCI rings are in common RAM at `0xFB80`–`0xFE7F`. Serve does not switch `BBR` to touch them. Boot copies the disk server into the shell bank. A client calls the disk through the common syscall. A shell file command submits one job to that same thread. There is no card hold; `FN_DLOCK` and `FN_DUNLOCK` are not defined.

Common RAM keeps the switch, the interrupt code, and the tick count. The ready lists and the TCBs stay at `0x0200` in the shell bank. They are not in common RAM.

Boot loads the shell into `BBR` `0xF0`. It leaves banks `0x80` through `0xE0` empty. `cpm` copies one client into the asked bank, prints `Bank N`, and gives it the shell's port. The shell waits with no port and does not print `>`. The kernel stays in common RAM.

The CCP is linked at logical `0xE000`. The BDOS base is `0xE900`. The standard entry is the `JP` at `0xE906`. The word at `0x0006` is that entry. It is the lowest byte the system owns. The TPA is `0x0100` up to it. A program sets its own stack there and may overwrite the CCP. The kernel has no stack and no storage in that range. `cpm` DMA-copies `0x1000` bytes from the flash window at `BBR` 0, logical `0xE000`, into the asked bank. That window is not CP/M bank 0. `cpm 0` is refused. The task PC is the CCP. A return from the program, BDOS function 0, and a warm boot copy `0xE000`–`0xE8FF` back from the flash window at `BBR` 0 before the CCP runs. The word at `0x0001` is the common BIOS warm slot at `0xFF03`. Console programs enter the BIOS table. Disk calls use the BDOS. The built image does this copy. It does not reserve a client stack under `0xE900`; the program's own stack is the program's.

The product disk thread mounts the card on the first request. Boot copies the ROM window into the shell bank. The disk task and the idle task run in that bank. A frame built in flash returns to address 0.

`disk_clear` zeros the FAT work area in that bank. `reap_tab` is in the shell bank. Its address is the symbol in `build/images/product/system.map`. A store with `BBR` 0 hits the ROM copy. That store does not change the RAM copy.

`nu_decision` walks `READY3` down to `READY0`.
The first list with a non-zero count runs.
`select_next` advances `LIST_INDEX` by one owner.
The index wraps when the next pointer is the end marker.
That marker value is `0xFFFF`.
A blocked task leaves its list, and a wake inserts it at the tail.

The product ready lists and TCBs sit in the shell bank at `0x0200`. The shell bank is `BBR` `0xF0`. Offsets from `KDATA` are in `src/kernel/z180.inc`. Link addresses are in `build/images/product/system.map`. The canary is `0xFF5F`. Boot binds ASCI0 to the shell and leaves ASCI1 unbound. The shell moves a port with `Ctrl-[` and `Ctrl-]`. A client receives those bytes as data and moves a port with the `Ctrl-\` prefix on cooked console calls; BIOS CONIN, BIOS READER, and BDOS 3 are raw. `FN_BIND` readies a blocked task that gains the port, unless that task is the disk waiter or already on a console chain. The result byte is 0. A client with no port yields in BIOS `CONIN` and stays ready. `banks` names that client warm and prints the directory `cpm` mounted. A stopped or running row names that directory too. A cold row does not. The shell row is `0 shell` while the shell holds ASCI0. The shell with no port parks in the console gate. A console call that blocked in the gate returns once with A = 0. `cpm n` on a running client binds this port to that client. The shell's `Ctrl-[` and `Ctrl-]`, and `Ctrl-\` `Ctrl-[` or `Ctrl-\` `Ctrl-]` from a client, move a port the same way. A client that has not been started stays unbound until one of those actions.

The labels below are the working image. They are the `bss_bank0` block at `KDATA` in `src/kernel/system.asm`. That block is in the shell bank, `BBR` `0xF0`. A client bank does not hold these words. The link is `build/images/product/system.map`.

Each ready list is `LIST_SIZE` 10 bytes.
`KDATA` is `0x0200`.

| List | Address | Fields |
| --- | --- | --- |
| `READY0` | `0x0200` | Count at +0, index at +2, end marker at +4. Idle is inserted here. |
| `READY1` | `0x020A` | Same ten bytes. A client is inserted here. |
| `READY2` | `0x0214` | Same ten bytes. The disk thread is inserted here. |
| `READY3` | `0x021E` | Same ten bytes. The shell is inserted here. |

A list item is 10 bytes.
Value is +0, next is +2, previous is +4, owner is +6, and list is +8.
Each of those fields is 2 bytes.

A TCB is 40 bytes.
The header is 18 bytes.
SP is 2 bytes.
`BBR`, `I`, priority, state, the syscall flag, and the result are one byte each.
The list item occupies the last 10 bytes of that header.
A 22-byte register image follows the header.
Ready state is 0.
Blocked state is 1.

Every TCB sits in the shell bank. The bank column is the bank that task runs in. Boot does not bind a port to a client. ASCI0 starts on the shell. ASCI1 starts unbound.

| TCB | Address | Runs in |
| --- | --- | --- |
| Disk | `0x0228` | Shell, `BBR` `0xF0`. Priority 2. |
| A | `0x0250` | Bank 1, `BBR` `0x80`. |
| B | `0x0278` | Bank 2, `BBR` `0x90`. |
| C | `0x02A0` | Bank 3, `BBR` `0xA0`. |
| D | `0x02C8` | Bank 4, `BBR` `0xB0`. |
| E | `0x02F0` | Bank 5, `BBR` `0xC0`. |
| F | `0x0318` | Bank 6, `BBR` `0xD0`. |
| G | `0x0340` | Bank 7, `BBR` `0xE0`. |
| Idle | `0x0368` | Shell, `BBR` `0xF0`. Priority 0. |
| Shell | `0x0390` | Shell, `BBR` `0xF0`. Priority 3. |

`PORT_TASK0` is `0x03B8`. `PORT_TASK1` is `0x03BA`.

The disk queue and the console chains follow the shell TCB in the same bank.

| Word | Address | Bytes |
| --- | --- | --- |
| `SHELL_FROM` | `0x03BC` | 2 |
| `SHELL_RAN` | `0x03BE` | 1 |
| `q_count` | `0x03BF` | 1 |
| `q_head` | `0x03C0` | 1 |
| `q_tail` | `0x03C1` | 1 |
| `q_waiters` | `0x03C2` | 4 |
| `disk_waiter` | `0x03C6` | 2 |
| `cq0_head` | `0x03C8` | 2 |
| `cq1_head` | `0x03CA` | 2 |
| `conin_port` | `0x03CC` | 1 |
| `wait_tx0` | `0x03CD` | 2 |
| `wait_tx1` | `0x03CF` | 2 |
| `SHELL_WAIT` | `0x03D1` | 1 |
| `CLIENT_HAVE` | `0x03D2` | 7 |

`Q_SLOTS` is 2, so two callers can wait.
`disk_waiter` is the request in service.

A full disk queue resumes the caller with `A = 0xFF`.
The caller yields and tries the call again.
A chain search is bounded at `CLIENT_N + 1` nodes. An absent search returns absent; a chain that does not end inside the bound is treated as absent. No chain search stops the machine.
A dequeue stores zero in the slot it retires.

Disk arguments stay with the caller.
There is no copied message queue.
The ISR does not walk this queue.

`CODE_ORIGIN` is `0x0400`.
The bytes from `0x03D9` through `0x03FF` are the pad up to that origin.

A blocked task links through `TCB_LINK`.
The pending transmit byte is that task's `TCB_RES`.

ASCI0 receive is 128 bytes and ASCI0 transmit is 128 bytes. ASCI1 receive is 256 bytes and ASCI1 transmit is 128 bytes. The product ASCI0 receive ring is the documented shrink that funds the CCP reloader; the proof images keep 256 bytes. ASCI0 sets `/RTS` at count `0x60` and clears it at count `0x08`. ASCI1 has no `/RTS`, so its rings stay at 256 and 128. Those sizes are the constants in `tools/adapt/drives_consoles.py`.

The kernel stack is 128 bytes, `0xFF60` through `0xFFDF`. Initial SP is `0xFFE0`.
`STACK_LIMIT` is `0xFF60`.
The kernel canary is `0x5A` at `0xFF5F`.
A task canary is `0xA5`. The shell, the disk thread, and idle check that byte under their own stacks in the shell bank. A client bank has no kernel canary. Every byte below `0xE906` in that bank is the program's TPA.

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
The card wait uses the same two counts.

## 1. Address space

`CBAR = 0xF0` splits the 64 KB logical space into two pieces (`src/kernel/z180.inc`).

| Logical range | What selects it | What lives there |
| --- | --- | --- |
| `0x0000`–`0xEFFF` | `BBR` | The bank window. One bank is mapped. |
| `0xF000`–`0xFFFF` | `CBR = 0xF0` | Common RAM. One physical copy at `0xFF000`–`0xFFFFF`. |

There is no Common Area 0. The bank boundary in `CBAR` is 0, so the whole window below `0xF000` moves when `BBR` changes.

`BBR` `0xF0` is the shell, physical `0xF0000`–`0xFEFFF`. `BBR` `0x80` through `0xE0` are CP/M banks 1 to 7. `task_bbr_system` writes `0xF0`. There is no separate system bank.

### Shell bank

Boot copies this bank. The ready lists live here. A client store at the same logical address is that program's TPA.

| Logical range | Resident |
| --- | --- |
| `0x0000`–`0x01FF` | Page zero. `JP` at 0 is `shell_trap`. The default FCB includes `0x0066`. NMI is not handled. The image does not write there. |
| `0x0200`–`0x03FF` | Ready lists, TCBs, and the disk and console queues. The scheduler reads these while `BBR` is `0xF0`. `CODE_ORIGIN` is `0x0400`. |
| `0x0400`–`0x0FFF` | The boot ROM, copied into the bank by `install_bank`. |
| `0x1000`–`0x1FFF` | `planload`, copied into the bank by `install_bank`. The linked `shell_main` is not what runs here. |
| `0x2000`–`0xDFFF` | The shell, the disk thread, mini-FAT, and `nu_decision`. In the seated map `shell_end` is `0xB835` and `secbuf` is `0xADE4`. |
| `0xE000`–`0xE8FF` | The CCP image held in the shell bank. `cpm` copies from the flash window at `BBR` 0, not from here. The disk stack is `0xE100`. The idle stack is `0xE500`. |
| `0xE900`–`0xEFFF` | The linked BDOS image. The base is `0xE900`. The standard entry is `0xE906`. The image is `0x700` bytes and ends at `0xF000`. The shell stack starts at `0xE900` and grows down. `cpm` copies the client stub from flash, not from this stack. |

### CP/M bank

Boot leaves `0x80` through `0xE0` empty. `cpm` copies one bank from `BBR` 0, logical `_cpm_ccp_head`, for `0xF000` minus that address, then `plant_page0` writes page zero.

| Logical range | Resident |
| --- | --- |
| `0x0000`–`0x00FF` | `JP` at 0 to BIOS WBOOT `0xFF03`. The word at `0x0006` is `0xE906`. Address `0x0066` stays inside the FCB. |
| `0x0100`–`0xE905` | The TPA. The CCP is linked at `0xE000` and occupies the top of this area. A program may store here. The kernel has no stack and no storage here. |
| `0xE906`–`0xEFFF` | That bank's BDOS. Callers enter at `0xE906`. `bdos_rec` is the 128-byte record buffer in this stub. |

A client bank does not hold the ready lists. A store at `0x0200` in a client is the program.

### Common RAM

| Logical range | Resident |
| --- | --- |
| `0xF000`–`0xFB7F` | The ASCI driver, interrupt entry, `serve`, `task_resume`, `proof_main`, `flash_enter`, `ccp_reload`, and `dma_rec`. `nu_decision` is in the shell bank. Common code ends at or before `0xFB80`. In the current map `common_code_end` is `0xFB7C`, so 4 bytes remain. |
| `0xFB80`–`0xFBFF` | ASCI0 receive. 128 bytes. |
| `0xFC00`–`0xFC7F` | ASCI0 transmit. 128 bytes. |
| `0xFC80`–`0xFCFF` | Common hole. `alv_gen` is 16 bytes. `port_cache` is 8: `0xFF` is a miss, `2` is unbound, and `0` or `1` is the port. `port_turn` still moves the port, and a `PORT_TASK` change clears the cache. The transmit budgets and `led_mode_c` follow. The in-bank reader body and the allocation-cache helpers use the rest of the hole. |
| `0xFD00`–`0xFDFF` | ASCI1 receive. 256 bytes. |
| `0xFE00`–`0xFE7F` | ASCI1 transmit. 128 bytes. |
| `0xFF00`–`0xFF32` | The BIOS jump table. WBOOT is `0xFF03`. The warm-boot tail follows, through the byte before the canary. |
| `0xFF5F` | The kernel canary, `0x5A`. |
| `0xFF60`–`0xFFDF` | The kernel stack. 128 bytes. Initial SP is `0xFFE0`. |
| `0xFFE0`–`0xFFFF` | The interrupt table. `I` is `0xFF` and `IL` is `0xE0`. PRT0 is `+0xE4`, ASCI0 is `+0xEE`, and ASCI1 is `+0xF0`. |

There is no ring at `0xC000`. A store at `0xFB80` hits the live rings. Serve does not switch `BBR` to touch them. `tick_count` stays in common. The PRT stub increments it before the scheduler maps the shell bank.

Interrupt entry stays in common memory. The two scheduler `BBR` and SP pairs stay there. The ASCI driver, serve, and the resume epilogue stay there. `nu_decision`, the waiter walk, `install_bank`, `dma_span`, and `idle_task` run in the shell bank. A call from common memory into that bank is valid while `BBR` is `0xF0`.

The UART service runs after the kernel stack load. A task entry builds its image on the empty kernel stack and copies it into the TCB slot; the task stack keeps only the 2-byte return PC. One character costs 3520 T-states. The `BBR` write and the stack load take a few T-states. That order stays.

A task stack lives in its bank, so its saved SP is below `0xF000`. The entry path rejects a stack that has climbed into common.

`task_bbr_system` writes `BBR` `0xF0`. The next instruction is `ld sp, STACK_TOP`. `task_bbr_task` writes the task `BBR`. The next instruction is `ld sp, hl`. Kernel-mode entry writes neither. `shell_svc` and `sys_kill` also write `0xF0`, so the TCBs and the port binding are visible. `client_exit` writes `0xF0` for the same reason. ASCI service does not write `BBR`. The product PRT path in `serve` maps the shell bank for the orange lamp and restores the saved `BBR` before it returns.

![The two BBR writes, each followed by a load of SP](../diagrams/bank-switch.svg)

## 2. Boot

The seated boot is sector 0, then the plan payload at physical `0x1000`.

![Sector 0, the plan payload, and the first nu_decision](../diagrams/boot-path.svg)

### 2.1 Sector 0

`src/boot/bootrom.asm` is sector 0 of the SST39SF040. Reset enters `boot_main` with `BBR` at 0. That path does not copy the sector. A valid header continues at physical `0x1000` (`src/boot/planload.asm`). The shell `flash` command enters `burn_enter` at `0x0003`. That path writes `BBR` 0, copies the sector to SRAM at physical `0x80000`, then writes `BBR` `0x80` so the burner continues from that RAM copy. The value matches CP/M bank 1. The burner does not start CP/M. Cold boot does not write `BBR` `0x80`. The burner programs from chip `0x1000` and does not erase sector 0. The clock gate is `docs/bench/bench-inventory.md`. The seated steps are `docs/bench/board-test.md`.

### 2.2 Plan payload

`src/boot/planload.asm` is the payload at physical `0x1000`. The boot ROM jumps there when the header matches. The payload runs from flash with `BBR` at 0. It does not write `BBR` to `0x80`.

1. Disable interrupts.
2. Write `CBAR = 0xF0`, `CBR = 0xF0`, and `BBR = 0`.
3. DMA `0x1000` bytes from physical `0x0F000` to physical `0xFF000`. That is the kernel, into common RAM.
4. DMA `0xF000` bytes from physical `0x10000` to physical `0xF0000`. That is the shell page. The length stops at `0xFEFFF`, so the copy does not write the kernel.
5. Set `I = 0xFF`, `IL = 0xE0`, and interrupt mode 2. Jump to `proof_main`. The packer fills that address.

### 2.3 Install the shell bank and enter the scheduler

`proof_main` in `src/kernel/system.asm` does not create a client. It does not write at `0x0066`.

1. Store the kernel canary, load the kernel stack, and set `in_kernel`. Start PRT0 at reload 7199.
2. Enable interrupts. `install_bank` copies logical `0x0000`–`0xEFFF` from the flash window at `BBR` 0 into `BBR` `0xF0` only. A strike during the copy is kernel mode and does not save a task SP.
3. Disable interrupts. Map `BBR` `0xF0`. Clear `KDATA` through `CODE_ORIGIN`. The copy left ROM bytes there.
4. Initialise ASCI0 and ASCI1. `asm_asci1_init` programs 9600 baud. The next write sets `CNTLB1` to `0x01`, so the port runs at 115200.
5. Map the shell bank. Plant `JP` at `0x0000` to `shell_trap`.
6. Initialise the four ready lists. Frame the disk thread and idle in the shell bank. Insert the disk thread at priority 2 and idle at priority 0. `shell_bind` frames the shell ready at priority 3 and binds ASCI0 to it. Banks `0x80` through `0xE0` stay empty until `cpm`.
7. `jp nu_decision` runs the first thread. That decision is the end of boot.

`JP 0`, BIOS WBOOT, and BDOS function 0 enter `cpm_bios_wboot` at `0xFF03`. The body reads ITC bit 7. A TRAP kills the current task. Otherwise `ccp_reload` releases this bank's write claims, clears the login vector, the read-only vector, and the open file, sets the DMA address to `0080h`, keeps the user and drive at `0004`, and logs that drive in. It does not call function 13. It copies the CCP, replants page zero, and enters `CMMND1` with C holding the user and drive from `0004`. The prompt is printed before any later disk call.

## 3. Task life cycle

A thread is a TCB plus a register image. The image lives in the TCB's 22-byte kernel-owned frame slot; only the 2-byte return PC stays on the task stack. The TCB fields are SP, BBR, I, priority, state, a one-byte syscall result flag, the result byte, a list item, and the frame slot (`src/kernel/z180.inc`). `I` is stored for the banked fault and kill path; `task_resume` forces `I = 0xFF` on every resume, so a task store to `I` does not survive. State is `READY` (0) or `BLOCKED` (1). The TCBs sit in the shell bank at `0x0200`. The clients are A through G. `pxCurrentTCB` in common memory points at the running one.

Boot inserts the shell ready, with the disk server and idle. The seven client banks stay empty until `cpm`. `cpm` prints `Bank N`, creates one client, and gives it the shell's port. The shell returns to the command loop, skips `>`, and waits in `getline` with no port. A bank that has never mounted still starts. The product does not print `no drives`. The disk thread and the client run. `rmb` clears a client from the shell prompt, after a port has returned.

A second `FN_SHELL` while one take is current returns `0xFF`. The first taker stays blocked. `FN_RELEASE` clears `SHELL_FROM`. A kill of the monitor wakes that taker and clears `SHELL_FROM`. A kill of the taker clears `SHELL_FROM` and does not wake it.

`sys_kill` detaches the caller from the disk waiter, the disk queue, and every console chain. It then blocks that caller. A later wake cannot insert the dead task. It does not park two readers on one port.

The shell is `BBR` `0xF0`. `BBR` `0x80` is CP/M bank 1. The shell moves an ASCI port with `Ctrl-[` and `Ctrl-]`; a client uses `Ctrl-\` then one of those keys. A client owner receives both bytes as data. The shell may be left with no port. There is no `con` command.
This nucleus has no detach primitive.
Compute and disk work continue.
A task blocked on the console stays parked until a byte arrives or that task is killed.
A ready task at priority 3 runs before the disk thread.
A yield from that task does not run the disk thread.

### 3.1 Create

`build_frame` (`src/kernel/system.asm`) maps the thread's bank, plants the task canary, and builds a FreeRTOS Z180 register image once: PC, AF, a synthesised IFF word, then the remaining registers. It copies the 22-byte image into the TCB frame slot and writes the return PC at `frame_top - 2`, so `TCB_SP` points at that PC. The IFF word is `ld a, 0x7F` / `inc a`, which sets the overflow flag. The restore treats overflow as "interrupts were enabled". The list item is inserted at the tail of that priority's ready list.

`cpm` is a placement into an existing TCB. `client_load` DMA-copies the CCP from the flash window at `BBR` 0 into the asked bank. `plant_page0` plants page zero and writes `JP ccp_reload` at the return site. `cpm 0` is refused. `JP 0` at the end of a program enters `cpm_bios_wboot` at `0xFF03`. A program return, a warm boot, and BDOS function 0 enter `ccp_reload`. That path copies `0xE000`–`0xE8FF` back from the flash window at `BBR` 0 in one 2304-byte DMA burst, polls until the copy finishes, replants page zero, and enters `CMMND1`. It does not call function 13. The fresh image has `BATCH` clear, so the prompt reads the keyboard. `$$$.SUB` is a normal open after that prompt, not part of the call that has to finish before `A>` exists. The reloader parks SP on `bdos_stack` except while it maps the shell to record write claims; interrupts are off for that map, so a frame cannot land in the copy. The live stub at `0xE900`–`0xEFFF` is not copied. The allocation cache sits past `0xE8FF`, so a program exit does not clear it.

### 3.2 Run

`nu_decision` wakes any console whose ring has a byte, checks the kernel canary, then walks ready lists from `READY_TOP` downward (`src/kernel/nucleus.asm`). The first list with a non-zero count is taken. `select_next` returns that list's next owner. The owner is stored in `pxCurrentTCB` before its state byte is read. Resume and `fail_spin` take the TCB from that word. A chain search leaves `HL` on the link word. A TCB whose state is blocked at that point stops in `fail_spin`. A blocked thread is removed from its list when it blocks, so a healthy list contains ready threads only. On the product image `nu_decision` is `dec_head`. It still wakes consoles and transmit waiters. It resumes the current task without the walk when those wakes changed no ready count and that task is the only ready task on the highest non-empty band. Two ready clients still walk. The orange lamp runs every tick in the slow and fast modes, and every 32 ticks in hold and bank mode.

`task_resume` loads SP and BBR from the TCB and forces `I` to `0xFF`.
It writes `BBR`, switches to that stack, and pops the image.
It rewrites `IL` to `0xE0` before the enable.
The enable is `ei` / `ret` or `ei` / `reti`. A syscall return patches A in the image and uses `ret`. An interrupt return uses `reti`.
The kernel loads `I` with `0xFF` and `IL` with `0xE0` before each enable.
A task may change `I` while it runs. The next kernel enable restores the common table.

A shell, disk, or idle canary fault, or a task SP that has entered common RAM, runs `fault_task` (`src/kernel/nucleus.asm`). A store in the client TPA does not. The built image does not plant a client canary at all; the shell, disk, and idle keep theirs. `fault_task` records the caller's bank for the disk reaper, clears that task's port and chain claims, blocks it, and reschedules. The shell, the disk thread, and idle keep running. The kernel canary, an empty ready set, a blocked TCB on a ready list, nest depth, and a syscall from kernel mode still stop the machine in `nu_fail`.

### 3.3 Block and wake

`mark_blocked` sets `STATE_BLOCKED` and unlinks the list item. `wake_ready` sets `STATE_READY` and inserts the item at the tail of the thread's priority list.

Console input takes a byte when that port's chain is empty.
A second reader blocks behind the chain and does not take the byte.
The slow path arms, disables, and reads the wake flag again.
A byte that arrived in that window is taken and the thread stays ready.
`wake_consoles` gives queued readers the bytes already in the ring.

Each port has its own waiter chain. `sys_conin` takes a byte from the ring of the port this task owns.

`FN_CONST` on an empty ring does not block. It leaves the caller ready and switches. `FN_YIELD` does the same with result 0.

A disk user blocks in `FN_DISK` until the disk thread executes `FN_DONE`.

### 3.4 Stop

`sys_kill` and `client_exit` stop a task. They map the shell bank, reap the bank, clear the port, and detach the chains. The idle thread is the ready thread of last resort. An empty ready set stops in `fail_empty`.

## 4. Syscall path

Page zero of a user bank is `JP` at address 0 to `wboot`, and `JP` at address 5 to `_cpm_bdos_fbase` (`src/kernel/system.asm`). On the shipped image that address is `0xE906`. A task reaches BDOS with `call 0x0005` (`src/cpm/tasks.asm`).

`_cpm_bdos_fbase` is the CPM-IDE fragment `cpm22bdos.asm` lines 170–217, copied unchanged into `bdos_fbase.inc`. It indexes `functns` in the stub (`src/cpm/bdos.asm`).

BDOS entry shape matches CPM-IDE 3.0 (and classic BDOS): 6 serial bytes at +0 (`00 16 00 00 00 00`: `SNH=0`, `VER*10+REL=0x16` for 2.2, `REV=0`, `SNL=0`), `JP fbase` at +6 (callers enter at +6 via `CALL 5`), 4 error vectors at +9 (`badsctr`, `badslct`, `rodisk`, `rofile` into the disk ROM), then `fbase`. `ccp` equals `_cpm_bdos_head`/`bdos` at `0xE900`; same offsets, same jumps, same error bytes as `common/cpm22bdos.asm`. Page zero `CALL 5` lands at `0xE906`. `CALL 0` enters via `bios_wboot`.

| BDOS function | Where it runs |
| --- | --- |
| 0 warm boot | `cpm_bios_wboot` at `0xFF03`. A TRAP kills the task. Otherwise the same `ccp_reload` path as `JP 0`: claims released, no function 13, CCP copied, `CMMND1` entered. |
| 1, 2, 11 console | Product function 2 is `cpm_bios_conout_body` in common. The port lookup hits `port_cache`, and the byte still enters `FN_CONOUT`. Product function 11 is `fn11`: the status check stays in this bank, and an empty console yields once, then returns 0. Function 1 waits in `cpm_bios_conin_body`. The proof image calls `FN_CONST`, `FN_CONIN`, and `FN_CONOUT`. |
| 10 line editor | `go_line` calls the CPM-IDE `ed_line` in this bank (`src/cpm/bdos.asm:88–109`). |
| 13–23 and 33–35 | `disk_go`. The disk thread runs the ROM. Function 13 still pulls and pushes the whole context. |
| 25, 26, 32 | Stay in this bank: current drive, DMA address, user number (`src/cpm/bdos.asm`). |
| 3 reader | The product `reader` jumps to `cpm_bios_reader_body`: a blocking, prefix-free read on the caller's port. BIOS READER and BIOS CONIN use the same body, so XMODEM `/X0` and `/X1` are raw. BIOS PUNCH writes to the console. |
| 24 login vector | `fn24` in this bank. It returns `bdos_login`. No disk call. |
| 27 | A hit in `alv_try` returns `bdos_rec` with no disk call. A miss peeks the function byte and the drive byte by DMA, builds the vector in the shell `bdos_rec`, and ships that vector to the caller's `bdos_rec`. The status word is `bdos_rec`. No client TPA is written and no 512-byte window exists. |
| 31 | `fn31` in this bank. It returns the fixed `bdos_dpb` already in the stub. No disk call. |
| 28 write protect, 30 attributes | `disk_go`; the ROM sets the drive R/O bit or the file attribute. |
| 29 R/O vector | `getrov`; returns this bank's `bdos_ro`. |
| 36 set random record, 40 zero-fill write | `disk_go`; the ROM computes the random field and writes with zero fill. |
| 37 | `not_ready`, status `0x00FF`. |
| 38, 39 | Return the zero status the fbase stored. |

`bind_port` selects the console. The product jumps to `cpm_bios_port`, which reads the shell-bank binding. Register C of a console syscall is the function. Register B is the port. Register E is the small argument (`src/kernel/z180.inc`).

`syscall` (`src/kernel/nucleus.asm`) disables interrupts, saves the interrupted SP, switches to the kernel stack, saves B and E, and builds the same register image an interrupt builds. A task entry is copied to the TCB slot. `task_join` then:

- If `in_kernel` is already set, takes `kmode_entry`. A syscall from kernel mode stops in `fail_svc` (`src/kernel/nucleus.asm:192–193`).
- Otherwise saves the task SP and BBR, stores `I` as `0xFF`, maps the shell bank with `BBR` `0xF0`, loads the kernel stack, sets `in_kernel`, enables interrupts, and enters `svc_dispatch` (`src/kernel/nucleus.asm` `entry_syscall`).

The frame records interrupts enabled.
Return from a syscall always enables.
A program that entered with `DI` resumes with `EI`.

`svc_dispatch` selects the disk, console, yield, pause, and kill calls. `shell_svc` selects `FN_CLIENT`, `FN_SHELL`, and `FN_RELEASE`. The product image also selects `FN_LOOK`, `FN_CLEAR`, `FN_BIND`, and `FN_PWAIT`. `FN_DLOCK` and `FN_DUNLOCK` are removed. The product does not dispatch `FN_COM`. Any other function resumes the caller with `A = 0xFF`.

A caller that is not the disk thread gets `A = 0xFF` from `FN_ACCEPT`, `FN_PAUSE`, and `FN_DONE`. A privileged call from any other caller, and any unknown function, also resumes that caller with `A = 0xFF`; the machine keeps running.
The proof image still has `FN_COM`. That call returns `A = 0xFF` unless banks B and C are blocked and off every waiter chain. A zero-filled TCB is not blocked, so that call is refused.

A result returns through `return_a`, which stores the byte in the TCB and resumes that same thread, or through `return_switch`, which stores the byte and calls `nu_decision` so another ready thread can run. On resume the byte is written into the stacked A (`src/kernel/nucleus.asm:1612–1615`).

Console output calls `asm_asci0_putc` or `asm_asci1_putc`. Console input calls `asm_asci0_getc` or `asm_asci1_getc`. Those bodies are the z88dk SCZ180 driver, generated into `asci.inc` by `tools/adapt/drives_consoles.py`. The nucleus calls them and does not reimplement the ring.

Transmit is interrupt-driven in normal operation on both channels under the same top/bottom-half discipline as receive: `sys_conout` queues via `putc` (which arms `TIE` when queuing), the `serve` top half drains while `TDRE` is set, and `wake_tx` in `nu_decision` sends the pending byte and readies that writer when the ring has space. On the product image that drain stops after eight bytes and leaves `TIE` set when the ring still holds a byte. This UART clears `TDRE` for one character time after a write, so a recheck that does not spin often sends one byte. The proof image still drains one byte. When the ring is full, or a writer is already waiting, the caller blocks on that port's chain and keeps the byte in `TCB_RES`. There is no polling spin. Boot stays polled (sector 0, the loader, install, and the host-port `putc` use direct `TDR` writes with no `TIE` and no ISR) because the rings, TCBs, vectors, and `in_kernel` are not up yet. Enabling `TIE` before those exist reads an uninitialised `TxCount` and writes `TDR` while `TDRE` is clear. Handover is after `proof_main` sets `in_kernel`, kernel SP, rings, `IL`/`IM2`, and PRT: tasks use `sys_conout`, which arms `TIE` only when queuing, and the ISR owns the drain. Tick/char budgets stay consistent: `CHAR_T` 3520 T-states per byte, `TICK_T` 144000 per 256 Hz tick.

## 5. Interrupt path

Mode 2 delivers PRT0, ASCI0, and ASCI1 through the table at `0xFFE0`. The stubs `prt0_isr`, `asci0_isr`, and `asci1_isr` save the interrupted SP on a common scratch, switch to the kernel stack, record the source, and build the register image (`src/kernel/nucleus.asm`).

![PRT0 through the decision and back](../diagrams/tick-path.svg)

On the task path, `task_bbr_system` maps the shell bank (`BBR` `0xF0`) before the timer clear. `serve` then reads `TCR` and `TMDR0L` once. The PRT stub has already incremented `tick_count` in common memory. The entry path does not clear PRT0 a second time.

After `in_kernel` is set (`src/kernel/nucleus.asm` `tick_flag`):

- Source syscall enables and enters `svc_dispatch`.
- Any other source calls `serve` while interrupts are still off, then enables and enters `nu_decision`. The receive drain stores each byte before it returns. The interrupt body does not enable. The status and data pair stays off. PRT's count stays off until the `ei` after `serve`.

`serve` (`src/kernel/nucleus.asm:244–270`) is the top half:

- ASCI0 calls `asm_asci0_interrupt`. ASCI1 calls `asm_asci1_interrupt`. The generated driver stores the byte and sets `asci0_rx_wake` or `asci1_rx_wake`, then `ret`. The driver's own `ei` / `ret` pair is not what returns from the interrupt. The nucleus returns.
- PRT reads `TCR` and `TMDR0L` once, then calls `rx_keep`. The product tick drives the orange lamp from `led_mode` on every tick when the mode is slow or fast, and when `(tick_count) & 31` is zero in hold or bank mode. That tick maps the shell bank, calls `led_apply`, and restores `BBR`. A skipped lamp tick leaves `BBR` unchanged in `serve`. The rings stay in common RAM.

Kernel-mode entry runs when `in_kernel` is already set (`src/kernel/nucleus.asm`). The image is placed below the interrupted SP, so it never covers the outer return PC. This path does not write a TCB and does not leave `BBR` changed. The product PRT serve maps the shell for the lamp on the ticks that drive it, and restores the saved value before it returns. It increments `nest_depth`, calls `serve`, decrements the depth, pops the image, and `reti`. Depth at or above `NEST_LIMIT` stops in `fail_nest`. `NEST_LIMIT` is 5. Five frames fit in the 128 byte stack. The ASCI top half does not touch a TCB.

A kernel enable runs only after the kernel stack is the live stack and `in_kernel` is already 1. Task resume clears `in_kernel` before its `ei`. The epilogue is `ei` / `ret` or `ei` / `reti`. `docs/architecture/ei-landing.md` is the map of which regions are critical and why each enable has the shape it has.

`PORT_OFF` and `PORT_HOLD` assemble only when `HOST_BUILD` is 1. The socket image leaves `HOST_BUILD` clear.

## 6. Disk path

One disk thread owns the BDOS filesystem. Its body is `disk_thread` in `src/disk/disk.asm`. It is priority 2. A ready monitor at priority 3 runs first. A ready disk thread runs before a client at priority 1. This thread is the only caller of the mini-FAT. It runs one request at a time, and it does not take record locks. A product shell file command submits one job to this thread. The shell does not call the card itself; there is no card hold. Open (function 15) and read (function 20) refuse when another bank holds that file. They do not take a claim. Functions 21, 22, 34, and 40 take one write claim for that file. A second writer is refused. Functions 28 and 30 are refused while another bank holds the name.

A zero FCB drive byte means the current drive. `ow_id` writes that letter back into the FCB. A later close names the same directory. The reap table holds one byte for each of the seven client banks and one for the shell bank, eight slots in all. A full table does not overwrite a recorded bank. A bank is cleared from the table when it is created again, so a stale entry cannot release a new client's claims. `rmb` records that bank so the disk thread drops its write claims.

### 6.1 From the user bank

`disk_go` in `src/cpm/bdos.asm` runs in the caller's bank. Interrupts stay enabled while it stages the request:

- Functions 13 and 14 pass E and do not copy an FCB. The proof image's function 24 does the same. The product answers function 24 in the stub.
- Function 18 does not stage DE.
- The proof image copies the 128-byte DMA record in before functions 21 and 34. The product disk thread DMAs that record from the caller's `bdos_dma` into the shell `bdos_rec`.
- Product function 24 returns `bdos_login` in this bank. Product function 31 returns the fixed `bdos_dpb` in this bank. Neither enters the disk thread.
- Product function 27 copies no FCB. A cache hit returns `bdos_rec` in this bank. A miss enters the disk thread, which peeks two bytes and does not pull the context.
- Other staged calls copy 36 bytes of FCB into `bdos_fcb` inside `disk_ctx`.
- Then `syscall` with `FN_DISK`.

`sys_disk` queues the caller's TCB. `disk_waiter` is the one request in service. Up to `Q_SLOTS` (2) further callers wait in `q_waiters`. A further caller resumes with `A = 0xFF`, yields, and tries the call again. If the disk thread is blocked in `FN_ACCEPT`, the oldest queued TCB becomes `disk_waiter` and the thread is woken with `A = 1`. On the product image that wake resumes the disk thread directly when the shell band is empty. A ready shell still walks. When the disk thread blocks again, one ready client resumes the same way. Two ready clients still walk. If the disk thread is already running, the new caller stays queued. The user is marked blocked either way.

### 6.2 On the disk thread

The thread clears the FAT work area and enters the accept loop. It does not mount at boot. `disk_ensure` starts the card, calls `fat_mount`, and counts free clusters into the volume record on the first request. That count is not written to the card. A missing card leaves the volume unmounted, and the next request tries again. Letter clusters come from the shell drive row. `drives_install` skips the 64-byte copy when the waiter `BBR` and `drv_epoch` still match the last install. The epoch is one byte. A wrap stores 0xFF in `drv_seen_bbr`, so the next install copies the row. The copy and the bump run with interrupts disabled. A sector lands in `secbuf`. The product record DMA is one burst from the shell `bdos_rec` to the caller's `bdos_dma`. `disk_ctx` does not carry the record. Function 27 rounds each letter file to whole 8 KB blocks and returns the 128-byte vector in the caller's `bdos_rec`. A repeat call for the same drive hits while `alv_gen` for that drive is unchanged. Functions 16, 19, 21, 22, 23, 30, 34, and 40 bump every drive's generation, and so do the disk-thread write, mount, store, put, alloc, free, and format completions. Function 13 does not. The generation is one byte. A wrap stores 0xFF in `alv_cache_drv` in the shell bank and in every client bank, so the next function 27 walks. Function 31 does not run on this thread. Neither function writes the TPA.

The loop is `FN_ACCEPT`.

`disk_pulled` calls `disk_reap` before `ctx_pull`. A product function 27 miss peeks the function byte and the drive byte, then skips both context copies. Every other product request still pulls.
The loop also reaps at the top.
A request that arrived while the thread was blocked is reaped before service.

On a request, `ctx_pull` DMA-copies `disk_ctx` from the user bank into the shell bank at the same logical address (`src/disk/disk.asm`). `rom_go` indexes `romfns` with the function number and jumps to the CPM-IDE disk ROM. `ctx_push` copies the context back. `FN_DONE` wakes the user with result 0 from the disk thread's point of view. The user's BDOS status is the HL the ROM returned, stored in `disk_ctx` before the copy back.

After `FN_DISK` returns, the stub copies an opened FCB back to the caller. The proof image also copies a read record from `bdos_rec` to the DMA address. On a hit, the product record is already there: the disk thread wrote it with one DMA. A miss leaves the caller buffer alone.

### 6.3 Sectors, and the card

`ide_read_sector` and `ide_write_sector` in `src/disk/ramdisk.asm` move one 512-byte sector through `secbuf` and the CSI/O card. Carry is clear when the card refuses. Product shell file commands enter this thread as one job. They do not call the card beside it.

Mini-FAT is the z88dk classic sources linked by `tools/z88dk_link.py`. The shell bank holds that library. The card wait is the same 1024-tick and 256-tick counts as the shell. `tick_count` in common memory is the clock. There is no `prt_ticks` word.

## 7. Where a shipped file is included

| Shipped source | Generated name | Linked by |
| --- | --- | --- |
| z88dk `crt_page_zero_z180.inc`, reset `push af` removed | `page0.inc` | boot-loader only |
| z88dk ASCI0 init and putc, buffers | `asci_ca1.inc` | boot-loader only |
| z88dk SCZ180 ASCI interrupt, getc, putc, init, both ports | `asci.inc` | io-console and every later stage, plus the shipped system |
| CPM-IDE `cpm22bdos.asm` lines 170–217, 411–597, 2278–2459 | `bdos_fbase.inc`, `bdos_char.inc`, `bdos_edit.inc` | io-personality stage and the shipped system, in the user-bank stub |
| CPM-IDE `cpm22bdos.asm` lines 731–2271 and 2461–4029, then the e2d17b2 grown-size publish and `zero_gap` fill | `bdos_disk.inc` | the shell bank |
| z88dk classic minifat, the file list in `docs/upstream/z88dk-additions.md` | linked objects | the shell bank |
| z88dk `libsrc/target/scz180/device/csio/z180/csio_sd_*.asm` and `libsrc/l/util/8-8080/l_mirror.asm` | linked objects | storage-disk stage |
| `tests/storage/disk/image/sdconst.inc` | source file (`diskio-bounded-wait`) | storage-disk stage (`sdtime.asm` reads the constants) |

ASCI and page zero are still generated by `tools/adapt/*.py` for the case that includes the fragment. Minifat and CSI/O are linked by `tools/z88dk_link.py`. Set `Z88DK` to the z88dk checkout and `CPM_IDE` to the CPM-IDE checkout. `docs/architecture/reuse.md` is the case-by-case account. `docs/upstream/z88dk-additions.md` is the list of gaps.

## 8. Finding the line

Open `src/` for the procedure in sections 3 through 6. Open the directory named in section 7 when the line is a generated include or the card wait. Open `src/boot/` for section 2. The same label in a frozen stage is that mechanism on the day it was proved. The copy the full machine runs is the one in `src/`.

## 9. Console switch

The shell moves the port with `Ctrl-[` and `Ctrl-]`; the key is not delivered to the shell. A client receives `0x1B` and `0x1D` as data and steps with `Ctrl-\` first. The shell is in that ring. `cpm` prints `Bank N` and gives the shell's port to the client. The shell waits with no port. `rmb` clears one bank from the shell prompt. The procedure is `docs/architecture/console-and-disks.md`.

## 10. FreeRTOS and MP/M

FreeRTOS is a reference for the switch and for the list and queue shapes. It is not the product. The port is FreeRTOS 11.1.0 for `+scz180`. Its save does not store `BBR` or `I`. Its tick calls the scheduler with interrupts still off. PRT outranks ASCI, so that walk can miss a serial byte. The port also enables a timer task, eight priorities, stream buffers, and event groups.

This nucleus keeps the register image and adds `BBR` and `I`. The tick increments `tick_count`, maps the shell bank, clears PRT0, and sets `in_kernel` before it enables interrupts. The ready-list walk then runs with interrupts on. An interrupt in that walk takes the kernel-mode entry and does not store a task frame on the task stack. There are four priority bands. There is no budget and no period.

MP/M II is the client model. One resident system serves many banks. A console is not a memory bank. MP/M II is not a second dispatcher. An XIOS, if one is built, is a client on this nucleus. MP/M II wants about 13 KB to 16 KB of common memory. This machine keeps `CBAR` at `0xF0`, so common memory is 4 KB. MP/M II stays reserved until a later common size is chosen.

The shape is a small trusted nucleus and a set of servers. The nucleus owns the switch, the interrupt entry, the two `out0 (BBR)` sequences, and the ready-list decision. The disk server owns the filesystem. The CP/M personality owns the COM file view. A client reaches a server by a short handoff. The Z180 has no user mode and no MPU. The nucleus does not claim isolation it cannot enforce.
