# Critical sections

Interrupts are off only while a path is in a critical process. That is
kernel switching, thread handling, or an atomic update of a buffer or
queue. If a strike cannot harm process state, interrupts stay on.
There are no interrupt levels here, only priorities, so a point is
either critical or it is not.

`EI` sets IEF1 and IEF2 during itself. UM0050 Table 47 note 7: interrupts
are not sampled at the end of `DI` or `EI`. The instruction after `EI`
always runs. The first sample is at the end of that instruction. A jump
whose only job is to reach the next instruction does not make that
sample safe. The sample is safe when the machine it interrupts is
already consistent.

Three shapes do that:

1. Return-unwind. `ei` / `ret` or `ei` / `reti`. The pop of PC finishes
   before a hardware sample. The strike lands at the resumed instruction
   with the frame gone. With no Z80 peripheral on a daisy chain, `ret`
   and `reti` both just pop PC.
2. Stack-switch-takes-effect. `ld sp` is the instruction after `EI`, so
   the new SP is live before the sample. Unused in this tree. Every
   switch also commits `in_kernel` and a register image. `ei` / `ld sp`
   alone would let a strike see the new stack with the flag or the frame
   half-done. Both `ld sp` sites run while IFF is still clear, and the
   enable comes later, after the flag matches the stack.
3. End of an atomic window. `EI` is before the last critical operation,
   so the enable takes effect after that operation. The window stays as
   short as the operation.

`z88dk-ticks` does not implement note 7. In
`/home/phillip/src/z88dk/src/ticks/ticks.c`, opcode `0xFB` sets `iff`
inside `EI`, and the run loop tests `iff` at the start of the next
instruction. The host can strike the instruction a real Z180 would
finish masked. Where that strike would tear a store or take a poll
before a publish, the committing instruction stays before `EI`. That is
one instruction longer than the hardware minimum. `PORT_HOLD` drops one
poll between `EI` and `RETI` on the epilogues that already had it. It is
not sprinkled on hot paths: a sticky suppress would eat the next
syscall's interrupt, and a hold on `inc_word` would drop a real device
poll.

The host phase shim is gone. It was alternate-register exchanges whose
only job was to hold the PRT phase of a measured wait. The card wait
now snapshots `prt_ticks` with interrupts off and compares elapsed time,
so that pad is not what keeps the 1024-tick bound. A nested service
still saves and restores the alternate set, because those registers are
live.

## What is critical

| Region | Critical because | Strike if it were enabled |
| --- | --- | --- |
| Reset through vector, PRT, and ASCI init | The table, `I`, and the devices are half-programmed. | A vector fetch hits an uninitialised slot. |
| Task entry from the stub through `task_bbr_system` | The image is on the task stack, then SP, BBR, and I are written to the TCB, then the kernel stack is loaded, then `in_kernel` is set. IFF is already clear (hardware acknowledge, or `syscall`'s `di`). | A strike before the flag is set takes the task path again and stores a kernel SP over the task. |
| `yield` from `push af` / `ld a,i` / `di` through the tail arm | Same switch: two BBR writes, both stack switches, the TCB, `in_kernel`. | A torn image or a task SP saved from the kernel stack. |
| BBR write paired with the following `ld sp` | The bank and the stack must change together. No push, call, or `ld sp` sits between `out0 (BBR)` and that `ld sp`. | An interrupt uses the old stack in the new bank, or the reverse. |
| ASCI status through data | `in0 STAT`, the RDRF test, and `in0 RDR`. A nested entry between the test and the read consumes that byte. | The outer read takes the next byte, or none. |
| PRT clear and `prt_ticks` | The TCR/TMDR pair, or the two bytes of the tick word. They run before the nucleus enable, and the ASCI driver does not enable on that path. | A second entry clears or counts twice, or tears the word. |
| Kmode pop | The frame is half-restored. | The nested image saves registers that belong to two contexts. |
| `disk_go` until `syscall` has entered | FCB and DMA bytes are staged into `disk_ctx`. | A tick runs the disk thread on a torn or unpublished request. |
| `inc_word` / `load_word` | A 16-bit ready-list or flag word. | A strike between the two bytes tears the word. |
| Console sleep arm | `sleeping`, the snapshots, and `PORT_ASLEEP` must be visible before the next poll. | The host injects the wake before the sleeper is published, and the task is lost. |
| `putc` immediate TX and TIE arm | TDRE check plus `out (TDR)`, or the read-modify-write of STAT. The ISR writes the same registers. | Double transmit, or TIE left clear while a byte is queued. |
| Idle `ei` / `halt` | Entering halt is the last step of committing to idle. | An instruction between `ei` and `halt` consumes the pending interrupt, and halt waits for another. |

Non-critical, left enabled once the flag and the stack match:

- The scheduling decision and ready-list walk. Lists are edited only on this kernel stack. Kmode does not touch a list or a TCB.
- Syscall dispatch after `in_kernel` is set. `getc` and `putc` have their own atomic updates. Kmode serves the device and does not enter the syscall.
- Install and warm-boot DMA copy, after `in_kernel` is set on the kernel stack. The ISR does not use the DMA registers. Ticks moves each byte from the states of the poll loop. The enable stays so a strike can preempt the copy.
- Measurement in `src/boot/smoke.asm` after the devices are programmed. `prt0_isr` counts, toggles the LED, and `ei` / `reti`.
- The IFF sample's surroundings, once `ld a,i` has copied IEF1 into P/V and `di` has closed it. Nothing is armed.

## Every enable

| Site | Shape | Following strike | Window |
| --- | --- | --- | --- |
| `src/boot/smoke.asm` after device init | End of boot. Next instruction is `ld hl, tick_count`, which is not critical. | `prt0_isr`, then `ei` / `reti`. | Shorter. The filler `jp sync_arm` is gone. |
| `src/boot/smoke.asm` `prt0_isr`, `asci0_isr`, `spur_isr` | Return-unwind `ei` / `reti`. | The interrupted instruction. The service finished. | Unchanged. |
| `src/boot/loader.asm` `l_ei_reti` | Return-unwind `ei` / `reti`. | The interrupted instruction. | Unchanged. |
| `tests/kernel/switch/image/switch.asm` `yield_tail_ei` | End of the switch. `in_kernel` is still 1, task stack and registers are restored, `tail_arm` is stored. Next instruction is `ld a,(tail_arm)`. | The stub. It pushes AF and HL, clears `tail_arm`, does not store a TCB or write BBR, `ei` / `reti`. The wait reads the flag again. | Shorter. The filler `jr` is gone. On the host the first load may already see 0. The loop allows that. |
| `tests/kernel/switch/image/switch.asm` `kernel_mode_isr`, `spur_isr` | Return-unwind `ei` / `reti`. | The interrupted instruction. The stub stored nothing the task depends on. | Unchanged. |
| `tests/kernel/switch/image/proof.asm` IFF sample | `ei` / `ld a,i` / `di`. Table 8 copies IEF1 into P/V, so `ld a,i` has to be the next instruction. Nothing is armed. | No source is pending. `di` closes the observation. | The filler `jr` is gone. That `jr` was the bug: a sample before `ld a,i` clears the flag the image needs. |
| `tests/kernel/switch/image/proof.asm` yield entry | `ei` / `call yield`. The call is real. On hardware it retires before the sample, so the return address is on the stack. | Nothing is pending. The tail plant is armed inside `yield`, after `di`. A host strike on the `call` hits the stub with `in_kernel` still 0. The stub does not store a TCB. | Shorter. `yield_from_task` and its `jp yield` are gone. |
| `tests/kernel/interrupt/image/entry.asm` `tick_enable` | `ei` / `jp decision`. The `jp` is the transfer. `in_kernel` is set, SP is `STACK_TOP`, TCR has been read. | Kmode on the kernel stack. No TCB write, no second BBR write. | Unchanged. The `jp` stayed because it is the branch, not a filler. |
| `tests/kernel/interrupt/image/entry.asm` `kmode_ei` | One `nop`, then `di`. The frame is complete and `nest_depth` is already counted. The pop stays disabled. | Kmode again, on the same kernel stack. `require_k_enable` has checked the flag, SP in `0xFF00`, and the kernel canary. | Shorter. `nop` is 3 states on z88dk-ticks; the old `jr` was 8. `ei` / `di` with nothing between never accepts on hardware, because `di` retires before the sample. The `nop` is the instruction that accepts the second source of the pair proof. |
| `tests/kernel/interrupt/image/entry.asm` `kmode_ei2`, `task_resume_ei` | Return-unwind `ei` / `reti`. | Hardware: the resumed instruction, frame gone. `in_kernel` stays set on the kmode path and is already clear on the task path. Host: the strike can land on `reti` itself. This image has no `PORT_HOLD`. A failed nest or a blown kernel stack is the signal to add the hold the later images already use, not a new mechanism. | Shorter. The filler `jp` to a label on the next instruction is gone. On hardware that `jp` was the shadow, so the sample was at `reti` before the pop. |
| `tests/kernel/interrupt/image/entry.asm` IFF-off resume | `reti` with no `ei`. | IFF stays clear, which is the image that was saved. | Unchanged. `xor a` / `ld (in_kernel),a` / `pop af` / `reti` on the task path. |
| `tests/kernel/interrupt/image/proof.asm` task enables | `ei` / `jp task_*`. Real transfers. `in_kernel` is clear, task stack is loaded. | Ordinary task entry. | Unchanged. |
| `tests/kernel/tick/image/tick.asm` `tick_ei` | `ei` / `jp decision`. Real transfer. Serial work does not come here. | Kmode. | Unchanged. |
| `tests/kernel/tick/image/tick.asm` `serial_serve` | No enable inside the drain. `jp task_resume`, and the epilogue is `ei` / `reti`. | The inline loop's `inc32` is four bytes. A strike in the middle tears `rx0_count` or `rx1_count`. IFF is already clear from the acknowledge, so the loop adds no `di`. | Opening a gap between bytes would need a `di` and an `ei` on every byte. Both ports deliver more than 40 bytes per tick across 153600 ticks. That added stream is why the enable stays the epilogue. |
| `tests/kernel/tick/image/tick.asm` epilogues | `out (PORT_HOLD)` / `ei` / `reti`, or `reti` when the saved IFF is clear. | The hold drops the one host poll between `ei` and `reti`. Hardware retires `reti` before the sample. | Unchanged. |
| `tests/kernel/tick/image/tick.asm` `decision` | Not an enable. The walk starts at the canary load. There is no phase pad. | Kmode saves the alternate set. | The pad is gone. The card wait does not use this image's phase. |
| `console-io` and `cpm-personality` task entry, PRT | `ei` / `jp z, decision`. The `jp` is the transfer. `in_kernel` is set and SP is the kernel stack. | Kmode, in `decision`. The timer is already clear. | No filler and no `nop`. The compare, `ei`, and the taken `jp` are the path. |
| Same, syscall | That `ei` has already run. A not-taken `jp`, the second compare, and a taken `jp` into `svc_dispatch`. | Kmode at `ld a,(svc_slot)`. Dispatch is not a buffer update. | Enabled on the way into dispatch. |
| Same, device | Falls through enabled into `call serve`, then `ei` into `decision`. The driver disables from `in0 STAT` through `in0 RDR`, enables once the byte is in L, and enables at the transmit label when the status test finds no byte. | Kmode during the ring update or the transmitter. The byte is already in a register, so this entry cannot steal that read. | A `di` around the whole of `serve` held IFF clear for longer than the host poll and added about 1100 states on the cpm proof. The off window is the status/data pair. |
| `console-io` and `cpm-personality` `conin_sleep` | `ei` / `jp decision` after `out (PORT_ASLEEP)`. | Kmode, then `decision`, which runs the wake path. | One `out` longer than `ei` / `out` / `jp`. The publish has to retire before a host poll. The `jp` is the real transfer. |
| `disk-filesystem` task entry, device | `call serve` with IFF still clear, then `ei` / `jp nu_decision`. The driver's first status read has no `di`, because the caller is already masked. It enables after `in0 RDR` and at the transmit label. The FIFO recheck disables, because that enable has opened. PRT's two port reads, and the `prt_ticks` increment, stay before the nucleus `ei`. | Kmode after the driver's `ei`, or after the nucleus `ei`. | No phase pad. `wait_ready` uses elapsed ticks, read with interrupts off. |
| `disk-filesystem` syscall | `jp` to `entry_syscall`, then `ei`, fall into `svc_dispatch`. The next instruction is the slot load. | Kmode at that load. Dispatch is not a buffer update. | No phase pad. |
| shipped-system task entry, not syscall | `call serve` with IFF clear, then `ei` / `jp nu_decision`. No entry `di`. The receive recheck disables. The drain does not enable after `in0 RDR`. The interrupt body does not enable. | Kmode after the nucleus `ei` that follows `serve`. | The `jp` is the transfer into `nu_decision`. |
| shipped-system syscall | `jp` to `entry_syscall`, then `ei`, fall into `svc_dispatch`. | Kmode at the first instruction of dispatch. | The `jp` is the transfer. It is not a filler. |
| Later-image epilogues (io-console, io-personality, storage-disk, the shipped system, and kernel-tick) | `out (PORT_HOLD)` / `ei` / `ret` or `ei` / `reti`. IFF-off frames skip the `ei`. | Return-unwind. The hold covers the host sampling `reti`. | Unchanged. |
| Install and `wboot_ei` | `wboot` begins with `di`. It switches SP, sets `in_kernel`, captures the bank, then `ei` / `call dma_copy`. Install sets `in_kernel` on the kernel stack before its `ei`. | Kmode. It must not save a task SP. | The DI window covers the stack switch. The filler `jr` sites are gone. |
| Idle `ei` / `halt` in the four proof images | End of the idle commit. `halt` is the next instruction. | The interrupt that ends this halt. | Unchanged. |
| `src/cpm/tasks.asm` `inc_word`, `load_word` | Return-unwind `ei` / `ret` after both byte operations. | The caller's next instruction. The word is whole. | Longer than `ei` before the last store, by that store. The host would tear it. No `PORT_HOLD`. |
| `putc` immediate TX and TIE arm | `di`, the `out`, `ei` / `ret`. | Return-unwind after the `out` has retired. | Longer than `ei` before the `out`, by that `out`. The host would double-transmit or lose the TIE bit. |
| `putc` buffer publish | No `di`. The byte and `TxIn` are stored, then `inc (hl)` on the count. | A strike before the `inc` still sees the old count, so it does not send the new slot. A strike after the `inc` sends the byte that is already there. | The old `di` / `inc` / `ei` / store-the-byte order is gone. That order published the count before the byte. |
| `getc` | `di` / `dec` count / load `RxOut` / `ei` / read the byte. | The ISR writes `RxIn` and refuses a store at `count >= SIZE-1`, so the slot being read stays put. `RxOut` is private to the consumer. | Longer than a lone `dec` by the pointer load. Not a stale publish. Left as shipped. |
| consoles-bank-switch receive drain | `tools/rx_order.py` deletes the `ei` the adapt script places between `in0 RDR` and the ring store. The drain is entered with IFF clear. `asci0_tx_check` and `asci1_tx_check` enable after the hardware FIFO is empty. | A nested serve in the old window stored later FIFO bytes before the byte still in L. A Ctrl-^ digit and Ctrl-^ R in one burst then relogged the bank that still owned the console. | The byte is in the ring before the enable. The transmit-label `ei` stays. |
| `tests/consoles/bank-switch/image/policy.asm` `classify` | No `ei`. `serve_port` disables, then classifies the bytes this serve stored. A nested serve increments depth and does not classify. | The lead-in walker runs with the new span stable. | `cmd_push` preserves DE. That register is the walk cursor. |
| `tests/consoles/bank-switch/image/policy.asm` `apply_ei` | `ei` / `jp apply_run`, after the queue slot is popped under `di`. | Kmode. The `jp` is the transfer into the attach or the relog. | One command per decision. |
| `tests/consoles/bank-switch/image/policy.asm` `flush_ei`, `flush_ei1` | `ei` / `jp fp_go` when `putc` reports the TX ring full. | The TX interrupt can retire one byte before the next try. | Same shape as `conout_0`. |
| `tests/consoles/bank-switch/image/policy.asm` `relog_ei` | `ei` / `ret` after the deferred or completed relog. | Return-unwind onto `nu_decision`. | No `ld sp, STACK_TOP` on this path. The kernel frame stays. |

The cpm-personality build runs `tools/rx_order.py` and `tools/tx_nest.py` before assemble. Those tools drop the enable after `in0 RDR` and the enable after each transmit check. The epilogue still enables. Before those drops, a strike during the DMA poll stacked one kernel frame on each byte. The fourth entry hit `NEST_LIMIT` 4.

The same image then passed. `FLOOD` was 6. `DMA_BYTES` stayed 123778. The tick count was 2476585.

`tests/io/personality/image/proof.asm` `task_b` no longer disables around the `ld` instructions between BDOS calls. Those loads share nothing with an ISR. Each BDOS call disables on the way in and the epilogue enables on the way out.

## Strike

Hardware pushes PC (2 bytes). The stub pushes AF, a synthesized IFF word
(`ld a,0x7F` / `inc a` sets P/V; `jp po` is taken when P/V is clear, which
is "interrupts were off"), BC, DE, HL, AF', BC', DE', HL', IX, IY. That
is 22 bytes on top of the return address. One frame is 24 bytes. The
kernel stack is 128 bytes at `STACK_TOP` `0xFFDE`. The canary is the byte
under it. Five frames are 120 bytes.

The kernel-interrupt stage and the shipped nucleus compare with 5.
Depth 5 takes `fail_nest` and does not enable.
The frozen proof images compare with `NEST_LIMIT` 4, so depth 4 fails.
A 10000-deep nest stops in `fail_nest`.
It does not wrap.

| Path | Where a strike lands | Stack | Flag and TCB |
| --- | --- | --- | --- |
| Task entry until the `in_kernel` store | Nowhere. IFF is clear. | Image on the task stack, then SP becomes `STACK_TOP` before the enable. | TCB gets SP, BBR, and I before the flag. |
| After that enable, in `decision` or `svc_dispatch` | Kmode on the kernel stack. | The kernel stack. The new frame is another 24 bytes. | No TCB store, no BBR write. `nest_depth` increments. The depth compare fails the proof instead of enabling without a bound. |
| ASCI status/data pair | Nowhere. IFF is clear from the status read through `in0 RDR`. | Kernel stack. The caller's frame is still complete. | Images that enable after `in0 RDR` hold the byte in L. The shipped system stores the byte before the enable. |
| ASCI ring update and TX, after that `ei` | Kmode. `inc (hl)` on the count is one instruction and does not tear against the consumer's `dec (hl)`. A nested publish can still interleave the pointer update. | Kernel stack, another 24-byte frame. | The measured proofs delivered every queued byte. Masking through the pointer update would lengthen the off window of every byte. That longer window is not the one that stayed within the tick ceilings. |
| PRT inside `serve` | Nowhere until the nucleus `ei` after `serve`. | Kernel stack. | The clear or `prt_ticks` finishes first. |
| Kmode `ei` / `nop` / `di` | One nested source, then `di` starts the pop. | Same kernel stack. | `nest_depth` already counted. The pop runs with IFF clear. |
| Epilogue `ei` / `ret` or `ei` / `reti` | The resumed instruction, after the pop, on hardware. On the host, `PORT_HOLD` drops the poll that would otherwise land on `reti`. The kernel-interrupt stage has no hold. | The saved context. The frame is gone once `reti` retires. | Task resume cleared `in_kernel` before `ei`. Kmode resume leaves it set. |
| Yield before `di` | The stub, if anything is pending. The proof arms the plant only after `di`. | Task stack. | The stub does not store a TCB. |
| Yield tail | The stub, because `in_kernel` is still 1. | Task stack, registers restored. | The stub clears `tail_arm` and returns. The wait then sees 0. |
| Install / wboot copy | Kmode. | Kernel stack. | Must not save a task SP. DMA registers are not the ISR's. |
| `disk_go` | Nowhere until `syscall` has published and the kernel has enabled. | The caller's stack, then the ordinary syscall entry. | `disk_ctx` is complete before the disk thread can run. |
| Idle `ei` / `halt` | The interrupt that ends this halt. | The idle frame. | No shared store between `ei` and `halt`. |
| `putc` buffer `inc` | Before the `inc`, the old count. After it, the new byte. | The caller's stack. | `TxIn` already points past the stored byte. |

The host pair in the kernel-interrupt stage is one shot. The first phase-B
`tick_hook` writes `PORT_ARM_PAIR`. That queues ASCI0 and ASCI1 while the
PRT entry is still in the kernel. `interrupt()` returns one vector per
poll. The second source has to be served (`rx1_count` above `pair_base`)
or `task_to_wake` fails. The `nop` is that window. `nest_max` stays 2.

## Filler jumps removed

These jumped to the next instruction so a sample would fall on a label.
They did not change which state a strike observed. They are gone.

- `src/boot/smoke.asm` `jp sync_arm`
- `tests/kernel/switch/image/switch.asm` `jr yield_tail_wait`
- `tests/kernel/switch/image/proof.asm` `jr iff_snap` and `yield_from_task` / `jp yield`
- `tests/kernel/interrupt/image/entry.asm` `jr kmode_di`, `jp kmode_ret`, `jp task_resume_ret`
- `tests/io/personality/image/wboot.asm` `jr wboot_copy`
- the io-personality, storage-disk, and shipped-system proofs `jr install_go`

Real transfers that stay: `ei` / `jp z, decision`, `ei` / `jp decision`
after a published sleeper, `ei` / `jp nu_decision`, `ei` / `jp task_*`,
`ei` / `call yield`, `ei` / `halt`, `ei` / `ret`, `ei` / `reti`,
`ei` / `ld a,i`. `console-io` and `cpm-personality` take `jp z, decision`
for PRT. Their syscall and device paths fall through that `ei` and
branch with a real `jp`. There is no `nop` and no jump to the next
instruction.

## Host totals

Baseline is commit `43b23b9` (the previous enable change), measured in
`docs/ei-landing.md` as it stood at that commit. Lower is better. The
after column is `PROOF_ROOT=/home/phillip/firstmate/data/mk-critical-audit`,
each line `make -C <component> check`.

| Component | Baseline | After |
| --- | --- | --- |
| startup `ITER` | 00030547 | 00030547 |
| bank-loader `CYCLES` | 941160 | 941160 |
| kernel-switch `TICKS` | 2352936491 | 2345116458 |
| interrupt-entry `TICKS` | 5658839 | 5642843 |
| tick-scheduler `TICKS` | 22118424683 | 22118424683 |
| console-io `TICKS` | 19148183 | 19103130 |
| cpm-personality `TICKS` | 4317105 | 4287609 |
| disk-filesystem `ticks` | 151514714 | 151514499 |
| drives-consoles `ticks` | 21501210 | 21329252 |

The after column is that audit, not the current images. Later edits removed the phase pads, made the card wait compare elapsed ticks, and added a COM that ends at `jp 0`. z88dk-ticks zeroes its counter when PC returns to the start address, so the drives banner's last number is only the tail after that jump. `MAX_CYCLES` in the drives host-io file is the host duration. Current totals are the `ticks=` lines from `make check`.

`tick-scheduler` was not simulated again. The figure is the run of this image (`WORST_OFF=1336`). The old phrase check exited 2; a static recheck of that same `proof.bin` passed. cpm `FLOOD` is 20 against 29 at the baseline, and `DELIVERED0`/`DELIVERED1` are 24/20 against 33/29. `CHAR0_T` is 3200, and the tick delta is about nine of those periods: the DMA-on window got shorter because fewer polls landed while IFF was clear. Every byte that was queued was delivered (`24 = 20 flood + 3 line + 1` from `PORT_ONE`, `20 = flood`). Echo is 16 bytes and `DMA_BYTES` is 123778, the same as the baseline. The checker requires `FLOOD >= 4`.
