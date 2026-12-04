# Z180 microkernel for CP/M 2.2 (MP/M optional)

Working plan for an interrupt-driven realtime nucleus on the Z8S180. CP/M 2.2 applications are the required clients. MP/M-style clients are a later option. The prototype is the SC131. It is expendable, and its flash is a socketed DIL part that programs out of circuit. The design target is the same doubled clock and one memory wait as the YAZ180, after the part marking is read. The YAZ180 is the later board, with the APU, I2C, and PPIDE.

This document is the session-0 report. It records the hardware limits, the software limits, the kernel shape that fits those limits, and the order of later increments. It does not change any source tree.

The adjudicated review beside this file is `z180-microkernel-review.md` (input commit `7987b25`, 504 lines). Its findings are adopted below. Each one is an issue or a design thought, and the plan that follows is the plan after those findings.

## Recommendation

Design the whole machine first, then fit the code that already exists into that shape. The memory map stays the YABIOS 60KB-bank / 4KB-common split, because the Z180 MMU forces it. The software stack does not stay a private CP/M image in every bank.

The machine has four layers. A COM file sees CP/M 2.2. The personality that implements that view is the CPM-IDE BDOS (`common/cpm22bdos.asm`). The stub addresses its working set with absolute loads, so the smaller step is a per-bank copy of the stub and that working set. One shared code image, with a pointer in the common area, is the later rewrite of those loads. The nucleus under the personality is one dispatcher, sized for the serial budget and for the 4KB common area. Its task switch is the Z180 FreeRTOS port’s register image, because that sequence is a complete switch for this CPU, with `BBR` and `I` added. Its ready lists and queues follow `tasks.c`, `list.c`, and `queue.c`, because those shapes have been proven. Its clients follow MP/M II, because that system has been proven with CP/M 2.2 and later programs: one resident OS, many banks, consoles counted apart from memory banks, and a clock-and-bank layer that is not a second kernel.

The first disk service is CPM-IDE mini-FAT (`common/fatfs.asm`). That code already implements directory search, wildcards, extents, the allocation map, and rename and delete, and the host suites already print `BDOS_DISK_OK` and `MINIFAT_OK`. ChaN FatFs is a later port, and only if the single-volume filesystem is still the requirement after mini-FAT is running. A file API does not supply those directory operations. Swapping the label is a rewrite, and it was the largest item in the earlier plan.

Libraries stay in the language they are already written in. The hot path stays assembly.

Common Area 1 stays the top 4KB (`CBAR = 0xF0`, logical `0xF000`–`0xFFFF`). Each application bank is a 64KB physical stride whose top 4KB is covered by that common area, so the program sees 60KB. `BANK_0` is the system bank. The startup that programs `CBAR`, `CBR`, and `BBR` is a custom block. The stock `+scz180` preamble programs a different `CBAR`.

MP/M, if it is built, is a client personality on the same nucleus. It is not a second dispatcher.

On the SC131 that layout yields **7 CP/M banks** plus the system bank. On the YAZ180 it yields the banks YABIOS already planned: system `BANK_0` plus **12 application banks**. Two of those can be interactive. The machine has two ASCI ports.

## A current microkernel, and the nucleus this CPU can hold

A current microkernel is a small trusted nucleus and a set of servers. The nucleus owns the switch, the interrupt entry, and the right to change an address space. Servers own devices and policies. A client reaches a server by a short synchronous handoff. The handoff is the common case, and it is the path the kernel makes fast. seL4 is the system that states this with a machine-checked proof. L4 is the construction the proof grew from. The Z180 can hold the shape. It cannot hold the protection.

### What seL4 schedules

seL4 MCS (mixed-criticality scheduling) separates a thread from the CPU time it may use. A scheduling context carries a budget and a period. The scheduler runs the highest-priority thread that is not blocked and whose context still has budget. When budget equals period, the context is a round-robin timeslice. When budget is smaller, the thread is a sporadic server and drops out of the run queue until the period replenishes it. Signal and IPC delivery is priority-ordered. Threads of one priority with a full budget run round-robin.

A passive server has no scheduling context of its own. On `seL4_Call` it receives the caller’s context. On `seL4_ReplyRecv` it returns that context. The server runs because a client called it, on the client’s time, and a higher-priority thread still preempts that donation. Timeout faults, which would let the server recover when the donated budget runs out, are a later MCS extension. seL4 Microkit packages the same pair: budget, period, and a passive flag, with round-robin inside a priority.

The IPC fast path is the short call. It applies when the operation is `seL4_Call` or `seL4_ReplyRecv`, the message fits in the register arguments, both address spaces are valid, no capability is transferred, and no ready thread outranks the thread being unblocked. Anything else takes the slow path.

A preemption during kernel execution is a real bug class on that kernel. Revoking a capability can delete the current thread or its scheduling context while the kernel is still running, so the timer path has to test that they still exist before it charges them (seL4 commit `acdf0be`). The rule that transfers is: an interrupt that lands inside the kernel does not assume the current thread pointer is a task it may switch.

### What L4 already required

The Karlsruhe construction notes state the same machine in teaching form. L4 offers threads and address spaces, and two mechanisms, IPC and mapping. Priorities are fixed. Each priority has a ready list, and the scheduler takes the next thread on the highest non-empty list (round-robin inside the priority). A short call whose partner is already waiting does not enter the scheduler. The kernel switches straight to the receiver and donates the rest of the sender’s timeslice. That donation is the ancestor of the passive server.

The same notes fix the kernel stack. One kernel stack for the whole CPU means kernel-mode code is not preempted onto that stack as if it were another thread. Preempting it needs a continuation, or a second stack, and a rule for which pointer is a task. The Z180 has no separate interrupt stack register. The nucleus has one kernel stack, at `0xFFDE`.

### The essence to build here

Five properties are the design. They are small enough to assemble, and they are the part of seL4 and L4 that does not need an MPU.

1. The trusted nucleus is the switch, the interrupt dispatch, the two `out0 (BBR)` sequences, and the ready-list decision. It lives in Common Area 1 and in `BANK_0`.
2. Everything else is a server with a drawn address space: the CP/M personality, the disk server, and later an XIOS. A COM file is not linked with any of them.
3. The common handoff is short. Console calls run in the caller’s bank. A disk request is a small copy into a queue. When the disk server is already waiting, the request can dispatch it directly and skip the ready-list walk, which is the fast path. The queue remains the correct path, and the direct dispatch is an optimisation after that path is measured.
4. Preemption points are explicit. The tick clears PRT0, loads the kernel stack, sets `in_kernel`, and only then enables interrupts. The decision runs with interrupts on. An interrupt that arrives while the decision is running takes the kernel-mode entry: push, serve the device, return, and leave every task pointer alone. The order and the host strikes are `docs/architecture/ei-landing.md`.
5. The scheduler is four priority bands, highest ready first, round-robin inside the CP/M band. The disk server runs because a client queued a request, at a band above the client, so the request is not delayed behind a compute-bound COM file. That is the passive-server idea reduced to a priority. There is no budget and no period.

Left in the reference, and out of this image: capabilities, reply objects, scheduling-context budgets, timeout faults, recursive address-space mapping, and a proof of isolation. The Z180 has no user mode and no MPU. Common Area 1 is 4KB. A bad store in a COM file can stop the machine. The nucleus does not pretend otherwise.

The four bands already match “highest priority ready, round-robin inside a band”. The disk server is not a timer daemon at a private priority. It runs when a client calls it. A 1 kHz tick and a budget in microseconds are a later measurement, not a second scheduler.

## Integrated system

A modern small kernel is a set of layers with one owner each. The layer above calls the layer below through a short request. It does not reach into the layer below’s static data. On this CPU the request is a few dozen bytes copied while the caller’s bank is still mapped, because a pointer into that bank is meaningless once `BBR` changes.

```
COM file in a user bank
    CALL 5, C = function, DE = argument
        CP/M 2.2 personality  (cpm22bdos.asm, per-bank copy)
            console path stays on the caller and waits in the nucleus
            disk path latches the FCB or the 128-byte record, then syscalls
                nucleus, one dispatcher
                    switch in common memory
                        FreeRTOS Z180 register image, plus BBR and I
                    kernel-mode entry for an interrupt during the decision
                    ready lists and queues in BANK_0
                        tasks.c / list.c / queue.c shape
                    disk server
                        mini-FAT fatfs.asm     first filesystem, one owner
                        ChaN FatFs ff.c        later port, one owner
                            sector read / sector write
                                host: the RAM disk the CPM-IDE suites use
                                SC131: diskio_sd.c -> asm_sd_*   CSI/O
                                YAZ180: yaz180 diskio -> PPIDE
```

The COM file is the only thing in its TPA. It is not linked with FatFs, with the SD driver, or with the scheduler. It finds BDOS through the jump at `0005h` and the BIOS through the word at `0001h`. Those jumps land on the stub in that bank.

### Nucleus

The performance limit is the ASCI. It is the lowest internal interrupt and it has a one-byte holding register, about 95 µs at 115200 8N2. The Z8S180 ASCI driver also records a 4-byte receive FIFO. Anything that runs with interrupts clear above that source has to finish inside that window, or it has to execute `EI` after its own flag is clear. The stability limit is one dispatcher, one disk owner, a bank switch that never resumes a task on the wrong stack, and a kernel-mode entry that never stores the kernel stack into a TCB.

FreeRTOS is a reference for the switch and for the list and queue shapes. It is not the product that ships. The port in `z88dk-libraries/freertos` is FreeRTOS 11.1.0, built for `+yaz180` and `+scz180`. `portSAVE_CONTEXT` pushes both register files, IX, IY, and the interrupt flag (`ld a,i` / `jp po`), then stores SP at the first word of the TCB. The yield restore ends in `ret`. The ISR restore ends in `reti`. That is a complete register switch for this CPU. It does not store `BBR` or `I`. The same tree’s `timer_isr` then calls `xTaskIncrementTick` and `vTaskSwitchContext` with interrupts still off. That call is the wrong default on this machine: PRT outranks ASCI, so a C list walk inside the tick steals the serial budget. `FreeRTOSConfig.h` also turns on timers, a timer task at the top priority, eight priorities, stream buffers, and event groups. Those exist to make a general kernel. This machine does not need them. `Arduino_FreeRTOS_Library` is an AVR port of a later release and is not a source here.

What the nucleus takes from that port:

- The register image, the SP-at-the-first-word store, `ret` on a yield, and `reti` on a tick. `ret` is also a correct ending for an on-chip source on this board. See the review finding on `RET`.
- The list shape in `tasks.c` and `list.c`: a ready list per priority, round-robin inside a priority, a blocked task off the ready list, a wake that puts it back.
- The queue shape in `queue.c`: the caller copies a small request, blocks, and an ISR or another task wakes it. The ASCI ISR itself only stores the byte and sets a wake flag. It does not run the queue code.
- The SC131 hosting rule, as a rule about banks: do not touch a TCB or a stack unless that bank is mapped. On the hosted port this is a gate (`BBR xor 0xF0`, and `SP` below `0xFF00`) around the C scheduler, because HBIOS disk I/O switches banks under the task. The theory is complete. The SC131 build is somewhat unstable through that disk path (`demo/hbios_torture` with `diskio_hbios`). The nucleus keeps the rule by mapping `BANK_0` itself before the scheduling decision, and it does not use the HBIOS disk path.

What the nucleus takes from MP/M II:

- One resident system, and a CP/M interface at each console. MP/M II was written for that client and has run it.
- Consoles and memory banks are different resources. This board has two ASCI ports and either 7 or 12 application banks.
- The clock interrupt may preempt. The dispatcher it calls is the only dispatcher. An XIOS is the BIOS plus the bank switch and the timer, which is the role of the common-area switch here. `Projects/yaz180/mpm21` is that client, later, on this nucleus.
- Per-process system data (drive, user, DMA, search) with one copy of the code. The CPM-IDE stub has that data. Sharing the code across banks is still a design, drawn under Personality.

What the nucleus takes from seL4 and L4 is the five-point essence above. The switch lives in common memory and uses documented Z180 operations (`in0`, `out0`, `tstio`). Save pushes the FreeRTOS register image on the task stack, holds SP in registers, writes the `BANK_0` value of `BBR`, and loads the kernel stack. No stack use sits between that `out0` and that `ld sp`. The scheduling decision then runs in `BANK_0`, with interrupts enabled once the PRT flag is clear, and with `in_kernel` set. Restore reads the next SP, `BBR`, and `I` into registers, writes `BBR`, then loads SP, again with no stack use between, then restores `I` and pops the image. `pxCurrentTCB` lives in Common Area 1. TCB bodies live in `BANK_0`. A COM file does not allocate kernel memory. Its stack is the stack in its bank.

Idle is `HALT`. `SLP` stays unused on both boards while the clock doubler is on. The tick is PRT0 at 256 Hz, reload 7199, from the kernel clock symbol 36864000, and only after the bench says the fitted part may run at that PHI. PRT0 is the higher of the two timers. The port’s tick is PRT1 so that an application can run beside the CRT’s PRT0. This image is the CRT, so it keeps one timer.

The ready-list and queue code follow the proven shapes and live in `BANK_0`. The preemption increment times them against a two-port flood. If that walk is what sets `OVRN`, the walk gets shorter and the shape stays. Mini-FAT and the BDOS disk half stay in `BANK_0` with that code. Existing assembly libraries stay assembly.

| Layer | What it follows | Where it lives |
| --- | --- | --- |
| Register save, yield, tick return | Z180 FreeRTOS `portmacro.h` | common area, assembly |
| `BBR` and `I`, map kernel, map task | that image, plus the FUZIX map order | common area, assembly |
| Kernel-mode interrupt entry | L4 one-kernel-stack rule, seL4 `acdf0be` | common area, assembly |
| Ready lists, block, wake | `tasks.c`, `list.c` | `BANK_0` |
| Request queue | `queue.c` | `BANK_0` |
| ASCI top half, `/RTS0` | existing Z180 assembly | `z88dk` `device/asci/z180/` |
| SD sector move | existing Z180 assembly | `device/csio/z180/csio_sd_*.asm` |
| SD protocol | existing C, after the rescale | `z88dk-libraries/diskio_sd` |
| First filesystem | existing Z80 assembly | `CPM-IDE/common/fatfs.asm` |
| Later filesystem | existing C | `z88dk-libraries/ff` R0.16 |
| CP/M 2.2 calls | existing Z80 assembly | `CPM-IDE/common/cpm22bdos.asm` |
| 8085 BDOS, FreeRTOS timers and heap | not in this image | stay in their own trees |

### Personality

`cpm22bdos.asm` is the application interface. `docs/bdos.md` is the contract: function numbers, the `A = L` / `B = H` return, version `HL = 0022h`, directory codes 0–3, and `FFh` for the failures a 2.2 program already tests. Functions above 40 return 0. The 8085 twin, `cpm22bdos_85.asm`, is the same contract for a different CPU and is not linked here.

The file is already split the way a syscall personality should be split. Console, line editor, IOBYTE, version, drive, DMA, and user run in the resident stub, next to the caller’s memory. Disk functions latch the FCB (36 bytes), the line, or the register argument, then call out of the stub. On the RC2014 that call pages ROM in beside mini-FAT. Here that call is the nucleus syscall. The first callee is mini-FAT in the disk thread. A FatFs callee is the later port, and it still returns the values in `docs/bdos.md`.

The stub’s mutable state is absolute. From `bdos_fcb` through `open_drv` the block is 611 bytes:

| Symbol | Bytes |
| --- | --- |
| `bdos_fcb` | 36 |
| `bdos_rec` | 128 |
| `bdos_line` | 258 |
| `bdos_usrstack` through `charbuf` | 16 |
| stack up to `bdos_stack` | 160 |
| `open_ok`, `open_name`, `open_drv` | 13 |

The review’s “about 450 bytes” is that block without the 160-byte stack: the three buffers, the 16 scalar bytes, and the 13-byte open cache are 451 bytes. The per-bank copy includes the stack, because it sits in the middle of the symbols. `bdos_dpb` is initialised data, one geometry, and stays one copy. The stub code size is taken from the link map when the console personality is built.

Sharing one code image across banks needs every one of those loads turned into an indirect reference through a pointer in Common Area 1. Copying the stub and the 611-byte block into each bank is the smaller step, and it is the step the first two consoles use. The indirect form waits until that copy has run two tasks.

A disk call copies the latch into a nucleus request while the user bank is mapped. The disk thread never holds a pointer into the TPA.

The drive a program sees is the one CPM-IDE already describes. One volume. The disk parameter block is the legal 8 MB 2.2 block, not the geometry of the card. User numbers other than 0 behave as an empty disk. That policy is already written. v1 does not scan letters A: through P:. `disk_letters` records cluster 2 and cluster 6, and refuses the volume unless those clusters open as the host fixture (`H` then `O`, HELLO and ONLYB). A mismatch stops with `L`. A later increment can discover the letter directories.

`_cpm_disks` is 16 in every CPM-IDE BIOS (`z80-pata-sio`, `z80-cf-sio`, `z80-cf-acia`, `z80-cf-uart`, and the 8085 twins), commented `A: through P:`. `Projects/yaz180/cpm22/cpm22bios.asm` sets `_cpm_disks` to 4, with the comment `DO NOT CHANGE`, and that file is the older single-machine BIOS. The application interface is the 16-letter CPM-IDE model.

The extent field is closed. `cpm22bdos.asm` stores `EXM` 0, `BSH` 4, `BLM` 15, `DSM` 4095, with the comment that this is the 2 KB / 8 MB disk. `docs/bdos.md` states `EXM` 0 and 128 records in one extent. `docs/CPM-IDE-MSX.md` checks that against the Alteration Guide, Chapter 6 Table 6-9: there is no legal `EXM` for 1 KB blocks once `DSM` exceeds 255, and the legal block size for `EXM` 0 on a disk larger than 256 KB is 2 KB. For 2048-byte blocks the same table gives `EXM` 1 when `DSM` is below 256 and `EXM` 0 when `DSM` is 256 or more. `EXM` 0 with `DSM` 4095 and 2 KB blocks is the rulebook value. The YAZ180 BIOS stores `EXM` 1 with `BSH` 5 and `BLM` 31, which is its 4 KB disk, and it is a different disk.

BIOS `READ` and `WRITE` in CPM-IDE return an error on purpose. Programs go through BDOS. A jump table still has to exist, because programs find the BIOS from `0001h` and call `CONST`, `CONIN`, `CONOUT`, `LIST`, and warm boot directly. Those entries are thin jumps into the nucleus. Sector entries that a program insists on calling can be added later as the same disk request. They are not a second path around the disk server.

### Disk service

One disk server in `BANK_0` owns the filesystem. Two CP/M tasks enqueue requests. They do not enter the filesystem.

The first filesystem is mini-FAT. It is the code the BDOS disk half already calls (`dir_sdi`, `dir_next`, `fat_move_window`, `create_chain`, `fatwin`, and the rest). On the host, the sector backing is the RAM disk in `sh test/bdos/run_disk.sh` and `sh test/cli/a.sh`. On the SC131, the sector backing becomes `disk_read` / `disk_write` through `diskio_sd.c` and `asm_sd_*`. On the YAZ180, the sector backing is the PPIDE `diskio`. The BDOS does not select the backend. The board file does.

`FF_FS_REENTRANT` stays 0 in the FatFs tree, and `ffsystem.c` keeps its FreeRTOS mutex hook compiled out, because that tree is the later port. When the port happens, the queue in front of the server is still the lock. FatFs does not grow CP/M extent logic. The BDOS shim is what changes, and `docs/bdos.md` stays the acceptance test. Mini-FAT remains the oracle for that port. It is linked in the first disk server. It is unlinked only when the port matches it.

`diskio_sd.c` is compiled only for `__SCZ180` and moves sectors with `sd_read_block` / `sd_write_block`, which are `asm_sd_read_block` and `asm_sd_write_block` in `device/csio/z180/`. Those routines poll CSI/O with `tstio` and bit-reverse through `l_mirror`. They do not clear the interrupt flag. The disk thread leaves interrupts enabled, so an ASCI interrupt lands between SD bytes. CSI/O is a higher hardware priority than ASCI, so an interrupt-driven SD service would have to be shorter than the serial budget. The polled driver, called only from the disk thread, is the right reuse. Cycle-steal DMA is a later measurement, not a rewrite of this file.

The timeouts in `diskio_sd.c` count 20 ms HBIOS ticks. `disk_initialize` does `endTime += 200` and comments “4 seconds; 4000ms/20ms ticks”. The ACMD41 and CMD1 paths do `endTime += 50` and comment “1 second; 1000ms/20ms ticks”. The nucleus tick is 256 Hz, which is 3.90625 ms. The same counters would fire at about 781 ms and 195 ms. The rescale, in the same file and only when this backend is attached, is `+1024` for 4 seconds and `+256` for 1 second. `wait_ready()` at the card-ready loop is `while (true)` with no deadline. A pulled card hangs the disk thread. That loop gains a deadline, and the deadline returns a defined card-removed error. The timer source changes from `hbios(BF_SYSGET_TIMER)` to the PRT tick the nucleus already keeps. The command set, the card-type bits, and the calls to `asm_sd_*` stay. A host test advances a fake tick and checks that 1024 ticks is the 4-second path. The card-pull itself is silicon. A move to 1024 Hz changes these constants again (4096 and 1024), which is why that tick rate is its own later increment.

### What each existing piece does in the whole

| Piece | Role in the whole | Adjustment |
| --- | --- | --- |
| `cpm22bdos.asm` | CP/M 2.2 entry, returns, and the console rules | Per-bank copy of the stub and the 611-byte block. Disk half calls the nucleus. |
| `docs/bdos.md` | Acceptance test for every function 0–37 | Unchanged. |
| `common/fatfs.asm` | First filesystem, and the host oracle | Linked in the disk server. Sector calls go to the board backend. |
| `ff.c` | Later FAT port | One thread calls it, after mini-FAT has passed. |
| `diskio_sd.c` | SD protocol and `disk_*` for the SC131 | PRT tick, rescaled counts, bounded `wait_ready`. |
| `csio_sd_*.asm` | 512-byte CSI/O moves | Unchanged. Called only from the disk thread. |
| YAZ180 `diskio` | The other `disk_*` | Unchanged. Board file selects it. |
| ASCI `asm_asci*_interrupt` | Serial top half | Unchanged body. Sets `asci0_rx_wake` or `asci1_rx_wake` in Common Area 1. |
| Z180 FreeRTOS port | Register switch, and the proven list and queue shapes | Switch image copied into the common area, with `BBR` and `I`. List and queue shapes live in `BANK_0`. Timers, heap, and the HBIOS gate stay out. |
| YAZ180 `cpm22bios.asm` | A working single-user BIOS and a burst-DMA warm boot | Reference for the ASCI console and a warning about burst DMA. Not the BDOS. `_cpm_disks` is 4 there. |
| `cpm22bdos_85.asm`, `fatfs_85.asm` | RC2014 8085 ROM | Out of this image. |

## Issues and design thoughts from the review

The review’s verdict is that the plan is sound. The corrections are paper and proof. They are listed in the review’s order. The disposition is what this document now says.

1. **SD timeout units, and an unbounded wait.** Adopted. `+200` and `+50` assume a 20 ms tick. At 256 Hz the 4-second wait is 1024 ticks and the 1-second wait is 256. `wait_ready` gains a deadline and a card-removed error. Detail under Disk service.
2. **No watchdog is named.** Adopted. The Z180 has no on-chip watchdog. A stuck machine also stops the timer a software watchdog would need. Until a supervisor chip is confirmed on the bench, a stuck machine needs the reset button. The earlier “watchdog covers a stuck `DI`” lines are withdrawn.
3. **The numbered bank map was missing.** Adopted for the SC131, in full, under Memory. The YAZ180 run-time `BBR` list is not invented. Boot state is recorded from `yabios/crt_preamble.asm`. The run-time numbers are written from the GAL decode when that board is the target.
4. **The shared BDOS was asserted.** Adopted. The smaller step is a per-bank copy. The 611-byte block is drawn above. The 60KB user-bank map is drawn under Memory, with the two addresses that must wait for the link map.
5. **Interrupt-table invariant and the lost wakeup.** Adopted. `I` is `0xFF` and `IL` is `0xE0`, so the table sits at `0xFFE0`. Increment 1 reads both back. The wake flags are `asci0_rx_wake` and `asci1_rx_wake`. The block path rechecks the flag after it has marked the task blocked, so a byte that arrives in that window is consumed.
6. **`RET` versus `RETI`.** Adopted, and the earlier rule is withdrawn. Zilog’s Z180 Questions & Answers says that with no Z80 peripheral on the daisy chain, either instruction ends an on-chip service. The existing `ei; ret` serial and APU endings stay. Either ending works. The framed “chain stuck” check is deleted.
7. **Stock startup contradicts the memory model.** Adopted. This is the highest-value catch. `+scz180` `crt_preamble.asm` writes `CBAR = $E0` (common from `$E000`, an 8KB common area and a 56KB bank), `CBR = $F0`, `BBR = $00`. The comment in that file calls this the monitor map and describes the application map, common from `$F000`, as later. Burning that block makes every bank number in this plan wrong. The kernel links a custom block. `z88dk-ticks` even special-cases the stock pair: `memory_z180_seal_common1` copies the loaded 64KB to physical `0xF0000` because `CBAR $E0` / `CBR $F0` places common at physical `0xFE000`.
8. **Nested interrupts have an entry path.** Adopted. This is the highest correctness risk. The design enables interrupts before the decision, so a serial interrupt can land on the kernel stack. The switch assumes it interrupted a task. Saving that SP into the TCB would replace the task stack with the kernel stack. The kernel-mode entry is required, and so is a test that fires the interrupt inside the decision. “Nesting is out of scope” is withdrawn. The L4 note recorded beside it: one kernel stack means kernel code is not preempted as a task. The seL4 note beside it: do not touch the current thread if this entry is no longer a task.
9. **Nothing copies the system bank from flash into RAM.** Adopted. Increment 1 can run from flash. The scheduler needs `BANK_0` in RAM. Flash and that RAM are 512KB apart on the SC131, so one 60KB window cannot see both. The copy uses DMA physical addresses or a bounce buffer in Common Area 1, with a checksum. It is its own increment, before any scheduler work.
10. **The disk-half swap is a rewrite.** Adopted. Mini-FAT is the first disk server. FatFs waits.
11. **36.864 MHz is above the catalogue rating.** Adopted as a gate, not as a change to the target. The design target stays the doubled clock and one memory wait. Increment 0 reads the CPU marking. A 20 MHz-rated part does not get the doubler. v1 has no doubler-off image, so that part is unsupported and stays on RomWBW. A 70 ns flash that mis-fetches keeps the doubler and takes two memory waits.
12. **Drive count.** Adopted by citing both files. The interface is 16. The YAZ180 single-user BIOS is 4.
13. **Serial control-line wording.** Confirmed, no change. `CNTLA0` bit 4 at 0 drives `/RTS0` low. At 1 it drives the pin high.
14. **Extent field.** Closed from the sources under Personality. `EXM` 0, `DSM` 4095, 2 KB blocks.

Design thoughts kept beside those findings, so a later session can pick them up without a new review:

- Direct dispatch of a waiting disk server, skipping the ready-list walk, is the L4 short-call and the seL4 fast path. It is an optimisation after the queue path is measured. It applies when the server is waiting, the request fits in the queue slot, and no higher band is ready.
- The hidden top 4KB of SC131 banks 0–6 (physical `base + 0xF000`) is not in the logical map while `CBAR` stays `0xF0`. DMA can address it. The CPU cannot, without a `BBR` aimed at it. The bounce buffer stays in Common Area 1, which the CPU can see.
- The bank loader may use burst DMA only while no console is in service. Once ASCI is live, the copy is cycle-steal or a bounce with interrupts enabled. The same DMA-mode change covers the YAZ180 warm-boot copy, and it belongs to the console-personality increment.
- Restarting the scheduler from scratch after a nested interrupt is the alternative if the kernel-mode entry proves too thin. It is not a second scheduler. The adopted path is push, serve, return.

## What is already built

These facts come from `Projects/yaz180` (clone of `feilipu/yaz180`, `17bcb97`), from the Z180 FreeRTOS port under `Container/ubuntu-data/z88dk-libraries/freertos`, from `Container/ubuntu-data/CPM-IDE`, and from `z88dk` `libsrc/target/scz180` and `src/ticks`.

YABIOS Phase 4 is half done. FreeRTOS runs inside one bank. The open item is “integrate FreeRTOS with YABIOS”. Phase 5 far-calls are done. Scheduling across banks is not.

The common area is already packed, and the pack is the budget for the nucleus:

- `0xF000` upward: aligned buffers. ASCI0 receive is 256 bytes, ASCI0 transmit 128, ASCI1 the same shape, plus the Am9511A command and pointer buffers (`__APU_CMD_SIZE` and `__APU_PTR_SIZE` are `0x100` in the z88dk YAZ180 config). Implementation notes reserve `0x0500` bytes of aligned buffers and start unaligned data at `0xF500`. Those ring sizes stay. ASCI0 already throttles the sender with `/RTS`: `CNTLA0` bit 4 at 0 drives the pin low, and at 1 drives it high (UM0050). The receive ISR sets the bit at `__ASCI0_RX_FULLISH` (`0xF0`) and `asm_asci0_getc` clears it at `__ASCI0_RX_EMPTYISH` (`0x08`). If a later count shows Common Area 1 short of bytes, the ASCI0 receive ring is the buffer to shrink, to a smaller power of two the driver already accepts (8, 16, 32, 64, 128). The transmit ring is this machine’s own output queue and moves only if the receive shrink is not enough. ASCI1 has no `/RTS` pin, so its rings stay at 256 and 128.
- Driver code follows those buffers.
- The IM2 vector table is at `0xFFE0` so it never moves. Z180 internal vectors occupy `0xFFE0` through `0xFFF1`. With `I = 0xFF` and `IL = 0xE0`, PRT0 is `0xFFE4` and PRT1 is `0xFFE6`.
- The system stack starts at `0xFFDE` and grows down. A canary at the end of common code is checked once per second from the system tick. Error `0x40` means the stack met the code.
- Two wake bytes, `asci0_rx_wake` and `asci1_rx_wake`, and one `in_kernel` byte, join this area. They are the whole of the new common-area state the ISR and the decision share.

Page zero is a template (`rodata_page0`, `0x003B` bytes in the notes) copied into each bank at init and again when a bank is reloaded. RST slots are assigned. RST `0x28` is reserved for the user. RST `0x30` is reserved for FUZIX. TRAP is enabled so RST 0 can tell a warm boot from an illegal opcode.

CP/M 2.2 is running on the YAZ180. ASCI0 is the CRT and ASCI1 is the TTY. Warm boot copies CCP and BDOS with DMA channel 0 in **burst** mode. `cpm22bios.asm` states that the CPU stops until that DMA finishes. Drives in that BIOS are four host files on FatFs (`_cpm_disks = 4`). That drive count is not the CPM-IDE interface.

The Z180 FreeRTOS context macros already push both register files, IX, IY, and the interrupt flag (`ld a,i` / `jp po`). They store SP at the first word of `pxCurrentTCB`. They do not store `BBR`, and they do not store `I`. `pxCurrentTCB` is a BSS symbol. The `port.c` comment places that BSS above `0x8000` so a RomWBW HBIOS application can see it. In this nucleus the symbol is in Common Area 1, because a user bank cannot see a `BANK_0` BSS after `out0 (BBR),a`.

On the YAZ180 board file the tick always calls `xTaskIncrementTick` and `vTaskSwitchContext`. The ISR stays at its link address (`configISR_ORG` is `ASMPC`). The vector is `0xFFE6`, which is PRT1 in the table at `0xFFE0`.

On the SCZ180 board file the same two calls are gated. `configINCREMENT_TICK` and `configSWITCH_CONTEXT` read `BBR`, xor `0xF0`, and skip the C call unless that is the user TPA. They also skip the call when `SP + 0x0100` carries, which is `SP` in `0xFF00`–`0xFFFF`. The timer body is copied with `ldir` to `0xFB00` (`configISR_ORG`), inside Common Area 1 when `CBAR` is `0xF0`, and the vector is planted at `0xFF06` (PRT1 in an `IL = 0x00` table). The tick ISR still runs from common memory. The C scheduler runs only while the one HBIOS user bank is mapped and the stack is the task stack. That is the complete theory for hosting this port under HBIOS: disk I/O switches `BBR` out from under the task, and the scheduler must not touch TCBs or stacks that are not mapped.

The SC131 build of that hosted port is somewhat unstable through the disk interface. The demo that takes that path is `demo/hbios_torture`, linked with `-llib/hbios/diskio_hbios`, calling `disk_read` and `disk_write` from a task while another task runs. The nucleus keeps the theory: map the kernel bank, decide, map the next task. The disk server calls the sector backend. The HBIOS gate, the copy to `0xFB00`, the vector at `0xFF06`, and `diskio_hbios` stay in the library that hosts a single TPA.

YABIOS design rules that the kernel has to keep, and the one rule CP/M breaks, are in `yabios/readme.md`:

1. Only an ISR should clear the global interrupt flag. CP/M 2.2 and the Digital Research BDOS do not obey this. The kernel has to stay correct when a COM file executes `DI`.
2. Each hardware resource has its own mutex.
3. The alternate register set is reserved for bank switching and for library code. ISRs are not supposed to use the alternate set as scratch. Saving that set to the task stack is still required, and the FreeRTOS macro already does it.
4. An application uses its own stack at the top of its bank. The common stack is the interrupt stack.
5. CP/M BIOS data stays in the bank, under the common area, so non-CP/M banks do not pay for disk allocation vectors.

`implementation_notes.md` already lists “scheduling code, when we get that far” as common-area code. That is the hole this plan fills.

Host proofs that already exist, and that the increments below call again rather than replace:

- `z88dk-ticks -mz180` emulates the Z180, including `in0` / `out0`, and keeps a 1MB memory image. `memory_z180_seal_common1` runs for that CPU. It does not model ASCI, CSI/O, a 70 ns flash, or a power cycle.
- `sh test/bdos/run_disk.sh` builds the Z80 disk image (65299 bytes) and prints `BDOS_DISK_OK` at 56868928 ticks. The 8085 line is out of this image.
- `sh test/cli/a.sh` links `common/cpm22ccp.asm`, `common/cpm22bdos.asm`, and mini-FAT. `cli_go` copies the CCP to `$E9E0` and the stub to `$F200`, then jumps with C = 0. Drive A: is cluster 2 of a 21-sector RAM disk. `DIR` listed `A: HELLO    TXT` at 670888 ticks. `TYPE HELLO.TXT` returned to `A>` at 867092 ticks.
- `sh test/fatfs/run.sh` prints `MINIFAT_OK`.
- RunCPM runs a COM file from a letter directory on the host. It is a CP/M behaviour oracle. It is not this BDOS, and it is not the Z180 nucleus. A RunCPM tree keeps user areas as folders such as `A/0`. This BDOS does not.

`$F200` in the CLI harness is inside Common Area 1 on this kernel. Those two copy addresses are the CPM-IDE RAM layout. They are not the user-bank map below.

## Hardware limits that bound the design

### Z180 MMU

The programmer sees 64KB. The chip emits a 20-bit physical address. There is no page table, no page fault, and no user mode.

`CBAR` splits the 64KB into at most three slices, on 4KB boundaries:

| Slice | Logical range | Physical base |
| --- | --- | --- |
| Common Area 0 | `0x0000` up to the bank start | Always physical `0x00000` |
| Bank Area | Bank start up to the Common Area 1 start | `BBR << 12`, added to the logical address |
| Common Area 1 | Common start through `0xFFFF` | `CBR << 12`, added to the logical address |

Reset state is `CBAR = 0xF0`, `BBR = 0`, `CBR = 0`. That is a 60KB bank at physical 0 and a 4KB common area at physical `0x0F000`. The kernel sets `CBAR` to `0xF0` in its own startup and never writes `CBAR` again. The instruction after an `out0 (CBAR),a` is fetched under the new map. Getting that wrong resets the machine. `BBR` is the only register a task switch writes.

Common Area 0 cannot be the kernel on either board. On the SC131, physical 0 is flash. On the YAZ180, physical 0 is the flash boot half of `BANK_0`. Writable shared state has to sit in Common Area 1, in RAM, via `CBR`.

A bank is one linear window. The MMU cannot scatter a program across free 4KB pages. A task is a contiguous physical run. Swapping a task out means copying the whole window to the SD card or the IDE disk. Version 1 does not swap. A spawn that does not fit fails, and the failure is a defined refusal.

DMA does not consult the MMU. DMA source and destination are 20-bit physical addresses. That is why a warm boot can copy a snapshot into another bank. It is also why a logical pointer must be converted before it is handed to the DMA, and why a completion ISR must not assume which bank is currently mapped. `z88dk-ticks` does not model the Z180 DMA engine. A bounce-buffer checksum is the host proof of the loader. The DMA copy is silicon.

The Z180 has no memory protection. Any program can `out` a new `BBR` and can write the common area, because the common area is mapped into every logical space. Isolation is a convention plus a private copy of the program. One bad store in a COM file can stop the machine. Recovery is the reset button, until a supervisor chip is identified on the bench.

### SC131 bank map

Physical address = `(register << 12) + logical`, masked to 20 bits. RAM is `0x80000`–`0xFFFFF`. Common Area 1 is the top 4KB of that RAM.

`CBR = 0xF0` places logical `0xF000` at physical `0xFF000`. The bank window is logical `0x0000`–`0xEFFF`. `BBR` strides by `0x10` (64KB).

| Bank | Role | `BBR` | Physical of logical 0 | Bank window physical |
| --- | --- | --- | --- | --- |
| 0 | system | `0x80` | `0x80000` | `0x80000`–`0x8EFFF` |
| 1 | CP/M | `0x90` | `0x90000` | `0x90000`–`0x9EFFF` |
| 2 | CP/M | `0xA0` | `0xA0000` | `0xA0000`–`0xAEFFF` |
| 3 | CP/M | `0xB0` | `0xB0000` | `0xB0000`–`0xBEFFF` |
| 4 | CP/M | `0xC0` | `0xC0000` | `0xC0000`–`0xCEFFF` |
| 5 | CP/M | `0xD0` | `0xD0000` | `0xD0000`–`0xDEFFF` |
| 6 | CP/M | `0xE0` | `0xE0000` | `0xE0000`–`0xEEFFF` |
| 7 | CP/M | `0xF0` | `0xF0000` | `0xF0000`–`0xFEFFF` |

Common Area 1 is physical `0xFF000`–`0xFFFFF` in every row. Bank 7’s window ends at `0xFEFFF`, so it abuts the common area and does not overlap it. Eight strides fill `0x80000`–`0xFFFFF`. Banks 0–6 each leave physical `base + 0xF000` for 4KB outside the logical map. **Seven CP/M banks, about 60KB logical each, before the CCP and the per-bank stub take their share of that 60KB.**

The stock preamble’s `CBR = $F0` with `CBAR = $E0` places common at physical `$FE000`. That comment in `crt_preamble.asm` (“Common 1 Base Physical `$FE000`”) is the monitor map. The kernel values are the table above.

### User-bank logical map

One drawing, for every CP/M bank. Addresses inside the TPA wait for the link map. The regions do not.

| Logical | Use |
| --- | --- |
| `0x0000`–`0x00FF` | Page zero. `jp` at `0x0000` and at `0x0066` into the common handlers. IOBYTE at `0x0003`, BDOS jump at `0x0005`, BIOS word at `0x0001`, default FCB at `0x005C`, default DMA at `0x0080`. |
| `0x0100` up to the TPA top | The COM file. The test program sets SP to the top of this region, below the CCP. |
| Below the stub | The CCP, reloaded on warm boot. |
| Top of the 60KB window | Per-bank copy of the BDOS stub and the 611-byte block (`bdos_fcb` through `open_drv`). |
| `0xF000`–`0xFFFF` | Common Area 1. One physical copy. Not part of the bank. |

The console-personality increment fills the two open addresses from the link map before two tasks run. A spawn that would overlap the stub fails with the defined refusal.

### YAZ180 map, as far as the sources go

`yabios/crt_preamble.asm` at boot writes `CMR_X2`, `CCR_XTAL_X2`, `DCNTL = DCNTL_MWI0|DCNTL_IWI0` (one memory wait and two I/O waits), `CBAR = $F0`, `CBR = 0`, `BBR = 0`. Common Area 1 is then physical `0x0F000`–`0x0FFFF`, which is SRAM. The bank window is physical `0x00000`–`0x0EFFF`. A DMA copy then moves the common-area initialised data. The kernel’s I/O-wait target is three waits (`DCNTL_IWI1`), so this preamble is the boot record, not the run block.

`yabios/readme.md` describes the run layout. `BANK_0` holds YABIOS and the heap. `BANK_1` through `BANK_12` are 64KB application spaces (the same file also says `BANK_1` through `BANK14` in one sentence). The upper 4KB of each application space is masked by Common Area 1. Far addresses treat the high byte of a 20-bit address as a twos-complement bank-relative value, and they assume the low nibble of `BBR` is 0. User `_load_hex` / `_load_bin` must not select `BANK_0` or the flash banks.

The GAL decode in the existing notes puts flash at physical `0xF0000`–`0xFFFFF`. `CBR = 0xF0` would aim Common Area 1 at that flash. The SC131 `CBR` is not copied onto this board. Contiguous SRAM is `0x0C000`–`0xEFFFF` (912KB). The numeric run-time `BBR` and `CBR` for the YAZ180 are written from that decode when the board file’s YAZ180 column is filled. They are not guessed here.

### Interrupts

Fixed priority, highest maskable first: INT0, INT1, INT2, PRT0, PRT1, DMA0, DMA1, CSI/O, ASCI0, ASCI1. TRAP and NMI sit above those and ignore `DI`.

ASCI0 and ASCI1 are the lowest sources in the chip. A long INT0, PRT0, PRT1, or DMA service holds off serial until it returns or until it executes `EI`. The ASCI receive side is a one-byte holding register. At 115200 baud, 8N2, a character is about 95 µs. The byte has to be taken from `RDR` inside that window or `OVRN` sets.

Internal vectors are synthesized from `I` and `IL`, on a 32-byte alignment. The running table is the one at logical `0xFFE0`. The invariant is `I = 0xFF`, `IL = 0xE0`. Increment 1 reads both back after the custom startup. PRT0’s vector is `0xFFE4`. A task that executes `ld i,a`, or that writes the `IL` port, points the next interrupt into its own bank. The switch path restores `I` every time. `IL` is kernel-owned and is not saved per task. A task that writes `IL` is a fault, and the tick path rewrites `IL` before it returns to a task.

TRAP always enters at logical `0x0000`. NMI always enters at logical `0x0066`. Both addresses are in the bank, not in the common area. Every bank image therefore contains a jump at those addresses into common code. The handler reads the TRAP bit in `ITC` to separate an illegal opcode from a CP/M warm boot. A program that overwrites address 0 (DDT and SID do this) removes that jump. The backstop is the reset button.

Zilog’s Z180 Questions & Answers: if no Z80 peripheral uses the interrupt daisy chain, `RET` or `RETI` may end a service routine for an on-chip source. The two instructions are the same from the CPU’s point of view. Z80 peripherals watch the bus for the `RETI` opcode so they can repair the daisy chain. This board’s on-chip sources have no such peripheral. The existing `ei; ret` endings in the ASCI driver and in `am9511a_isr.asm` stay. A new ISR may use either ending. The nucleus tick uses `RETI`. That choice is consistency with the FreeRTOS ISR restore, not a requirement of the chain.

There is no separate interrupt stack register. Two entries share the common-area code.

- Task entry. The prologue saves the FreeRTOS register image on the task stack, holds SP in registers, maps `BANK_0`, loads the kernel stack, and sets `in_kernel`. This is the path the tick and a yield use. It is the only path that writes `pxCurrentTCB` or `BBR`.
- Kernel-mode entry. Taken when `in_kernel` is already set. Push the registers this source needs on the kernel stack, serve the device, pop, and return. Do not read or write a TCB. Do not write `BBR`. Do not treat SP as a task stack. The ASCI service on this path stores the byte and sets `asci0_rx_wake` or `asci1_rx_wake`.

The nucleus tick clears PRT0, loads the kernel stack, sets `in_kernel`, and only then enables interrupts. The ready-list decision in `BANK_0` runs with interrupts on. The return clears `in_kernel` and is `RETI`. `docs/architecture/ei-landing.md` is the landing rule, and the interrupt-entry image is the strike inside that decision. The FreeRTOS `timer_isr` does the opposite with the C calls: it leaves them between the flag clear and `ei`. That is why the nucleus does not take that body.

The lost-wakeup protocol sits on the same flag. The block path sees an empty ring, marks the task blocked, and then reads the wake flag again before the switch. If the ISR ran in that window, the flag is set and the task stays ready. The kernel-mode entry is what makes that window safe: the ISR can set the flag without replacing the task SP. Increment 4 runs this a thousand times.

### PRT tick

The PRT counts `PHI/20`. Both boards use an 18.432 MHz crystal. The design target is PHI at 36.864 MHz by the same pair of writes: `CMR_X2` and `CCR_XTAL_X2`, with one memory wait and three I/O waits. The `+scz180` preamble already writes the doubler and those waits, and then writes the wrong `CBAR`. The custom block keeps the clock writes and replaces the `CBAR` write. The doubler is applied only when increment 0 says the fitted CPU may run there.

| CPU clock | How the board gets it | PRT input | Reload for 256 Hz | Reload for 1024 Hz |
| --- | --- | --- | --- | --- |
| 36.864 MHz | SC131 and YAZ180, crystal ×2, after the marking gate | 1.8432 MHz | 7199 | 1799 |

256 Hz and 1024 Hz are exact at this PHI. The kernel starts at 256 Hz. The reload is 7199 on both boards. 1024 Hz is a later increment. The reload becomes 1799, and every delay that counted 256 Hz ticks is rescaled, including the card timeouts (4 seconds becomes 4096 ticks, 1 second becomes 1024). It is not a one-line change.

`config_scz180.h` still defines `__CPU_CLOCK` as 18432000. The preamble and `asm_asci0_init.asm` assume 36864000 (`115200 = 36864000 / 10 / 2 / 16`). A PRT reload computed from the header value is 3599, and the tick runs at 512 Hz. The kernel's clock symbol is 36864000. The baud divisor in that init matches this clock. The frame this tree programs is 8N2, not the shipped 8N1.

The nucleus tick is PRT0, reload 7199, vector `0xFFE4` in the table at `0xFFE0`. PRT0 outranks PRT1. The FreeRTOS port ticks from PRT1 (`0xFFE6` on the YAZ180, `0xFF06` under HBIOS) so it can sit beside a monitor that already owns PRT0. This image owns the machine, so it uses the one higher timer. The port’s reload formula `__CPU_CLOCK/256/20-1` is the same arithmetic, and it is wrong if `__CPU_CLOCK` is the 18432000 header.

DRAM refresh stays off. Both boards use SRAM. The YAZ180 CRT already writes `RCR` to disable it. A refresh cycle during an ASCI storm is latency for no benefit.

`HALT` is the idle instruction. `SLP` stops the internal clock. Both boards can set the clock doubler, and 36.864 MHz is above the 33 MHz catalogue rating. The Z8S180 rule for `SLP` in that mode is to drop to divide-by-two before the sleep and to wait after wake before raising the clock again. Getting that wrong glitches PHI and the baud generators. The idle task executes `HALT` on either board. Clocks, PRT, and ASCI keep running, and any interrupt resumes the CPU.

### SC131

This is the prototype. The board is expendable, and the flash is a socketed DIL SST39SF040. A session image is pulled, programmed, and put back. A second device, or a file copy of the last good image, stays on the bench so a bad burn is a socket change. The stock image is RomWBW.

RomWBW on this board reports 18.432 MHz, 0 memory waits, and 2 I/O waits. That is the stock firmware, not the kernel clock. The kernel uses a custom block:

- `CMR_X2` and `CCR_XTAL_X2`, so PHI is 36.864 MHz from the 18.432 MHz crystal, when the part marking allows it.
- `DCNTL` = one memory wait and three I/O waits. Two memory waits if the first image mis-fetches.
- `CBAR = 0xF0`, `CBR = 0xF0`, `BBR = 0x80` once the system bank is the one in the table. `BBR` changes after that only in the two switch sequences.
- `ICR` = `0xC0`. Internal I/O is `0xC0`–`0xFF`. `in0` / `out0` still address the on-chip registers at their native numbers.

The usual DIL part is 70 ns. The YAZ180 was laid out around 55 ns flash. The first burned image is a banner on ASCI0 and a blink on the LED at `0x0E`, from the custom block. If that image mis-fetches, the next image keeps the doubler and uses two memory waits. It does not drop back to 18.432 MHz unless the CPU marking is a 20 MHz part, in which case the doubler stays off.

- 512KB flash at physical `0x00000`–`0x7FFFF`. 512KB SRAM at `0x80000`–`0xFFFFF`. No expansion bus, so this RAM is the ceiling.
- A classic COM file uses `in` / `out`, so on this board a port poke at `0x38` does not hit `CBAR`. The kernel still uses `in0` / `out0`.
- Two ASCI ports, 115200 8N2 on FTDI-style connectors. ASCI0’s `/RTS` pin is the throttle for the receive ring. Increment 0 records whether the console connector wires it. The Z8S180 driver drains a 4-byte receive FIFO in the same ISR. ASCI1 has no RTS pin.
- SD card on the clocked serial port, chip select at port `0x0C`. Status LED at port `0x0E`, active low, bit 2. That LED is the latency probe.
- No INT0 APU, no INT1/INT2 I2C controllers, no 82C55, no PPIDE. External interrupt pins are not brought out for general use.
- CSI/O top rate at 36.864 MHz is PHI/20 = 1.8432 MHz.

### YAZ180

Source: `Projects/yaz180/readme.md`, `yabios/readme.md`, `implementation_notes.md`, and the z88dk target config.

- Crystal 18.432 MHz. The CRT programs PHI = 36.864 MHz. Its `DCNTL` is one memory wait and two I/O waits. The kernel target is one memory wait and three I/O waits, in the custom block, subject to the same marking gate as the SC131.
- Run-mode decode, as documented for the current GAL:
  - `0x00000`–`0x0BFFF` flash, 48KB, the boot half of `BANK_0`
  - `0x0C000`–`0xDFFFF` SRAM, 848KB
  - `0xE0000`–`0xEFFFF` SRAM, 64KB
  - `0xF0000`–`0xFFFFF` flash, 64KB
  - Contiguous SRAM is `0x0C000`–`0xEFFFF`, 912KB
- Internal I/O base is `0x0000` (`ICR` left at 0). On-chip registers occupy ports `0x00`–`0x3F` in the ordinary I/O space. A COM file that scans low ports can rewrite `CBAR`, `BBR`, `IL`, and the ASCI control registers. This board is more exposed than the SC131. The kernel restores `I`, rewrites `IL`, and re-checks `BBR` on the way back to a task. It cannot stop a hostile `out (0x39),a`.
- External devices use 16-bit I/O, so a normal 8-bit CP/M `out` does not select them:
  - `0x2000` breakpoint / single-step
  - `0x4000` 82C55, which carries PPIDE
  - `0x8000` and `0xA000` PCA9665 I2C, 68-byte hardware buffers, INT2 and INT1
  - `0xC000` Am9511A, INT0
- ASCI1 is also the ESP-01S WiFi link. A console on ASCI1 and the ESP firmware fight over the same UART. The kernel assigns ASCI1 to one client at a time.
- Owners notes already record that interrupt-driven I2C across bank switches is unfinished, and that the APU needs a hard power cycle when its reset sequence is short. Those drivers stay in `BANK_0` and stay out of the first multitasking increments.

Documented application slots are `BANK_1` through `BANK_12`, with snapshots in the upper flash banks. That is **12 application banks** on the development machine. Two can own consoles.

## Software limits

### CP/M 2.2 is the mandatory client

A COM file is linked at `0x0100`. It finds BDOS through the jump at `0x0005` and the BIOS through the warm-boot vector at `0x0001`. It expects page zero to be writable: IOBYTE at `0x0003`, default FCB at `0x005C`, DMA at `0x0080`. It will move its stack to the top of the TPA and it will overwrite the CCP. Those behaviours fit a private image in a bank with a fixed `CBAR`. They do not fit a relocating loader. Page-relocatable MP/M PRL files are unnecessary while every bank has the same logical layout. The test program’s stack sits at the top of the TPA, below the CCP and below the per-bank stub, and below `0xF000`.

The disk half is not reentrant. It walks mini-FAT globals (`fatwin`, `dir_ptr`, the volume). The nucleus never enters that half on two tasks at once. The disk thread is the single owner. FatFs, when it is ported, has the same shape of global window (`fs->win`) with `FF_FS_REENTRANT` left at 0, and the same single owner.

Console status and console input have to wait in the nucleus. A `CONST` loop in a COM file has to yield, or it owns the CPU until the next tick. Programs that touch ASCI registers instead of BDOS are outside the contract. On the YAZ180 those registers sit at ports 0–9. On the SC131 they sit at `0xC0` and up.

CPM-IDE BIOS `READ` and `WRITE` return an error. The disk path is BDOS, then the disk thread. The jump table still provides warm boot and the character devices, because programs take those addresses from page zero.

DDT, SID, and any tool that rebuilds page zero or parks itself on top of the BIOS will remove the TRAP jump and the common-area entries. They are unsupported clients.

Undocumented Z80 IX/IY half-register opcodes and `SLL` trap on the Z180. The TRAP path kills that task and leaves the other banks running. A CP/M program built only from documented Z80 opcodes is the supported binary. z88dk output for `+yaz180` and `+cpm -mz180` meets that bar. Hand-written code that used the undocumented set does not.

The shipped system plants that page zero, including the BIOS jump table, and runs one COM on each console under the host proof. The proof calls the TRAP handler and the NMI handler. z88dk-ticks does not raise an illegal opcode and does not assert the NMI pin, so those two events stay on the board.

`DI` inside a COM file stops preemption and stops ASCI service for as long as the flag stays clear. The shared BDOS disk path does not use `DI`. It enqueues a request and blocks, with interrupts left on. A directory on one console then leaves the other console’s serial ISR running. A COM file that disables interrupts and spins is a stuck machine. The reset button is that case.

### FreeRTOS

The Z180 port is the measured task switch for this CPU, and `tasks.c` / `queue.c` are the measured shapes for ready lists and for a blocking queue. Version 11.1.0 is the copy in `z88dk-libraries/freertos`. The AVR tree at `Arduino_FreeRTOS_Library` (11.3.3) is a different port.

Use from the port:

- `portSAVE_CONTEXT` / `portRESTORE_CONTEXT`, including `ret` on the yield path and `reti` on the ISR path. Add `BBR` and `I`. Place the pointer `pxCurrentTCB` in Common Area 1. TCB bodies stay in `BANK_0`. FUZIX `Kernel/cpu-z180/z180.s` (`map_kernel`, `map_proc_always`) is the pattern for the two `out0 (BBR)` sequences around that image.
- Priority ready lists, time-slicing inside a priority, and a queue that can block a task and be woken from an ISR. Those algorithms are the ones to implement in `BANK_0`. They run after `EI`, not inside the tick prologue.
- The SC131 gate (`BBR xor 0xF0`, `SP` below `0xFF00`) as the statement of the bank rule. The nucleus maps `BANK_0` and then decides. It does not link the gate.

Leave in the port: the timer task, `configMAX_PRIORITIES` of 8, `heap_3.c`, stream buffers, event groups, the PRT1 tick beside a monitor, and `diskio_hbios`. An 80cc build has rejected a naked `timer_isr` split across more than one asm block. The nucleus tick is one assembly prologue on PRT0, then the `BANK_0` decision with interrupts on. The flood increment measures that against `OVRN`.

### FUZIX

FUZIX on the Z180 uses the same 60KB/4KB split (`out0 (MMU_CBAR), 0xF0` in `Kernel/cpu-z180/z180.s`). The common 4KB holds the vector table, the bank switch, and the process udata/stack. The rest of the kernel is a bank that is mapped when the process enters the kernel. That split is already the YABIOS split. FUZIX is the proof that a 4KB common area is enough for the switch and the interrupts, provided the filesystem and the syscall implementation live in a bank.

FUZIX is a Unix kernel. It swaps, it forks, and its clock is a timesharing tick. Those policies stay out of this nucleus. The pieces to copy as patterns, not as source, are: one function to map the kernel bank, one function to map a process bank, DMA and copy helpers that take physical addresses, and an interrupt table that is 32-byte aligned in common memory.

### MP/M

MP/M II is the system that has already run this client. It presents a CP/M interface at each console, keeps one resident OS, banks the rest, and treats a console and a memory bank as different resources. A machine can have more tasks than keyboards. The XIOS is the BIOS plus the bank switch and the timer. The tick may call the dispatcher and preempt. There is still no memory protection. That residency, that split of consoles from banks, and that single dispatcher are the client architecture here. The Programmer’s Guide and the System Implementor’s Guide are the documents. URLs are in the reference section.

`Projects/yaz180/mpm21` contains an original XIOS (`xmds-xios.asm`, `xres-xios.asm`), `mpm_xios`, and `mpmldr`. That is the optional later personality. It calls the same serial queues and the same disk server as the CP/M BDOS. It does not bring a second dispatcher.

MP/M record locking and the extra BDOS function numbers wait until two CP/M consoles are solid. CP/M 3 banked BDOS is a similar shape and waits with them. The mandatory interface is CP/M 2.2 functions 0–40 plus the BIOS jump table.

### What Mach, Linux, L4, and seL4 contribute

The useful Mach idea is a small nucleus and a server in another bank. On this CPU the message is the latched FCB and the 128-byte record. The disk thread is that server. It runs above CP/M tasks so a finished request wakes the waiter promptly. Mach ports and copied capabilities do not fit the 4KB common area.

The useful Linux idea is a short top half and a deferred bottom half. The ASCI top half is the existing assembly in common memory: read `RDR`, store into the ring, set `asci0_rx_wake` or `asci1_rx_wake`, and return. The bottom half, in the decision, wakes the task that is blocked in `CONIN`. There are no page tables and no ELF loader. The application interface is the CP/M jump at `0005h`.

The useful L4 idea is the short call that switches straight to a waiting server, and the rule that one kernel stack is not a place to preempt a task. The useful seL4 idea is the same call made precise: highest priority ready, round-robin inside a full timeslice, a server that runs on the caller’s request, and a fast path only when the message is small and nothing higher is ready. The preemption commit is the reminder that the kernel entry must know whether the current stack belongs to a task. The five-point essence under “A current microkernel” is the list this machine implements.

## Proposed nucleus

### Memory

`CBAR` stays `0xF0` for the life of the boot. The custom startup is the only writer.

Common Area 1 (`0xF000`–`0xFFFF`), one physical copy, mapped in every bank:

- IM2 vectors at `0xFFE0`. `I = 0xFF`, `IL = 0xE0`. The nucleus PRT0 vector is `0xFFE4`.
- ASCI rings at the current sizes (ASCI0 and ASCI1 receive 256, transmit 128). Shrink ASCI0 receive only if this 4KB comes up short, using `/RTS` as the throttle.
- `asci0_rx_wake`, `asci1_rx_wake`, and `in_kernel`.
- the switch: FreeRTOS register image, the two `out0 (BBR)` sequences, the kernel-mode entry, the PRT0 prologue
- `pxCurrentTCB`, the pointer. The TCB bodies stay in `BANK_0`
- the kernel stack, growing down from `0xFFDE`, with the existing canary

`BANK_0` on the SC131 is `BBR = 0x80`, mapped when the system is entered:

- ready lists and queues, in the `tasks.c` / `list.c` / `queue.c` shape, and the TCBs
- the BDOS disk half and mini-FAT
- the disk server, and later `diskio_sd.c` or the YAZ180 diskio
- later, FatFs, and the APU and I2C servers

Each user bank, SC131 `BBR` from the table:

- the page-zero template, including `jp` at `0x0000` and at `0x0066` into the common handlers
- TPA from `0x0100`, stack at the top of the TPA
- the CCP, reloaded on warm boot
- the per-bank stub and the 611-byte block
- the program does not see `0xF000`–`0xFFFF` as its own RAM

A console call runs the stub in that bank and then waits in the nucleus. A disk call copies the latch into a request in common memory, blocks the task, and the disk thread runs the disk half plus mini-FAT in `BANK_0`. The result is copied back after the user bank is mapped again. The disk thread is the only code that calls mini-FAT, and later the only code that calls `f_*` or `disk_read`.

Kernel threads and CP/M tasks use the same switch. A kernel thread’s stack is in `BANK_0`. A CP/M task’s stack is in its bank. The first TCB word is SP, as the port stores it. `BBR` and `I` are the two words added beside it. The interrupt flag travels in the register image on that stack.

### Scheduling

Priorities, low number meaning low urgency. Four bands cover this machine. MP/M needed a user level and a way for the disk and the clock to get ahead of a running program. FreeRTOS’s eight levels and its timer task are more mechanism than this hardware has work for. seL4’s 256 levels and its budgets are the same kind of surplus here.

| Priority | Work |
| --- | --- |
| 0 | Idle. `HALT`. |
| 1 | CP/M and other user banks. Round-robin on the 256 Hz tick. |
| 2 | Disk server. Runs because a client queued a request. |
| 3 | A device server that must preempt the disk. Unused in the first increments. |

A CP/M task that blocks in `CONIN` leaves the ready list. The wake flag, not the next tick, is what puts it back, once the decision or the block-path recheck sees it. A task that polls `CONST` yields, so the other console runs. A task that computes is sliced at 256 Hz. A task that is inside a disk call is blocked on the disk thread, not spinning with the card. Other banks run while a sector is in flight. Interrupts stay enabled in the SD poll loop, so ASCI service continues between bytes.

The decision runs with `in_kernel` set. A serial interrupt in the middle takes the kernel-mode entry and returns to the decision. The decision does not resume a half-updated list from inside that interrupt.

The switch saves both register files because BDOS, the BIOS, and sccz80 all use the alternate set. The YABIOS `shadowLock` protected library code against a voluntary bank switch. Preemption needs the full save instead. After the save, the alternate set is free for the switch code, and interrupts are off until the kernel stack is loaded and the PRT flag is clear. That satisfies the spirit of design rule 3 without pretending a COM file will take the lock.

### Serial

Both ASCI channels stay interrupt-driven, using the existing Z180 assembly. The rings stay at the sizes already built: receive 256, transmit 128, on each channel. ASCI0 flow control is `/RTS`, which that driver already drives from `CNTLA0` bit 4 at the full and empty marks. The ISR does not switch banks and does not call into `BANK_0`. It sets the wake byte for its channel. The peer is expected to stop when `/RTS` goes high. Increment 0 records whether the console connector actually wires that pin. ASCI1 has CTS as an input and has no RTS pin, so a flood on ASCI1 is absorbed by the 256-byte ring and the 4-byte FIFO. A full ASCI1 ring drops a counted character.

The warm-boot snapshot copy changes from burst DMA to cycle-steal before a second console is live. Burst mode stops the CPU for the whole CCP+BDOS copy, and the ASCI holding register overruns on the other port. Cycle-steal costs some copy speed and keeps the serial ISR running. That change lives in the console-personality increment, which is the first increment that has two reasons to touch DMA while a console exists.

### Disk

The disk thread in `BANK_0` is the only caller of mini-FAT, and later the only caller of FatFs. A BDOS read or write is a request that already holds the 128-byte record or the FCB. The thread calls the disk half. Two tasks writing one directory are ordered by that queue. CP/M 2.2 still has no record lock, so two writers of one file can interleave records. The operational rule is one writer per file until an MP/M lock layer exists. Different letters are different directories on the same volume and share the one card.

On the SC131 the transfer under the sector call is the existing polled CSI/O driver, chip select at port `0x0C`, after the timeout rescale. CSI/O top rate is PHI/20 (1.8432 MHz at 36.864 MHz), so a sector is a few milliseconds of byte waits. Interrupts stay on inside that wait. The YAZ180 uses its PPIDE `diskio` under the same server. Burst DMA is not used on this path.

### Other interrupts

On the YAZ180, INT0 (APU), INT1 and INT2 (PCA9665) stay on their current drivers until the two-console soak passes. When they join the nucleus, their top halves follow the ASCI rule: clear the device, record the event, and return inside the serial budget. The kernel-mode entry applies to them as well. The 68-byte PCA9665 buffer gives I2C more slack than the ASCI. The APU has no such buffer. An APU wait is a blocked task, not a poll loop inside INT0. The current APU ISR ends in `ret` and keeps that ending.

On the SC131 those pins are absent. The board file supplies an empty INT0/1/2.

### Board file

One structure, filled in per machine. The SC131 column is the numbered map. The YAZ180 `CBR` / `BBR` cells stay open until the GAL numbers are written.

| Item | YAZ180 | SC131 |
| --- | --- | --- |
| PHI target | 36.864 MHz, after the marking gate | 36.864 MHz, after the marking gate |
| Memory waits / I/O waits | 1 / 3 | 1 / 3 |
| `ICR` base | `0x00` | `0xC0` |
| `CBAR` / `CBR` | `0xF0` / from the GAL; boot today is `CBR = 0` | `0xF0` / `0xF0` |
| System `BBR` | from the GAL; boot today is `0` | `0x80` |
| Scheduler tick | PRT0, reload 7199, vector `0xFFE4` | PRT0, reload 7199, vector `0xFFE4` |
| Application banks | 12 | 7 (`BBR` `0x90` through `0xF0`) |
| First `disk` backend | YAZ180 PPIDE `diskio` behind mini-FAT | `diskio_sd.c` + `asm_sd_*` behind mini-FAT, select `0x0C` |
| Extra interrupts | INT0 APU, INT1/INT2 I2C | none |
| Heartbeat | existing console path | LED port `0x0E` bit 2 |
| Hostile low I/O | yes, on-chip registers at `0x00`–`0x3F` | much less, on-chip registers at `0xC0`–`0xFF` |

## Caveats that will show up as bugs

1. **Switch order.** Saving SP, writing `BBR`, then loading SP, with any `push` or `call` between the write and the load, resumes the new task on the old bank’s stack. The sequence uses registers only, in common memory.
2. **`CBAR` writes.** The custom startup sets `CBAR` to `0xF0` and leaves it. A later write changes the fetch address of the next instruction. The stock `+scz180` value `$E0` is an 8KB common area.
3. **Serial budget versus priority.** ASCI is the lowest internal source. The architectural holding register is one byte, and the Z8S180 adds a 4-byte receive FIFO. The scheduler tick is PRT0. It clears the timer, loads the kernel stack, sets `in_kernel`, and only then enables interrupts. The ready-list walk runs with interrupts on (`docs/architecture/ei-landing.md`). DMA, CSI/O, and INT0 have the same duty. The acceptance test is a flood on both ports, and it comes after a serial baseline that has no tick.
4. **Burst DMA.** The CP/M warm boot stops the CPU until DMA0 finishes. A second live console overruns during that copy. Cycle-steal lands in the console-personality increment.
5. **Kernel-mode entry.** An interrupt during the decision that stores SP into the current TCB replaces the task stack with the kernel stack. `in_kernel` selects the entry that does not store it. The test fires a serial interrupt inside the decision.
6. **Lost wakeup.** A byte that arrives after the task has decided the ring is empty, and before the decision looks, has to set `asci0_rx_wake` or `asci1_rx_wake`. The block path rechecks that flag before it switches away.
7. **`DI` in a COM file.** Preemption and serial service both stop. The BDOS disk path blocks on the disk thread instead of holding `DI`. A program that disables interrupts and never enables them needs the reset button.
8. **One filesystem owner.** Mini-FAT’s window is global. FatFs, later, has `FF_FS_REENTRANT` at 0 and a global `fs->win`. A second caller corrupts the volume. Native file access goes through the same disk thread.
9. **TRAP and NMI live in the bank.** The loader plants the jumps. A client that overwrites them is unprotected.
10. **`I` is not saved by the current FreeRTOS macro.** A task that writes `I` steals every later interrupt. Restore `I` in the switch. Rewrite `IL` to `0xE0` on the way back. Increment 1 reads both after boot.
11. **No protection.** On the YAZ180, ports `0x38`–`0x3A` are the MMU. A port scan in a COM file is enough to switch banks.
12. **Common-area budget.** The 4KB is already carrying serial buffers, APU buffers, vectors, drivers, and the system stack. Ready lists and the filesystem live in `BANK_0`. Only the switch, the ISR stubs, the two wake bytes, `in_kernel`, and `pxCurrentTCB` have to be in common memory. Growing Common Area 1 means a new `CBAR` and a shorter TPA. Avoid that. If the count is short, shrink the ASCI0 receive ring and rely on `/RTS`. Leave ASCI1 at 256/128. Do the shrink only after the count, not before.
13. **`diskio_sd.c` timeouts.** `+200` and `+50` are 20 ms ticks. On the 256 Hz PRT they become `+1024` and `+256`. `wait_ready` needs a deadline. The `asm_sd_*` calls stay.
14. **Stack canary.** It checks the common stack, once a second. Each CP/M stack also needs a check on the way out of the task, while that `BBR` is still mapped. The check runs before the `BBR` write.
15. **Stale `__CPU_CLOCK`.** The `+scz180` header says 18432000. The preamble has already switched PHI to 36864000. The PRT reload comes from 36864000, value 7199. The ASCI divisor in `asm_asci0_init.asm` is already for 36.864 MHz.
16. **Clock doubler, the marking, and `SLP`.** Idle is `HALT` on both boards. Read the CPU marking before the doubler is burned. A 20 MHz part stays at the crystal. 70 ns flash on the SC131 is slower than the 55 ns part the YAZ180 was laid out for. A bad first image gets two memory waits, and the doubler stays.
17. **ASCI1 has two clients.** The ESP-01S and a CP/M TTY cannot own the port together.
18. **Shared files.** The disk thread orders requests. It does not create MP/M record locks. Two writers of one file can interleave records. Two letters are two directories on one volume.
19. **Debuggers and undocumented opcodes.** DDT/SID and undocumented Z80 opcodes are unsupported. TRAP kills the one task when the planted jump is still intact.
20. **Tick calls C with interrupts off.** The port’s `timer_isr` does this on PRT1, and the built libraries contain that function. The nucleus tick does not. PRT0 is cleared, `EI` runs, and the ready-list decision follows in `BANK_0`. The flood increment measures `OVRN`. If the walk is the cost, shorten the walk and keep the `tasks.c` shape.
21. **SC131 socket.** The DIL part is the program path. Keep one known-good device, or a file image of it, so a failed burn is a swap. The stock image is RomWBW.
22. **HBIOS disk gate.** On the hosted SC131 port the scheduler runs only when `BBR xor 0xF0` is zero and `SP` is below `0xFF00`. That gate is the theory for a disk call that switches banks under the task. The SC131 path through that gate is somewhat unstable. The nucleus keeps the theory as “map `BANK_0`, then decide” and calls the sector backend from the disk server. It does not link the gate or `diskio_hbios`.
23. **Bank loader.** The system image starts in flash. The scheduler runs in RAM. One bank window cannot see both. A copy without a checksum can pass a banner and fail the first switch.
24. **FatFs as the first disk.** Directory search, wildcards, extents, the allocation vector, and rename and delete are the BDOS disk half. They exist in mini-FAT. They do not exist as FatFs calls. The port is a later increment.

## Increments

Each increment is small enough to assemble with `zcc` / `z88dk-z80asm` and to run under `z88dk-ticks -mz180`, or to call a CPM-IDE host suite that already does. RunCPM is the oracle for “this COM file behaves as CP/M” when the question is the program, not the nucleus. Silicon is the step that the host cannot see: the part marking, the 70 ns fetch, `/RTS` wiring, a real `OVRN`, a pulled card, and a power cycle.

The order is the review’s order. A failure in proofs 1–5 stops the line. Nothing above an unproven nucleus gets built. The pre-authorized fallback, if the flood fails, is fewer ready lists and the same shapes. There is no redesign pause.

Host commands already green, cited so a later run can see a regression:

- `sh test/bdos/run_disk.sh` prints `BDOS_DISK_OK` (Z80 image 65299 bytes, 56868928 ticks).
- `sh test/cli/a.sh` lists `A: HELLO    TXT` and types it (670888 and 867092 ticks).
- `sh test/fatfs/run.sh` prints `MINIFAT_OK`.

**Increment 0. Bench inventory. No code.**

Record the CPU part marking and speed grade, the flash part and its speed, the oscillator, the serial-cable wiring, and which card is on the bench. The doubled clock is a go only on a confirmed 33 MHz or faster part. An unread grade or a 20 MHz part is NO-GO. This tree has no image with the doubler left off, so a 20 MHz part is unsupported in v1. `/RTS0` on the console connector is a yes or a no in the bench record. This increment is the one that cannot move to the host.

**Increment 1. Clock, memory, serial smoke.**

Assemble the custom startup: `ICR` `0xC0`, one memory wait, three I/O waits, the doubler only if increment 0 allowed it, `CBAR = 0xF0`, `CBR = 0xF0`, `BBR = 0x80`, `I = 0xFF`, `IL = 0xE0`, PRT0 reload 7199, ASCI0 at 115200 8N2. The stock `+scz180` preamble is not linked.

Host: `z88dk-ticks -mz180` executes the `out0` sequence and the program reads `CBAR`, `CBR`, `BBR`, `I`, and `IL` back. The pass line prints those five values. The map file shows the common area at `0xF000` and no `CBAR` write other than `0xF0`.

Silicon: a 115200 8N2 banner, a 1 Hz blink on port `0x0E`, a short flood with zero `OVRN`, and the free-byte count in Common Area 1. If the banner is garbage, burn again with two memory waits before any other change. This flood is the serial baseline, and it exists before the tick’s ready-list walk exists.

**Increment 2. Bank loader.**

Copy the system image and one application image from flash into the RAM banks in the table, checksum both, and jump to the RAM copy.

Host: a ticks program bounce-copies a known block through a buffer and prints the checksum. Ticks has the 1MB image and the MMU registers. It does not model DMA or a power cycle.

Silicon: DMA or the bounce, cycle-steal if the banner from increment 1 is still up, then execute from RAM twice across a power cycle. The two checksums match. Scheduler work waits for this.

**Increment 3. Register switch, cooperative.**

`pxCurrentTCB` is in Common Area 1. The save is the FreeRTOS register image. SP stays the first TCB word. `BBR` and `I` are stored where `BANK_0` can read them. Hold SP in registers, write `BBR = 0x80`, then load the kernel stack. The restore loads the next SP, `BBR`, and `I` into registers, writes `BBR`, then loads SP. Comment those two `out0 (BBR)` sites. They are the only places the scheduler writes `BBR`.

Host: `z88dk-ticks -mz180` runs two banks. Each dirties IX, IY, and both register files, yields, and checks them. A planted interrupt runs during the switch tail. The pass line is a bounded iteration count, long enough to cover the tail many times. The canary is checked in the same program.

Silicon, when the host pass is green: the same loop on the board for a minute, no missed register, no canary error `0x40`.

**Increment 4. Kernel-mode interrupt entry.**

`in_kernel` is set once the kernel stack is loaded. An interrupt with the flag set pushes, serves, and returns. It does not write the TCB. The lost-wakeup test plants a byte inside the block window, a thousand times, and the consumer is the recheck of `asci0_rx_wake`.

Host: ticks calls the ISR from inside the decision and from inside the block window. The pass line says the task SP still points at the task, and that all one thousand bytes were delivered.

Silicon: the same ISR from the real ASCI, after this host pass. A green flood from increment 1 is not this proof.

**Increment 5. Preemptive tick and the two-port flood.**

PRT0 at 256 Hz, reload 7199. The prologue clears the timer, executes `EI`, sets `in_kernel`, then runs the ready-list decision. Two banks spin on a counter.

Host: a fake PRT in ticks runs the decision. Both counters advance. The interrupts-off window is the instruction count between `DI` and `EI` on that path, printed by the program.

Silicon: ten minutes, a host flood on both ASCI ports at 115200 8N2, zero `OVRN`, both counters advancing, and the worst interrupts-off interval measured on the LED or the timer. If this fails, shorten the decision and keep the `tasks.c` shape.

Proofs 1–5, in order, are the nucleus: the clock at the chosen waits, serial survival before the tick, the two bank-switch sequences, the kernel-mode entry, the tick plus the flood. A failure stops the line.

**Increment 6. Blocking console. No filesystem.**

A task in a user bank calls the common entry and blocks. The wake flag releases it. `CONST` yields.

Host: ticks sets the wake flag and the task prints the planted byte. `CONST` with an empty ring returns to the other task. RunCPM can run a small COM that calls `CONST` and `CONIN`, as a check that the COM itself is a legal CP/M program. RunCPM does not run this nucleus.

Silicon: typed characters come back, and the increment-5 flood still shows zero `OVRN`.

**Increment 7. Console personality.**

Link `cpm22bdos.asm` as the per-bank stub, with the 611-byte block, at the addresses the link map gives. Draw those addresses into the user-bank table before two tasks run. Functions 1, 2, 6, 9, 10, 11, and 12 behave as `docs/bdos.md` says. Disk functions return “not ready” until the disk thread exists. The test program moves its stack to the top of the TPA. The warm-boot copy, if this increment performs one, uses cycle-steal.

Host: the CPM-IDE character suite and `sh test/cli/a.sh` are the contract check. They already pass on the RAM-disk layout. The new program is the same functions from a bank image whose stub sits below `0xF000`, run under `z88dk-ticks -mz180`. Two tasks keep different drive and user bytes.

Silicon: a tiny COM prints a string, reads a line, and reports version `0022h`, from a bank, with interrupts on. A second task keeps its own user number.

**Increment 8. Disk server, mini-FAT first.**

One server in `BANK_0` mounts mini-FAT. The host backend is the RAM disk. The SC131 backend is `diskio_sd.c` with `+1024` / `+256`, a bounded `wait_ready`, and the PRT tick as the clock. `asm_sd_*` is unchanged. This path does not call HBIOS.

Host: `sh test/fatfs/run.sh` prints `MINIFAT_OK`. `sh test/bdos/run_disk.sh` prints `BDOS_DISK_OK`. A small ticks program advances a fake tick and checks that the 4-second constant is 1024 ticks and that `wait_ready` returns the card-removed error when the deadline hits.

Silicon: the server reads a named file while a flood on ASCI0 shows zero `OVRN`. `/RTS` is high while the ring is above the full mark. Pulling the card returns the defined error, and a measured wait of about 4 seconds confirms the rescale. FatFs is not in this increment.

**Increment 9. One drive letter, then two consoles.**

The BDOS disk half for functions 13–24 and 33–35 calls the disk thread. Drive A: is one directory. The per-task block holds DMA, user, and the search cursor. `EXM` 0, `DSM` 4095, and 2 KB blocks are the DPB, already checked against the Alteration Guide. Then a second bank on ASCI1, its own block, the same disk thread. B: is a second directory.

Host: the disk suite covers the directory operations. A ticks program runs two banks against the RAM disk and checks that a long directory on one leaves the other’s counter moving, and that a spawn larger than the TPA returns the defined refusal.

Silicon: `DIR` and a small file copy on A:, then the flood. A long directory on one console leaves the other responsive, zero `OVRN`, and a repeated copy does not change the file size. A third bank with no console runs a counter during both `CONIN` waits.

**Increment 10. Deferred, written down so they are not surprises.**

- The MP/M decision. Read `mpm21/mpm_xios` against the switch ABI. Either an XIOS uses the same serial queues and the same disk server, or MP/M waits. There is no second dispatcher. Acceptance is a written yes or no, and if yes, one MP/M process that can print to a console CP/M is not using.
- The FatFs port, and only if one FAT volume is still the requirement after increment 9. The port reimplements the directory operations mini-FAT already provides. `docs/bdos.md` is the acceptance test. Mini-FAT stays the oracle until the port matches it.
- 1024 Hz. Reload 1799, and rescale every timeout, including the card counts to 4096 and 1024.
- An external watchdog, if a supervisor chip is found on the bench. Until then the reset button stays the recovery.
- Device servers at priority 3, record locking, the ASCI0 ring shrink if the common-area count is short, and undocumented-opcode support.

## Out of scope

- A capability system, seL4 reply objects, scheduling-context budgets, Unix processes, fork, or FUZIX binary compatibility. RST `0x30` stays reserved and unused. The five-point essence is in scope. The protection machinery is not.
- Demand paging, protection domains, or growing Common Area 1.
- CP/M 3.
- Dropping the SC131 back to 18.432 MHz as a design choice. The target is the doubled clock. A 20 MHz marking would keep the crystal, and v1 does not ship that image, so a 20 MHz part is unsupported here. A 70 ns part that mis-fetches gets another memory wait.
- Linking FatFs as the first filesystem. Mini-FAT is that filesystem. The four YAZ180 host files are not the drive model.
- Translating `ff.c`, `diskio_sd.c`, `cpm22bdos.asm`, `fatfs.asm`, or `asm_sd_*` into a different language.
- Adopting the FreeRTOS product (timer task, eight priorities, stream buffers, event groups, `heap_3`) as the nucleus. The register switch and the list and queue shapes stay the references.
- Merging `Arduino_FreeRTOS_Library` (AVR, 11.3.3) into this design.
- Linking the SCZ180 HBIOS scheduler gate, the ISR copy to `0xFB00`, or `diskio_hbios` as the nucleus disk path.
- Linking the stock `+scz180` startup block.
- Shrinking the ASCI rings before a Common Area 1 count shows a shortage.
- Supporting DDT, SID, or undocumented Z80 opcodes.

## References

External copies, so a later pass can check a claim against the document that owns it. Local trees are the working copies of the same projects.

### CPU and boards

- Z8018x Family MPU User Manual, UM0050 (September 2018). MMU, interrupt priority, PRT, ASCI, `/RTS0` polarity, CSI/O, DMA. <https://www.zilog.com/docs/z180/um0050.pdf>
- Z180 Questions & Answers. `RET` or `RETI` for an on-chip source when no Z80 peripheral uses the daisy chain. <http://www.zilog.com/docs/z180/appnotes/z180qa.pdf>
- SC131 Z180 pocket computer. Prototype board, socketed flash, CSI/O SD. <https://smallcomputercentral.com/sc131-z180-pocket-computer/>
- YAZ180. APU, I2C, PPIDE, the bank plan, and the MP/M XIOS under `mpm21`. <https://github.com/feilipu/yaz180>

### CP/M and MP/M

- CP/M 2.2 manual as reprinted for Morrow, including the Interface Guide (BDOS functions, page zero, BIOS jump table). <https://www.bitsavers.org/pdf/morrow/programs/Digital_Research_CPM_2.2_Manual_Morrow_1978.pdf>
- CP/M 2.2 Alteration Guide (1979). BIOS patching, the disk parameter block, Chapter 6 Table 6-9 (`EXM` against block size and `DSM`). <https://bitsavers.org/pdf/digitalResearch/cpm/2.2/CPM_2.2_Alteration_Guide_1979.pdf>
- CP/M 2.2 BDOS source listing, February 1980. <https://www.bitsavers.org/pdf/digitalResearch/CPM_Listings/CPM_2.2_Listing/cpm_2.2_03_bdos.pdf>
- MP/M II Operating System Programmer’s Guide, August 1982. Processes, consoles, the CP/M interface at each terminal. <http://www.cpm.z80.de/manuals/mpm2pg.pdf> and <https://bitsavers.org/pdf/digitalResearch/mpm_II/MPM_II_Programmers_Guide_Aug82.pdf>
- MP/M II System Implementor’s Guide, August 1982. XIOS, the clock, bank switching, how a custom BIOS becomes MP/M. <https://bitsavers.org/pdf/digitalResearch/mpm_II/MPM_II_System_Implementors_Guide_Aug82.pdf>
- CPM-IDE. The CP/M 2.2 BDOS this design uses, mini-FAT, and `docs/bdos.md`. <https://github.com/feilipu/CPM-IDE>
- RunCPM. Host CP/M that runs a COM from a letter directory. Behaviour oracle, not this nucleus. <https://github.com/MockbaTheBorg/RunCPM>

### Scheduling and preemption

- seL4 9.0.0 MCS. Scheduling contexts (budget and period), passive servers, donation on `seL4_Call`. <https://docs.sel4.systems/releases/sel4/9.0.0-mcs.html>
- seL4 MCS tutorial. Round-robin when budget equals period. Passive server unbind. <https://docs.sel4.systems/Tutorials/mcs.html>
- seL4 IPC tutorial. The fast path: `seL4_Call` or `seL4_ReplyRecv`, message in registers, valid address spaces, no capability transfer, no higher-priority thread ready. <https://docs.sel4.systems/Tutorials/ipc.html>
- seL4 Microkit 2.0.1 manual. Budget, period, and the passive flag in a smaller packaging of the same scheduler. <https://docs.sel4.systems/projects/microkit/manual/2.0.1/>
- seL4 commit `acdf0be`, “mcs: Fix potential crash on preemption”. A revoke during kernel execution can delete the current thread. The timer path checks before it charges. <https://github.com/seL4/seL4/commit/acdf0be5e5934dc66d1b6656748366b0fb3d7a05>
- Microkernel Construction, Karlsruhe lecture notes (Raphael Neider, 2008; material from Jochen Liedtke’s course). Short IPC with the receiver waiting skips the scheduler. Timeslice donation. One kernel stack is not preempted as a task. Ready list per priority. <http://web.archive.org/web/20140803112320/http://i30www.ira.uka.de/~neider/edu/mkc/mkc.html>

### FreeRTOS

- Z180 port for `+yaz180` and `+scz180`, FreeRTOS 11.1.0. The register switch, `tasks.c`, `list.c`, `queue.c`, and the SC131 HBIOS tick gate. <https://github.com/feilipu/z88dk-libraries/tree/master/freertos>
- Upstream kernel, tag V11.1.0 (22 April 2024). `tasks.c` and `queue.c` before the Z180 port. <https://github.com/FreeRTOS/FreeRTOS-Kernel/releases/tag/V11.1.0>
- Task states: running, ready, blocked, suspended. <https://freertos.org/RTOS-task-states.html>
- *Mastering the FreeRTOS Real Time Kernel*: prioritised pre-emption, time slicing, and queues. <https://www.freertos.org/media/2018/161204_Mastering_the_FreeRTOS_Real_Time_Kernel-A_Hands-On_Tutorial_Guide.pdf>

### Filesystem, Unix-shaped reference, toolchain

- ChaN FatFs. The later volume port. `FF_FS_REENTRANT` and `disk_read` / `disk_write`. <http://elm-chan.org/fsw/ff/00index_e.html>
- FatFs, disk I/O glue, and the FreeRTOS port, in one tree. <https://github.com/feilipu/z88dk-libraries>
- FUZIX. The 60KB/4KB Z180 split and `map_kernel` / `map_proc`. <https://www.fuzix.org> and <https://github.com/EtchedPixels/FUZIX/blob/master/Kernel/cpu-z180/z180.s>
- z88dk. `+scz180` and `+yaz180` CRT, ASCI, CSI/O SD, and `z88dk-ticks -mz180`. <https://github.com/z88dk/z88dk>

## Bench record

Filled by increments 0 and 1. Left blank on purpose.

- CPU part marking and speed grade:
- Flash part and speed:
- Oscillator:
- Doubler go / no-go:
- Memory waits that stayed:
- Free bytes in Common Area 1:
- `I` and `IL` read back after the custom startup:
- ISRs that return with `RET` (informational; both endings are valid on this board):
- SC131 `/RTS0` wired to the console:
- `portSAVE_CONTEXT` extended with `BBR` / `I`:
