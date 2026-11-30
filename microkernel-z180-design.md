# Z180 microkernel for CP/M 2.2 (MP/M optional)

Working plan for an interrupt-driven realtime nucleus on the Z8S180. CP/M 2.2 applications are the required clients. MP/M-style clients are a later option. The prototype is the SC131. It is expendable, and its flash is a socketed DIL part that programs out of circuit. It runs the same doubled clock and one memory wait as the YAZ180. The YAZ180 is the later board, with the APU, I2C, and PPIDE.

This document is the session-0 report. It records the hardware limits, the software limits, the kernel shape that fits those limits, and the order of later sessions. It does not change any source tree.

## Recommendation

Design the whole machine first, then fit the code that already exists into that shape. The memory map stays the YABIOS split, because the Z180 MMU forces it. The software stack does not stay “a private CP/M image in every bank”.

The machine has four layers. A COM file sees CP/M 2.2. The personality that implements that view is the CPM-IDE BDOS (`common/cpm22bdos.asm`), one shared code image, with each task holding its own drive, user, DMA, and search cursor. The nucleus under it is one dispatcher, sized for the serial budget and for the 4KB common area. Its task switch is the Z180 FreeRTOS port’s register image, because that sequence is a complete switch for this CPU, with `BBR` and `I` added. Its ready lists and queues follow `tasks.c`, `list.c`, and `queue.c`, because those shapes have been proven. Its clients follow MP/M II, because that system has been proven with CP/M 2.2 and later programs: one resident OS, many banks, consoles counted apart from memory banks, and a clock-and-bank layer that is not a second kernel. The disk service under the nucleus is ChaN FatFs (`z88dk-libraries/ff/source/ff.c`) calling `disk_read` / `disk_write`. On the SC131 those calls are `diskio_sd.c`, which drives the SCZ180 CSI/O SD routines. On the YAZ180 the same FatFs calls the PPIDE `diskio` instead. Libraries stay in the language they are already written in. The hot path stays assembly.

Common Area 1 stays the top 4KB (`CBAR = 0xF0`, logical `0xF000`–`0xFFFF`). Each application bank is a 64KB physical stride whose top 4KB is covered by that common area, so the program sees 60KB. `BANK_0` is the system bank. It holds FatFs, the disk thread, and the BDOS disk half. User banks hold the TPA, the CCP, and the per-task BDOS data.

MP/M, if it is built, is a client personality on the same nucleus. It is not a second dispatcher.

On the SC131 that layout yields **7 CP/M banks** plus the system bank. On the YAZ180 it yields the banks YABIOS already planned: system `BANK_0` plus **12 application banks**. Two of those can be interactive. The machine has two ASCI ports.

## Integrated system

A modern small kernel is a set of layers with one owner each. The layer above calls the layer below through a short request. It does not reach into the layer below’s static data. On this CPU the request is a few dozen bytes copied while the caller’s bank is still mapped, because a pointer into that bank is meaningless once `BBR` changes.

```
COM file in a user bank
    CALL 5, C = function, DE = argument
        CP/M 2.2 personality  (cpm22bdos.asm)
            console path stays on the caller and waits in the nucleus
            disk path latches the FCB or the 128-byte record, then syscalls
                nucleus, one dispatcher
                    switch in common memory
                        FreeRTOS Z180 register image, plus BBR and I
                    ready lists and queues in BANK_0
                        tasks.c / list.c / queue.c shape
                    disk server
                        FatFs ff.c          one owner, not reentrant
                            disk_read / disk_write
                                SC131: diskio_sd.c -> asm_sd_*   CSI/O
                                YAZ180: yaz180 diskio -> PPIDE
```

The COM file is the only thing in its TPA. It is not linked with FatFs, with the SD driver, or with the scheduler. It finds BDOS through the jump at `0005h` and the BIOS through the word at `0001h`. Those jumps land on a resident stub. The stub’s code is shared. The stub’s variables belong to the task.

### Nucleus

The performance limit is the ASCI. It is the lowest internal interrupt and it has a one-byte holding register, about 87 µs at 115200 8N1. The Z8S180 ASCI driver also records a 4-byte receive FIFO. Anything that runs with interrupts clear above that source has to finish inside that window, or it has to execute `EI` after its own flag is clear. The stability limit is one dispatcher, one FatFs owner, and a bank switch that never resumes a task on the wrong stack.

FreeRTOS is a reference for the switch and for the list and queue shapes. It is not the product that ships. The port in `z88dk-libraries/freertos` is FreeRTOS 11.1.0, built for `+yaz180` and `+scz180`. `portSAVE_CONTEXT` pushes both register files, IX, IY, and the interrupt flag (`ld a,i` / `jp po`), then stores SP at the first word of the TCB. The yield restore ends in `ret`. The ISR restore ends in `reti`. That is a complete register switch for this CPU. It does not store `BBR` or `I`. The same tree’s `timer_isr` then calls `xTaskIncrementTick` and `vTaskSwitchContext` with interrupts still off. That call is the wrong default on this machine: PRT outranks ASCI, so a C list walk inside the tick steals the serial budget. `FreeRTOSConfig.h` also turns on timers, a timer task at the top priority, eight priorities, stream buffers, and event groups. Those exist to make a general kernel. This machine does not need them. `Arduino_FreeRTOS_Library` is an AVR port of a later release and is not a source here.

What the nucleus takes from that port:

- The register image, the SP-at-the-first-word store, `ret` on a yield, and `reti` on a tick.
- The list shape in `tasks.c` and `list.c`: a ready list per priority, round-robin inside a priority, a blocked task off the ready list, a wake that puts it back.
- The queue shape in `queue.c`: the caller copies a small request, blocks, and an ISR or another task wakes it. The ASCI ISR itself only stores the byte and marks the wake. It does not run the queue code.
- The SC131 hosting rule, as a rule about banks: do not touch a TCB or a stack unless that bank is mapped. On the hosted port this is a gate (`BBR xor 0xF0`, and `SP` below `0xFF00`) around the C scheduler, because HBIOS disk I/O switches banks under the task. The theory is complete. The SC131 build is somewhat unstable through that disk path (`demo/hbios_torture` with `diskio_hbios`). The nucleus keeps the rule by mapping `BANK_0` itself before the scheduling decision, and it does not use the HBIOS disk path.

What the nucleus takes from MP/M II:

- One resident system, and a CP/M interface at each console. MP/M II was written for that client and has run it.
- Consoles and memory banks are different resources. This board has two ASCI ports and either 7 or 12 application banks.
- The clock interrupt may preempt. The dispatcher it calls is the only dispatcher. An XIOS is the BIOS plus the bank switch and the timer, which is the role of the common-area switch here. `Projects/yaz180/mpm21` is that client, later, on this nucleus.
- Per-process system data (drive, user, DMA, search) with one copy of the code. That is already the CPM-IDE split.

The switch lives in common memory and uses documented Z180 operations (`in0`, `out0`, `tstio`). Save pushes the FreeRTOS register image on the task stack, holds SP in registers, writes the `BANK_0` value of `BBR`, and loads the kernel stack. No stack use sits between that `out0` and that `ld sp`. The scheduling decision then runs in `BANK_0`, with interrupts enabled once the PRT flag is clear. Restore reads the next SP, `BBR`, and `I` into registers, writes `BBR`, then loads SP, again with no stack use between, then restores `I` and pops the image. `pxCurrentTCB` lives in Common Area 1. TCB bodies live in `BANK_0`. A COM file does not allocate kernel memory. Its stack is the stack in its bank.

Idle is `HALT`. `SLP` stays unused on both boards while the clock doubler is on. The tick is PRT0 at 256 Hz, reload 7199, from the kernel clock symbol 36864000. PRT0 is the higher of the two timers, and session 1 already proves it. The port’s tick is PRT1 so that an application can run beside the CRT’s PRT0. This image is the CRT, so it keeps one timer.

The ready-list and queue code follow the proven shapes and live in `BANK_0`. Session 4 times them against a two-port flood. If that walk is what sets `OVRN`, the walk gets shorter and the shape stays. FatFs, `diskio_sd.c`, and the BDOS disk half stay in `BANK_0` with that code. Existing assembly libraries stay assembly.

| Layer | What it follows | Where it lives |
| --- | --- | --- |
| Register save, yield, tick return | Z180 FreeRTOS `portmacro.h` | common area, assembly |
| `BBR` and `I`, map kernel, map task | that image, plus the FUZIX map order | common area, assembly |
| Ready lists, block, wake | `tasks.c`, `list.c` | `BANK_0` |
| Request queue | `queue.c` | `BANK_0` |
| ASCI top half, `/RTS0` | existing Z180 assembly | `z88dk` `device/asci/z180/` |
| SD sector move | existing Z180 assembly | `device/csio/z180/csio_sd_*.asm` |
| SD protocol | existing C | `z88dk-libraries/diskio_sd` |
| FAT volume | existing C | `z88dk-libraries/ff` R0.16 |
| CP/M 2.2 calls | existing Z80 assembly | `CPM-IDE/common/cpm22bdos.asm` |
| 8085 BDOS, mini-FAT, FreeRTOS timers and heap | not in this image | stay in their own trees |

### Personality

`cpm22bdos.asm` is the application interface. `docs/bdos.md` is the contract: function numbers, the `A = L` / `B = H` return, version `HL = 0022h`, directory codes 0–3, and `FFh` for the failures a 2.2 program already tests. Functions above 40 return 0. The 8085 twin, `cpm22bdos_85.asm`, is the same contract for a different CPU and is not linked here.

The file is already split the way a syscall personality should be split. Console, line editor, IOBYTE, version, drive, DMA, and user run in the resident stub, next to the caller’s memory. Disk functions latch the FCB (36 bytes), the line, or the register argument, then call out of the stub. On the RC2014 that call pages ROM in beside mini-FAT. Here that call is the nucleus syscall, and the callee is the disk thread.

The disk half today is bound to mini-FAT labels (`dir_sdi`, `dir_next`, `fat_move_window`, `create_chain`, `fatwin`, and the rest). Those calls are the part that changes. They become FatFs operations that still return the values in `docs/bdos.md`. Mini-FAT (`common/fatfs.asm`) stays the oracle and the host test suite. It is not a second filesystem in the nucleus. When a result disagrees with the document, the BDOS shim changes. FatFs and the SD driver do not grow CP/M extent logic.

Per-task data is the stub RAM that CPM-IDE already names: current drive, user number, DMA address, search cursor, the staged FCB, and the 128-byte record. One copy of that block exists per task, in the task bank. The shared code sees it through a pointer in the common area, swapped with the task, the same role as the FUZIX udata. A disk call copies the latch into a nucleus request while the user bank is mapped. The disk thread never holds a pointer into the TPA.

The drive a program sees is the one CPM-IDE already describes. One FAT volume. Each letter A:–P: is a directory, recorded as a start cluster. The disk parameter block is the legal 8 MB 2.2 block (SPT 128, 2 KB blocks, DSM 4095, DRM 511, CKS 0), not the geometry of the card. User numbers other than 0 behave as an empty disk. That policy is already written. The YAZ180 layout of four host files (`_cpm_disks = 4`) is the older single-machine BIOS and is not the application interface.

BIOS `READ` and `WRITE` in CPM-IDE return an error on purpose. Programs go through BDOS. A jump table still has to exist, because programs find the BIOS from `0001h` and call `CONST`, `CONIN`, `CONOUT`, `LIST`, and warm boot directly. Those entries are thin jumps into the nucleus. Sector entries that a program insists on calling can be added later as the same disk request. They are not a second path around FatFs.

### Disk service

One disk server in `BANK_0` owns FatFs. `FF_FS_REENTRANT` stays 0. `ffsystem.c` has a FreeRTOS mutex hook, and it stays compiled out. The queue in front of the server is the lock, in the `queue.c` shape. Two CP/M tasks enqueue disk requests. They do not enter `f_open`.

`ff.c` calls `disk_read` and `disk_write`. The SCZ180 build includes `lib/scz180/diskio_sd.h`. `diskio_sd.c` is compiled only for `__SCZ180` and moves sectors with `sd_read_block` / `sd_write_block`, which are `asm_sd_read_block` and `asm_sd_write_block` in `device/csio/z180/`. Those routines poll CSI/O with `tstio` and bit-reverse through `l_mirror`. They do not clear the interrupt flag. The disk thread leaves interrupts enabled, so an ASCI interrupt lands between SD bytes. CSI/O is a higher hardware priority than ASCI, so an interrupt-driven SD service would have to be shorter than the serial budget. The polled driver, called only from the disk thread, is the right reuse. Cycle-steal DMA is a later measurement, not a rewrite of this file.

`diskio_sd.c` takes its timeouts from `hbios(BF_SYSGET_TIMER)`. The SC131 nucleus has no HBIOS. That is the one change in this file: the timeout reads the PRT tick counter the nucleus already keeps. The command set, the card-type bits, and the calls to `asm_sd_*` stay.

The YAZ180 backend is the existing `arch/yaz180/diskio` behind the same `ff.c` include. The board file selects the backend. The BDOS does not.

### What each existing piece does in the whole

| Piece | Role in the whole | Adjustment |
| --- | --- | --- |
| `cpm22bdos.asm` | CP/M 2.2 entry, returns, and the console rules | Disk half calls the nucleus instead of mini-FAT. Stub variables become per-task. |
| `docs/bdos.md` | Acceptance test for every function 0–37 | Unchanged. |
| `common/fatfs.asm` | Behaviour reference and host tests | Not linked. |
| `ff.c` | The only FAT implementation in the image | Unchanged. One thread calls it. |
| `diskio_sd.c` | SD protocol and `disk_*` for the SC131 | Timer source becomes the PRT tick. |
| `csio_sd_*.asm` | 512-byte CSI/O moves | Unchanged. Called only from the disk thread. |
| YAZ180 `diskio` | The other `disk_*` | Unchanged. Board file selects it. |
| ASCI `asm_asci*_interrupt` | Serial top half | Unchanged. Lives in the common area. |
| Z180 FreeRTOS port | Register switch, and the proven list and queue shapes | Switch image copied into the common area, with `BBR` and `I`. List and queue shapes live in `BANK_0`. Timers, heap, and the HBIOS gate stay out. |
| YAZ180 `cpm22bios.asm` | A working single-user BIOS and a burst-DMA warm boot | Reference for the ASCI console and a warning about burst DMA. Not the BDOS. |
| `cpm22bdos_85.asm`, `fatfs_85.asm` | RC2014 8085 ROM | Out of this image. |

## What is already built

These facts come from `Projects/yaz180` (clone of `feilipu/yaz180`, `17bcb97`) and from the Z180 FreeRTOS port under `Container/ubuntu-data/z88dk-libraries/freertos`.

YABIOS Phase 4 is half done. FreeRTOS runs inside one bank. The open item is “integrate FreeRTOS with YABIOS”. Phase 5 far-calls are done. Scheduling across banks is not.

The common area is already packed, and the pack is the budget for the nucleus:

- `0xF000` upward: aligned buffers. ASCI0 receive is 256 bytes, ASCI0 transmit 128, ASCI1 the same shape, plus the Am9511A command and pointer buffers (`__APU_CMD_SIZE` and `__APU_PTR_SIZE` are `0x100` in the z88dk YAZ180 config). Implementation notes reserve `0x0500` bytes of aligned buffers and start unaligned data at `0xF500`. Those ring sizes stay. ASCI0 already throttles the sender with `/RTS`: `CNTLA0` bit 4 at 0 drives the pin low, and at 1 drives it high (UM0050). The receive ISR sets the bit at `__ASCI0_RX_FULLISH` (`0xF0`) and `asm_asci0_getc` clears it at `__ASCI0_RX_EMPTYISH` (`0x08`). If a later count shows Common Area 1 short of bytes, the ASCI0 receive ring is the buffer to shrink, to a smaller power of two the driver already accepts (8, 16, 32, 64, 128). The transmit ring is this machine’s own output queue and moves only if the receive shrink is not enough. ASCI1 has no `/RTS` pin, so its rings stay at 256 and 128.
- Driver code follows those buffers.
- The IM2 vector table is at `0xFFE0` so it never moves. Z180 internal vectors occupy `0xFFE0` through `0xFFF1`.
- The system stack starts at `0xFFDE` and grows down. A canary at the end of common code is checked once per second from the system tick. Error `0x40` means the stack met the code.

Page zero is a template (`rodata_page0`, `0x003B` bytes in the notes) copied into each bank at init and again when a bank is reloaded. RST slots are assigned. RST `0x28` is reserved for the user. RST `0x30` is reserved for FUZIX. TRAP is enabled so RST 0 can tell a warm boot from an illegal opcode.

CP/M 2.2 is running. ASCI0 is the CRT and ASCI1 is the TTY. Warm boot copies CCP and BDOS with DMA channel 0 in **burst** mode. `cpm22bios.asm` states that the CPU stops until that DMA finishes. Drives are four host files on FatFs (`_cpm_disks = 4`).

The Z180 FreeRTOS context macros already push both register files, IX, IY, and the interrupt flag (`ld a,i` / `jp po`). They store SP at the first word of `pxCurrentTCB`. They do not store `BBR`, and they do not store `I`. `pxCurrentTCB` is a BSS symbol. The `port.c` comment places that BSS above `0x8000` so a RomWBW HBIOS application can see it. In this nucleus the symbol is in Common Area 1, because a user bank cannot see a `BANK_0` BSS after `out0 (BBR),a`.

On the YAZ180 board file the tick always calls `xTaskIncrementTick` and `vTaskSwitchContext`. The ISR stays at its link address (`configISR_ORG` is `ASMPC`). The vector is `0xFFE6`, which is PRT1 in the table at `0xFFE0`.

On the SCZ180 board file the same two calls are gated. `configINCREMENT_TICK` and `configSWITCH_CONTEXT` read `BBR`, xor `0xF0`, and skip the C call unless that is the user TPA. They also skip the call when `SP + 0x0100` carries, which is `SP` in `0xFF00`–`0xFFFF`. The timer body is copied with `ldir` to `0xFB00` (`configISR_ORG`), inside Common Area 1 when `CBAR` is `0xF0`, and the vector is planted at `0xFF06` (PRT1 in an `IL = 0x00` table). The tick ISR still runs from common memory. The C scheduler runs only while the one HBIOS user bank is mapped and the stack is the task stack. That is the complete theory for hosting this port under HBIOS: disk I/O switches `BBR` out from under the task, and the scheduler must not touch TCBs or stacks that are not mapped.

The SC131 build of that hosted port is somewhat unstable through the disk interface. The demo that takes that path is `demo/hbios_torture`, linked with `-llib/hbios/diskio_hbios`, calling `disk_read` and `disk_write` from a task while another task runs. The nucleus keeps the theory: map the kernel bank, decide, map the next task. The disk server calls `diskio_sd.c`. The HBIOS gate, the copy to `0xFB00`, the vector at `0xFF06`, and `diskio_hbios` stay in the library that hosts a single TPA.

YABIOS design rules that the kernel has to keep, and the one rule CP/M breaks, are in `yabios/readme.md`:

1. Only an ISR should clear the global interrupt flag. CP/M 2.2 and the Digital Research BDOS do not obey this. The kernel has to stay correct when a COM file executes `DI`.
2. Each hardware resource has its own mutex.
3. The alternate register set is reserved for bank switching and for library code. ISRs are not supposed to use the alternate set as scratch. Saving that set to the task stack is still required, and the FreeRTOS macro already does it.
4. An application uses its own stack at the top of its bank. The common stack is the interrupt stack.
5. CP/M BIOS data stays in the bank, under the common area, so non-CP/M banks do not pay for disk allocation vectors.

`implementation_notes.md` already lists “scheduling code, when we get that far” as common-area code. That is the hole this plan fills.

## Hardware limits that bound the design

### Z180 MMU

The programmer sees 64KB. The chip emits a 20-bit physical address. There is no page table, no page fault, and no user mode.

`CBAR` splits the 64KB into at most three slices, on 4KB boundaries:

| Slice | Logical range | Physical base |
| --- | --- | --- |
| Common Area 0 | `0x0000` up to the bank start | Always physical `0x00000` |
| Bank Area | Bank start up to the Common Area 1 start | `BBR << 12`, added to the logical address |
| Common Area 1 | Common start through `0xFFFF` | `CBR << 12`, added to the logical address |

Reset state is `CBAR = 0xF0`, `BBR = 0`, `CBR = 0`. That is a 60KB bank at physical 0 and a 4KB common area at physical `0x0F000`. YABIOS leaves `CBAR` at `0xF0` and points `CBR` at RAM. Keeping that value means the kernel never executes an instruction that changes `CBAR` after boot. The instruction after an `out0 (CBAR),a` is fetched under the new map. Getting that wrong resets the machine. `BBR` is the only register a task switch writes.

Common Area 0 cannot be the kernel on either board. On the SC131, physical 0 is flash. On the YAZ180, physical 0 is the flash boot half of `BANK_0`. Writable shared state has to sit in Common Area 1, in RAM, via `CBR`.

A bank is one linear window. The MMU cannot scatter a program across free 4KB pages. A task is a contiguous physical run. Swapping a task out means copying the whole window to the SD card or the IDE disk. Version 1 does not swap. A spawn that does not fit fails.

DMA does not consult the MMU. DMA source and destination are 20-bit physical addresses. That is why the CP/M warm boot can copy a snapshot into another bank. It is also why a logical pointer must be converted before it is handed to the DMA, and why a completion ISR must not assume which bank is currently mapped.

The Z180 has no memory protection. Any program can `out` a new `BBR` and can write the common area, because the common area is mapped into every logical space. Isolation is a convention plus a private copy of the program. One bad store in a COM file can stop the machine. A watchdog is the recovery tool, not an MPU.

### Interrupts

Fixed priority, highest maskable first: INT0, INT1, INT2, PRT0, PRT1, DMA0, DMA1, CSI/O, ASCI0, ASCI1. TRAP and NMI sit above those and ignore `DI`.

ASCI0 and ASCI1 are the lowest sources in the chip. A long INT0, PRT0, PRT1, or DMA service holds off serial until it returns or until it executes `EI`. The ASCI receive side is a one-byte holding register. At 115200 baud, 8N1, a character is about 87 µs. The byte has to be taken from `RDR` inside that window or `OVRN` sets.

Internal vectors are synthesized from `I` and `IL`, on a 32-byte alignment. The running table is the one at logical `0xFFE0`, which is inside Common Area 1, so it stays visible in every bank. A task that executes `ld i,a`, or that writes the `IL` port, points the next interrupt into its own bank. The switch path restores `I` every time. `IL` is kernel-owned.

TRAP always enters at logical `0x0000`. NMI always enters at logical `0x0066`. Both addresses are in the bank, not in the common area. Every bank image therefore contains a jump at those addresses into common code. The handler reads the TRAP bit in `ITC` to separate an illegal opcode from a CP/M warm boot. A program that overwrites address 0 (DDT and SID do this) removes that jump. The watchdog is the backstop.

The return from an internal service routine is `RETI`. `RET` does not clear the interrupt-under-service state, and a stuck chain blocks every lower source. ASCI is the lowest, so it is the first thing a bad return loses. The current Am9511A ISR in z88dk ends in `ret` with the comment that there is no Z80 daisy chain (`libsrc/target/yaz180/device/am9511a/am9511a_isr.asm`). The kernel rule is that every ISR, including INT0, ends in `RETI`. Session 1 checks whether the APU return is already leaving the chain stuck.

There is no separate interrupt stack register. The prologue in common memory switches SP to the kernel stack after it has saved the task SP in registers, and before it uses any `BANK_0` data. Nested interrupts are out of scope until that stack depth is measured. The nucleus tick clears PRT0, executes `EI`, and only then runs the ready-list decision in `BANK_0`. The return is `RETI`. The FreeRTOS `timer_isr` does the opposite with the C calls: it leaves them between the flag clear and `ei`. That is why the nucleus does not take that body. Session 4 is the flood that checks the split.

### PRT tick

The PRT counts `PHI/20`. Both boards use an 18.432 MHz crystal. Both run PHI at 36.864 MHz by the same pair of writes: `CMR_X2` and `CCR_XTAL_X2`. The z88dk `+scz180` and `+yaz180` preambles already do this, and both set `DCNTL` to one memory wait and three I/O waits.

| CPU clock | How the board gets it | PRT input | Reload for 256 Hz | Reload for 1024 Hz |
| --- | --- | --- | --- | --- |
| 36.864 MHz | SC131 and YAZ180, crystal ×2 | 1.8432 MHz | 7199 | 1799 |

256 Hz and 1024 Hz are exact at this PHI. The kernel starts at 256 Hz. The reload is 7199 on both boards. 1024 Hz is a later change, after the switch cost is measured, and it is a one-line reload plus a check of every delay that assumed 256 Hz.

`config_scz180.h` still defines `__CPU_CLOCK` as 18432000. The preamble and `asm_asci0_init.asm` assume 36864000 (`115200 = 36864000 / 10 / 2 / 16`). A PRT reload computed from the header value is 3599, and the tick runs at 512 Hz. The kernel's clock symbol is 36864000. The ASCI init is already right and stays.

The nucleus tick is PRT0, reload 7199, vector `0xFFE4` in the table at `0xFFE0`. PRT0 outranks PRT1. The FreeRTOS port ticks from PRT1 (`0xFFE6` on the YAZ180, `0xFF06` under HBIOS) so it can sit beside a monitor that already owns PRT0. This image owns the machine, so it uses the one higher timer. The port’s reload formula `__CPU_CLOCK/256/20-1` is the same arithmetic.

DRAM refresh stays off. Both boards use SRAM. The YAZ180 CRT already writes `RCR` to disable it. A refresh cycle during an ASCI storm is latency for no benefit.

`HALT` is the idle instruction. `SLP` stops the internal clock. Both boards set the clock doubler, and 36.864 MHz is above the 33 MHz catalogue rating. The Z8S180 rule for `SLP` in that mode is to drop to divide-by-two before the sleep and to wait after wake before raising the clock again. Getting that wrong glitches PHI and the baud generators. The idle task executes `HALT` on either board. Clocks, PRT, and ASCI keep running, and any interrupt resumes the CPU.

### SC131

This is the prototype. The board is expendable, and the flash is a socketed DIL SST39SF040. A session image is pulled, programmed, and put back. A second device, or a file copy of the last good image, stays on the bench so a bad burn is a socket change.

RomWBW on this board reports 18.432 MHz, 0 memory waits, and 2 I/O waits. That is the stock firmware, not the kernel clock. The kernel uses the `+scz180` preamble block, which is the same block as the YAZ180:

- `CMR_X2` and `CCR_XTAL_X2`, so PHI is 36.864 MHz from the 18.432 MHz crystal.
- `DCNTL` = one memory wait and three I/O waits.
- `ICR` = `0xC0`, which that preamble also sets. Internal I/O is `0xC0`–`0xFF`.

The usual DIL part is 70 ns. The YAZ180 was laid out around 55 ns flash. The first burned image is a banner on ASCI0 and a blink on the LED at `0x0E`. If that image mis-fetches, the next image keeps the doubler and uses two memory waits. It does not drop back to 18.432 MHz.

- 512KB flash at physical `0x00000`–`0x7FFFF`. 512KB SRAM at `0x80000`–`0xFFFFF`. No expansion bus, so this RAM is the ceiling.
- Internal I/O relocated to `0xC0`–`0xFF` (`ICR`). `in0` / `out0` still address the on-chip registers at their native numbers. A classic COM file uses `in` / `out`, so on this board a port poke at `0x38` does not hit `CBAR`. The kernel still uses `in0` / `out0`.
- Two ASCI ports, typically 115200 8N1 on FTDI-style connectors. ASCI0’s `/RTS` pin is the throttle for the receive ring. Session 1 records whether the console connector wires it. The Z8S180 driver drains a 4-byte receive FIFO in the same ISR. ASCI1 has no RTS pin.
- SD card on the clocked serial port, chip select at port `0x0C`. Status LED at port `0x0E`, active low, bit 2. That LED is the latency probe.
- No INT0 APU, no INT1/INT2 I2C controllers, no 82C55, no PPIDE. External interrupt pins are not brought out for general use.

Bank arithmetic under the YABIOS 64KB stride: 512KB / 64KB = 8. One stride is the system bank. Common Area 1 occupies the top 4KB of the system stride (`CBR` aimed at that RAM). The other seven strides are CP/M banks. Each loses its top 4KB under the common overlay, which matches the YAZ180 model. **Seven simultaneous CP/M applications, about 60KB logical each, before CCP/BDOS/BIOS take their share of that 60KB.**

The socket ships with RomWBW. The prototype loop replaces that image. The first kernel image is the clock block above, the LED blink, and an ASCI0 banner at 115200, so a wrong wait state is obvious before any scheduler is burned.

### YAZ180

Source: `Projects/yaz180/readme.md`, `yabios/readme.md`, `implementation_notes.md`, and the z88dk target config.

- Crystal 18.432 MHz. The CRT programs PHI = 36.864 MHz with 1 memory wait and 3 I/O waits, because 55 ns flash is the limiting part. The kernel leaves those wait states and the doubler as the CRT set them.
- Run-mode decode, as documented for the current GAL:
  - `0x00000`–`0x0BFFF` flash, 48KB, the boot half of `BANK_0`
  - `0x0C000`–`0xDFFFF` SRAM, 848KB
  - `0xE0000`–`0xEFFFF` SRAM, 64KB
  - `0xF0000`–`0xFFFFF` flash, 64KB
  - Contiguous SRAM is `0x0C000`–`0xEFFFF`, 912KB
- Internal I/O base is `0x0000` (`ICR` left at 0). On-chip registers occupy ports `0x00`–`0x3F` in the ordinary I/O space. A COM file that scans low ports can rewrite `CBAR`, `BBR`, `IL`, and the ASCI control registers. This board is more exposed than the SC131. The kernel restores `I` and re-checks `BBR` on the way back to a task. It cannot stop a hostile `out (0x39),a`.
- External devices use 16-bit I/O, so a normal 8-bit CP/M `out` does not select them:
  - `0x2000` breakpoint / single-step
  - `0x4000` 82C55, which carries PPIDE
  - `0x8000` and `0xA000` PCA9665 I2C, 68-byte hardware buffers, INT2 and INT1
  - `0xC000` Am9511A, INT0
- ASCI1 is also the ESP-01S WiFi link. A console on ASCI1 and the ESP firmware fight over the same UART. The kernel assigns ASCI1 to one client at a time.
- Owners notes already record that interrupt-driven I2C across bank switches is unfinished, and that the APU needs a hard power cycle when its reset sequence is short. Those drivers stay in `BANK_0` and stay out of the first multitasking sessions.

Documented application slots are `BANK_1` through `BANK_12`, with snapshots in the upper flash banks. That is **12 application banks** on the development machine. Two can own consoles.

## Software limits

### CP/M 2.2 is the mandatory client

A COM file is linked at `0x0100`. It finds BDOS through the jump at `0x0005` and the BIOS through the warm-boot vector at `0x0001`. It expects page zero to be writable: IOBYTE at `0x0003`, default FCB at `0x005C`, DMA at `0x0080`. It will move its stack to the top of the TPA and it will overwrite the CCP. Those behaviours fit a private image in a bank with a fixed `CBAR`. They do not fit a relocating loader. Page-relocatable MP/M PRL files are unnecessary while every bank has the same logical layout.

The CPM-IDE BDOS is one code image. Its working set (drive, user, DMA, search, staged FCB) is global in that ROM, because the ROM runs one program. Two tasks need two working sets and one code image. The disk half is also not reentrant: it walks mini-FAT globals (`fatwin`, `dir_ptr`, the volume). The nucleus never enters that half on two tasks at once. The disk thread is the single owner of FatFs, which has the same shape of global window (`fs->win`) with `FF_FS_REENTRANT` left at 0.

Console status and console input have to wait in the nucleus. A `CONST` loop in a COM file has to yield, or it owns the CPU until the next tick. Programs that touch ASCI registers instead of BDOS are outside the contract. On the YAZ180 those registers sit at ports 0–9. On the SC131 they sit at `0xC0` and up.

CPM-IDE BIOS `READ` and `WRITE` return an error. The disk path is BDOS, then FatFs. The jump table still provides warm boot and the character devices, because programs take those addresses from page zero.

DDT, SID, and any tool that rebuilds page zero or parks itself on top of the BIOS will remove the TRAP jump and the common-area entries. They are unsupported clients.

Undocumented Z80 IX/IY half-register opcodes and `SLL` trap on the Z180. The TRAP path kills that task and leaves the other banks running. A CP/M program built only from documented Z80 opcodes is the supported binary. z88dk output for `+yaz180` and `+cpm -mz180` meets that bar. Hand-written code that used the undocumented set does not.

`DI` inside a COM file stops preemption and stops ASCI service for as long as the flag stays clear. The shared BDOS disk path does not use `DI`. It enqueues a request and blocks, with interrupts left on. A directory on one console then leaves the other console’s serial ISR running. A COM file that disables interrupts and spins is still a stuck machine. The watchdog is that case.

### FreeRTOS

The Z180 port is the measured task switch for this CPU, and `tasks.c` / `queue.c` are the measured shapes for ready lists and for a blocking queue. Version 11.1.0 is the copy in `z88dk-libraries/freertos`. The AVR tree at `Arduino_FreeRTOS_Library` (11.3.3) is a different port.

Use from the port:

- `portSAVE_CONTEXT` / `portRESTORE_CONTEXT`, including `reti` on the ISR path. Add `BBR` and `I`. Place the pointer `pxCurrentTCB` in Common Area 1. TCB bodies stay in `BANK_0`. FUZIX `Kernel/cpu-z180/z180.s` (`map_kernel`, `map_proc_always`) is the pattern for the two `out0 (BBR)` sequences around that image.
- Priority ready lists, time-slicing inside a priority, and a queue that can block a task and be woken from an ISR. Those algorithms are the ones to implement in `BANK_0`. They run after `EI`, not inside the tick prologue.
- The SC131 gate (`BBR xor 0xF0`, `SP` below `0xFF00`) as the statement of the bank rule. The nucleus maps `BANK_0` and then decides. It does not link the gate.

Leave in the port: the timer task, `configMAX_PRIORITIES` of 8, `heap_3.c`, stream buffers, event groups, the PRT1 tick beside a monitor, and `diskio_hbios`. An 80cc build has rejected a naked `timer_isr` split across more than one asm block. The nucleus tick is one assembly prologue on PRT0, then the `BANK_0` decision with interrupts on. Session 4 measures that against `OVRN`.

### FUZIX

FUZIX on the Z180 uses the same 60KB/4KB split (`out0 (MMU_CBAR), 0xF0` in `Kernel/cpu-z180/z180.s`). The common 4KB holds the vector table, the bank switch, and the process udata/stack. The rest of the kernel is a bank that is mapped when the process enters the kernel. That split is already the YABIOS split. FUZIX is the proof that a 4KB common area is enough for the switch and the interrupts, provided the filesystem and the syscall implementation live in a bank.

FUZIX is a Unix kernel. It swaps, it forks, and its clock is a timesharing tick. Those policies stay out of this nucleus. The pieces to copy as patterns, not as source, are: one function to map the kernel bank, one function to map a process bank, DMA and copy helpers that take physical addresses, and an interrupt table that is 32-byte aligned in common memory.

### MP/M

MP/M II is the system that has already run this client. It presents a CP/M interface at each console, keeps one resident OS, banks the rest, and treats a console and a memory bank as different resources. A machine can have more tasks than keyboards. The XIOS is the BIOS plus the bank switch and the timer. The tick may call the dispatcher and preempt. There is still no memory protection. That residency, that split of consoles from banks, and that single dispatcher are the client architecture here. The Programmer’s Guide and the System Implementor’s Guide are the documents. URLs are in the reference section.

`Projects/yaz180/mpm21` contains an original XIOS (`xmds-xios.asm`, `xres-xios.asm`), `mpm_xios`, and `mpmldr`. That is the optional later personality. It calls the same serial queues and the same disk server as the CP/M BDOS. It does not bring a second dispatcher.

MP/M record locking and the extra BDOS function numbers wait until two CP/M consoles are solid. CP/M 3 banked BDOS is a similar shape and waits with them. The mandatory interface is CP/M 2.2 functions 0–40 plus the BIOS jump table.

### What Mach and Linux contribute

The useful Mach idea is a small nucleus and a server in another bank. On this CPU the message is the latched FCB and the 128-byte record, not a copied capability. The disk thread is that server. It runs above CP/M tasks so a finished request wakes the waiter promptly.

The useful Linux idea is a short top half and a deferred bottom half. The ASCI top half is the existing assembly in common memory: read `RDR`, store into the ring, set a wake flag, `RETI`. The bottom half wakes the task that is blocked in `CONIN`. There are no page tables and no ELF loader. The application interface is the CP/M jump at `0005h`.

## Proposed nucleus

### Memory

`CBAR` stays `0xF0` for the life of the boot.

Common Area 1 (`0xF000`–`0xFFFF`), one physical copy, mapped in every bank:

- IM2 vectors at `0xFFE0`. The nucleus PRT0 vector is `0xFFE4`.
- ASCI rings at the current sizes (ASCI0 and ASCI1 receive 256, transmit 128). Shrink ASCI0 receive only if this 4KB comes up short, using `/RTS` as the throttle.
- the switch: FreeRTOS register image, the two `out0 (BBR)` sequences, the PRT0 prologue
- `pxCurrentTCB`, the pointer. The TCB bodies stay in `BANK_0`
- the kernel stack, growing down from `0xFFDE`, with the existing canary

`BANK_0`, mapped by `BBR` when the system is entered:

- ready lists and queues, in the `tasks.c` / `list.c` / `queue.c` shape, and the TCBs
- the shared BDOS disk half
- FatFs and its sector window
- the disk server and `diskio_sd.c` or the YAZ180 diskio
- later, APU and I2C servers

Each user bank:

- the page-zero template, including `jp` at `0x0000` and at `0x0066` into the common handlers
- TPA from `0x0100`
- the CCP, reloaded on warm boot
- that task’s BDOS data block (drive, user, DMA, search, staged FCB)
- the program stack at the top of the 60KB window

A console call runs the shared stub and then waits in the nucleus, still on that task. A disk call copies the latch into a request in common memory, blocks the task, and the disk thread runs the shared BDOS disk half plus FatFs in `BANK_0`. The result is copied back after the user bank is mapped again. The disk thread is the only code that calls `f_*` or `disk_read`.

Kernel threads and CP/M tasks use the same switch. A kernel thread’s stack is in `BANK_0`. A CP/M task’s stack is in its bank. The first TCB word is SP, as the port stores it. `BBR` and `I` are the two words added beside it. The interrupt flag travels in the register image on that stack.

### Scheduling

Priorities, low number meaning low urgency. Four bands cover this machine. MP/M needed a user level and a way for the disk and the clock to get ahead of a running program. FreeRTOS’s eight levels and its timer task are more mechanism than this hardware has work for.

| Priority | Work |
| --- | --- |
| 0 | Idle. `HALT`. |
| 1 | CP/M and other user banks. Round-robin on the 256 Hz tick. |
| 2 | Disk and FatFs server. |
| 3 | A device server that must preempt the disk. Unused in the first sessions. |

A CP/M task that blocks in `CONIN` leaves the ready list. A task that polls `CONST` yields, so the other console runs. A task that computes is sliced at 256 Hz. A task that is inside a disk call is blocked on the disk thread, not spinning with the card. Other banks run while a sector is in flight. Interrupts stay enabled in the SD poll loop, so ASCI service continues between bytes.

The switch saves both register files because BDOS, the BIOS, and sccz80 all use the alternate set. The YABIOS `shadowLock` protected library code against a voluntary bank switch. Preemption needs the full save instead. After the save, the alternate set is free for the switch code, and interrupts are off until the matching restore. That satisfies the spirit of design rule 3 without pretending a COM file will take the lock.

### Serial

Both ASCI channels stay interrupt-driven, using the existing Z180 assembly. The rings stay at the sizes already built: receive 256, transmit 128, on each channel. ASCI0 flow control is `/RTS`, which that driver already drives from `CNTLA0` bit 4 at the full and empty marks. The ISR does not switch banks and does not call into `BANK_0`. A blocked `CONIN` is marked runnable from the ISR, so the wake does not wait for the tick. The peer is expected to stop when `/RTS` goes high. Session 1 records whether the console connector actually wires that pin. ASCI1 has CTS as an input and has no RTS pin, so a flood on ASCI1 is absorbed by the 256-byte ring and the 4-byte FIFO. A full ASCI1 ring drops a counted character.

The warm-boot snapshot copy changes from burst DMA to cycle-steal before a second console is live. Burst mode stops the CPU for the whole CCP+BDOS copy, and the ASCI holding register overruns on the other port. Cycle-steal costs some copy speed and keeps the serial ISR running.

### Disk

The disk thread in `BANK_0` is the only caller of FatFs. A BDOS read or write is a request that already holds the 128-byte record or the FCB. The thread calls the shared disk half, which calls `f_open`, `f_read`, `f_write`, and `f_close`. Those call `disk_read` and `disk_write`. Two tasks writing one directory are ordered by that queue. CP/M 2.2 still has no record lock, so two writers of one file can interleave records. The operational rule is one writer per file until an MP/M lock layer exists. Different letters are different directories on the same volume and share the one card.

On the SC131 the transfer under `disk_read` is the existing polled CSI/O driver, chip select at port `0x0C`. CSI/O top rate is PHI/20 (1.8432 MHz at 36.864 MHz), so a sector is a few milliseconds of byte waits. Interrupts stay on inside that wait. The YAZ180 uses its PPIDE `diskio` under the same FatFs calls. Burst DMA is not used on this path. The YAZ180 CP/M warm-boot copy still uses burst DMA today. A second live console overruns during that copy, so any image copy onto a bank moves to cycle-steal before two consoles are active.

### Other interrupts

On the YAZ180, INT0 (APU), INT1 and INT2 (PCA9665) stay on their current drivers until the two-console soak passes. When they join the nucleus, their top halves follow the ASCI rule: clear the device, record the event, `EI` or `RETI` inside the serial budget. The 68-byte PCA9665 buffer gives I2C more slack than the ASCI. The APU has no such buffer. An APU wait is a blocked task, not a poll loop inside INT0.

On the SC131 those pins are absent. The board file supplies an empty INT0/1/2.

### Board file

One structure, filled in per machine:

| Item | YAZ180 | SC131 |
| --- | --- | --- |
| PHI | 36.864 MHz | 36.864 MHz |
| Memory waits / I/O waits | 1 / 3 | 1 / 3 |
| `ICR` base | `0x00` | `0xC0` |
| Scheduler tick | PRT0, reload 7199 | PRT0, reload 7199 |
| Application banks | 12 | 7 |
| `disk_*` backend | YAZ180 PPIDE `diskio` | `diskio_sd.c` + `asm_sd_*`, select `0x0C` |
| Extra interrupts | INT0 APU, INT1/INT2 I2C | none |
| Heartbeat | existing console path | LED port `0x0E` bit 2 |
| Hostile low I/O | yes, on-chip registers at `0x00`–`0x3F` | much less, on-chip registers at `0xC0`–`0xFF` |

## Caveats that will show up as bugs

1. **Switch order.** Saving SP, writing `BBR`, then loading SP, with any `push` or `call` between the write and the load, resumes the new task on the old bank’s stack. The sequence uses registers only, in common memory.
2. **`CBAR` writes.** Leave `CBAR` at `0xF0` after the CRT has set it. A later write changes the fetch address of the next instruction.
3. **Serial budget versus priority.** ASCI is the lowest internal source. The architectural holding register is one byte, and the Z8S180 adds a 4-byte receive FIFO. The scheduler tick is PRT0. It clears the timer and executes `EI` before the ready-list walk. DMA, CSI/O, and INT0 have the same duty. The acceptance test is a flood on both ports.
4. **Burst DMA.** The CP/M warm boot stops the CPU until DMA0 finishes. A second live console overruns during that copy.
5. **`RET` versus `RETI`.** A higher ISR that returns with `RET` can leave ASCI masked. The APU ISR currently returns with `RET`.
6. **`DI` in a COM file.** Preemption and serial service both stop. The BDOS disk path blocks on the disk thread instead of holding `DI`. The watchdog covers a program that disables interrupts and never enables them.
7. **One FatFs window.** `FF_FS_REENTRANT` is 0 and `fs->win` is global. A second caller of `f_*`, including a native z88dk program linked with `ff.lib`, corrupts the volume. Native file access goes through the same disk thread.
8. **TRAP and NMI live in the bank.** The loader plants the jumps. A client that overwrites them is unprotected.
9. **`I` is not saved by the current FreeRTOS macro.** A task that writes `I` steals every later interrupt. Restore `I` in the switch.
10. **No protection.** On the YAZ180, ports `0x38`–`0x3A` are the MMU. A port scan in a COM file is enough to switch banks.
11. **Common-area budget.** The 4KB is already carrying serial buffers, APU buffers, vectors, drivers, and the system stack. Ready lists and FatFs live in `BANK_0`. Only the switch, the ISR stubs, and `pxCurrentTCB` have to be in common memory. Growing Common Area 1 means a new `CBAR` and a shorter TPA. Avoid that. If the count is short, shrink the ASCI0 receive ring and rely on `/RTS`. Leave ASCI1 at 256/128. Do the shrink only after the count, not before.
12. **`diskio_sd.c` timeouts.** The file calls `hbios()` for the card timeout. The SC131 build reads the nucleus tick instead. The `asm_sd_*` calls stay.
13. **Stack canary.** It checks the common stack, once a second. Each CP/M stack also needs a check on the way out of the task, while that `BBR` is still mapped. The check runs before the `BBR` write.
14. **Stale `__CPU_CLOCK`.** The `+scz180` header says 18432000. The preamble has already switched PHI to 36864000. The PRT reload comes from 36864000, value 7199. The ASCI divisor in `asm_asci0_init.asm` is already for 36.864 MHz.
15. **Clock doubler and `SLP`.** Idle is `HALT` on both boards. 70 ns flash on the SC131 is slower than the 55 ns part the YAZ180 was laid out for. A bad first image gets two memory waits, and the doubler stays.
16. **ASCI1 has two clients.** The ESP-01S and a CP/M TTY cannot own the port together.
17. **Shared files.** The disk thread orders requests. It does not create MP/M record locks. Two writers of one file can interleave records. Two letters are two directories on one volume.
18. **Debuggers and undocumented opcodes.** DDT/SID and undocumented Z80 opcodes are unsupported. TRAP kills the one task when the planted jump is still intact.
19. **Tick calls C with interrupts off.** The port’s `timer_isr` does this on PRT1, and the built libraries contain that function. The nucleus tick does not. PRT0 is cleared, `EI` runs, and the ready-list decision follows in `BANK_0`. Session 4 measures `OVRN`. If the walk is the cost, shorten the walk and keep the `tasks.c` shape.
20. **SC131 socket.** The DIL part is the program path. Keep one known-good device, or a file image of it, so a failed burn is a swap. The stock image is RomWBW.
21. **HBIOS disk gate.** On the hosted SC131 port the scheduler runs only when `BBR xor 0xF0` is zero and `SP` is below `0xFF00`. That gate is the theory for a disk call that switches banks under the task. The SC131 path through that gate is somewhat unstable. The nucleus keeps the theory as “map `BANK_0`, then decide” and calls `diskio_sd.c` from the disk server. It does not link the gate or `diskio_hbios`.

## Session plan

Each session ends with something that can be seen on the SC131 console or on its LED. The image for that session is programmed into the socketed DIL flash. MP/M waits until two CP/M consoles share the SD card without dropping characters. The YAZ180 is not required for sessions 1–9.

**Session 1. Clock image.**
Burn a first image from the `+scz180` clock block: `ICR` `0xC0`, one memory wait, three I/O waits, `CMR_X2`, `CCR_XTAL_X2`, PRT0 reload 7199, ASCI0 at 115200, LED toggle on port `0x0E` from the tick. Acceptance: a 115200 banner and a 1 Hz blink. If the banner is garbage, burn again with two memory waits before any other change. Record, under “Session 1 measurements”, whether `/RTS0` is wired on the console connector, the free bytes in Common Area 1, and which wait value stayed.

**Session 2. The switch.**
Place `pxCurrentTCB` in Common Area 1. The save is the FreeRTOS register image. SP stays the first TCB word. Add `BBR` and `I` where `BANK_0` can read them. Hold SP in registers, map `BANK_0`, then store SP. The ready-list decision, in the `tasks.c` shape, runs in `BANK_0`. The restore loads the next SP, `BBR`, and `I` into registers, writes `BBR`, then loads SP. Comment those two `out0 (BBR)` sites. They are the only places the scheduler writes `BBR`. Do not retune `CBAR`. Acceptance: a reviewer can point at both sequences, and at the absence of a stack operation between each `out0` and its `ld sp`.

**Session 3. Cooperative switch.**
Two banks, each printing a different character to ASCI0 when it yields through that switch. The torture loop dirties IX, IY, and both register files before the yield and checks them after. The common-stack canary still runs. Acceptance: a minute of yields with no missed register and no canary error `0x40`.

**Session 4. Preemptive tick.**
PRT0 at 256 Hz, reload 7199. The prologue clears the timer, executes `EI`, then runs the ready-list decision. Two banks spin on a counter and report it once a second. A host floods both ASCI ports at 115200. Acceptance: ten minutes, zero `OVRN` on either channel, both counters advancing. If this fails, shorten the decision and keep the `tasks.c` shape.

**Session 5. The syscall and one blocked console.**
A task in a user bank calls the common entry and blocks. The ASCI ISR wakes it. No filesystem yet. Acceptance: the task prints what was typed, and the session-4 flood still shows zero `OVRN`.

**Session 6. CPM-IDE BDOS, console only.**
Link `cpm22bdos.asm` as the shared stub. Functions 1, 2, 6, 9, 10, 11, and 12 behave as `docs/bdos.md` says. Disk functions return “not ready” until the disk thread exists. Acceptance: a tiny COM file prints a string, reads a line, and reports version `0022h`, from a bank, with interrupts on.

**Session 7. Disk server.**
Same SC131 clock as session 1. One server in `BANK_0` mounts FatFs. `diskio_sd.c` takes timeouts from the PRT tick. `asm_sd_*` is unchanged. This path does not call HBIOS. Acceptance: the server reads a named file on the volume while a flood on ASCI0 shows zero `OVRN`. `/RTS` is high while the ring is above the full mark.

**Session 8. One CP/M drive letter.**
The BDOS disk half for functions 13–24 and 33–35 calls the disk thread and FatFs, and the returns match `docs/bdos.md`. Drive A: is one directory. The per-task data block holds DMA, user, and the search cursor. Acceptance: `DIR` and a small file copy on A:, then the same flood test.

**Session 9. Two consoles, one card.**
A second bank on ASCI1, its own BDOS data, the same disk thread. `DIR` on A: and on B: (two directories). Acceptance: a long directory on one console leaves the other responsive, zero `OVRN`, and a repeated copy does not change the file size. A third bank with no console runs a counter during both `CONIN` waits.

**Session 10. MP/M decision.**
Read `mpm21/mpm_xios` against the session-2 ABI. Either write an XIOS that uses the same serial queues and the same disk mutex, or record that MP/M waits. Do not start the MP/M dispatcher. Acceptance: a written yes or no, and if yes, one MP/M process that can print to a console that CP/M is not using.

Later work, only after session 8: 1024 Hz tick, Z8S180 watchdog so a stuck `DI` resets the board, APU and PCA9665 servers at priority 3, and record locking if two tasks must write one drive. Shrinking the ASCI0 receive ring is part of the common-area count, and only if that count is short.

## Out of scope

- A Mach IPC system, Unix processes, fork, or FUZIX binary compatibility. RST `0x30` stays reserved and unused.
- Demand paging, protection domains, or growing Common Area 1.
- CP/M 3.
- Dropping the SC131 back to 18.432 MHz. The prototype clock is the doubled clock. A 70 ns part that mis-fetches gets another memory wait.
- A second FAT implementation in the image. Mini-FAT stays the test oracle in CPM-IDE. The four YAZ180 host files are not the drive model.
- Translating `ff.c`, `diskio_sd.c`, `cpm22bdos.asm`, or `asm_sd_*` into a different language.
- Adopting the FreeRTOS product (timer task, eight priorities, stream buffers, event groups, `heap_3`) as the nucleus. The register switch and the list and queue shapes stay the references.
- Merging `Arduino_FreeRTOS_Library` (AVR, 11.3.3) into this design.
- Linking the SCZ180 HBIOS scheduler gate, the ISR copy to `0xFB00`, or `diskio_hbios` as the nucleus disk path.
- Shrinking the ASCI rings before a Common Area 1 count shows a shortage.
- Supporting DDT, SID, or undocumented Z80 opcodes.

## References

External copies, so a later pass can check a claim against the document that owns it. Local trees are the working copies of the same projects.

### CPU and boards

- Z8018x Family MPU User Manual, UM0050 (September 2018). MMU, interrupt priority, PRT, ASCI, `/RTS0` polarity, CSI/O, DMA. <https://www.zilog.com/docs/z180/um0050.pdf>
- SC131 Z180 pocket computer. Prototype board, socketed flash, CSI/O SD. <https://smallcomputercentral.com/sc131-z180-pocket-computer/>
- YAZ180. APU, I2C, PPIDE, the bank plan, and the MP/M XIOS under `mpm21`. <https://github.com/feilipu/yaz180>

### CP/M and MP/M

- CP/M 2.2 manual as reprinted for Morrow, including the Interface Guide (BDOS functions, page zero, BIOS jump table). <https://www.bitsavers.org/pdf/morrow/programs/Digital_Research_CPM_2.2_Manual_Morrow_1978.pdf>
- CP/M 2.2 Alteration Guide (1979). BIOS patching and the disk parameter block. <https://bitsavers.org/pdf/digitalResearch/cpm/2.2/CPM_2.2_Alteration_Guide_1979.pdf>
- CP/M 2.2 BDOS source listing, February 1980. <https://www.bitsavers.org/pdf/digitalResearch/CPM_Listings/CPM_2.2_Listing/cpm_2.2_03_bdos.pdf>
- MP/M II Operating System Programmer’s Guide, August 1982. Processes, consoles, the CP/M interface at each terminal. <http://www.cpm.z80.de/manuals/mpm2pg.pdf> and <https://bitsavers.org/pdf/digitalResearch/mpm_II/MPM_II_Programmers_Guide_Aug82.pdf>
- MP/M II System Implementor’s Guide, August 1982. XIOS, the clock, bank switching, how a custom BIOS becomes MP/M. <https://bitsavers.org/pdf/digitalResearch/mpm_II/MPM_II_System_Implementors_Guide_Aug82.pdf>
- CPM-IDE. The CP/M 2.2 BDOS this design uses, and `docs/bdos.md`. <https://github.com/feilipu/CPM-IDE>

### FreeRTOS

- Z180 port for `+yaz180` and `+scz180`, FreeRTOS 11.1.0. The register switch, `tasks.c`, `list.c`, `queue.c`, and the SC131 HBIOS tick gate. <https://github.com/feilipu/z88dk-libraries/tree/master/freertos>
- Upstream kernel, tag V11.1.0 (22 April 2024). `tasks.c` and `queue.c` before the Z180 port. <https://github.com/FreeRTOS/FreeRTOS-Kernel/releases/tag/V11.1.0>
- Task states: running, ready, blocked, suspended. <https://freertos.org/RTOS-task-states.html>
- *Mastering the FreeRTOS Real Time Kernel*: prioritised pre-emption, time slicing, and queues. <https://www.freertos.org/media/2018/161204_Mastering_the_FreeRTOS_Real_Time_Kernel-A_Hands-On_Tutorial_Guide.pdf>

### Filesystem, Unix-shaped reference, toolchain

- ChaN FatFs. The volume this machine mounts. `FF_FS_REENTRANT` and `disk_read` / `disk_write`. <http://elm-chan.org/fsw/ff/00index_e.html>
- FatFs, disk I/O glue, and the FreeRTOS port, in one tree. <https://github.com/feilipu/z88dk-libraries>
- FUZIX. The 60KB/4KB Z180 split and `map_kernel` / `map_proc`. <https://www.fuzix.org> and <https://github.com/EtchedPixels/FUZIX/blob/master/Kernel/cpu-z180/z180.s>
- z88dk. `+scz180` and `+yaz180` CRT, ASCI, and CSI/O SD. <https://github.com/z88dk/z88dk>

## Session 1 measurements

Filled in by session 1. Left blank on purpose.

- Free bytes in Common Area 1:
- ISRs that return with `RET`:
- SC131 `/RTS0` wired to the console:
- `portSAVE_CONTEXT` extended with `BBR` / `I`:
