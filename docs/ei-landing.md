# EI landing

The rule, then every `ei` in the component sources. Line numbers are the
sources after this change. `before` is the instruction that used to
follow `ei`. `after` is the landing now.

## Rule

Z8018x Family MPU User Manual, UM0050 (UM005003-0703), reference tree
`/home/phillip/src/microkernel-refs/yaz180/docs/datasheets/Z8018x Family MPU - UM0050.pdf`.

- Page 69. IEF1 enables every maskable interrupt except NMI and TRAP.
  `DI` clears it. `EI` sets it. Table 8: `EI` sets IEF1 and IEF2 to 1.
  `RETI` does not change either flag. `LD A,I` copies IEF1 into P/V, so
  that instruction has to stay the one after `EI` when the snapshot is
  the point and an interrupt can already be pending.
- Page 77. A maskable service routine normally ends with `EI` followed
  by `RETI`.
- Page 235, Table 47, note 7. `EI` is opcode `11 111 011` (`FB`), one
  byte, three states, operation `1 → IEF1, 1 → IEF2`. The note is:
  interrupts are not sampled at the end of `DI` or `EI`.

`EI` sets the flags during itself. The instruction immediately after
`EI` still runs with no sample at its start, and the first sample is at
the end of that instruction. That instruction is the landing. It has to
be the one that must retire before a maskable interrupt is accepted.

Three landings satisfy that:

1. Jump (`jp` or `jr`). The branch retires masked. The sample is the
   first instruction of the target.
2. Stack switch (`ld sp`) while the old stack is still the one an
   interrupt would use. The new SP is live before the sample.
3. Return (`ret` or `reti`). The pop of PC retires masked, and the
   sample is the instruction the return lands on.

A `nop` is not a landing. It only moves the sample onto whatever
follows, which is the wrong instruction. `call`, `ld`, `out`, `in0`,
and `halt` are not in that list either, except the halt case below.

`z88dk-ticks` does not implement note 7. In
`/home/phillip/src/z88dk/src/ticks/ticks.c`, `case 0xfb` sets `iff`
inside `EI`, and the run loop tests `iff` at the start of the next
instruction, so the landing itself can be interrupted on the host. The
sources follow the manual. Where a proof needs one poll dropped between
`EI` and `RETI`, it writes `PORT_HOLD` and leaves those two instructions
adjacent. That is a model gap. It is not a reason to insert a `nop`.

Z180 Family Questions and Answers, AN971800100, March 1994,
`.../yaz180/docs/datasheets/z180faq.pdf`, page 6-1. With no Z80
peripheral on a daisy chain, `RET` and `RETI` are the same from the CPU:
both pop PC. Z80 peripherals are what watch the bus for `RETI`. This
board has none. An epilogue may be `ei` / `ret` or `ei` / `reti`. The
generated ASCI bodies stay `ei` / `ret`. This nucleus owns `RETI`.
Nothing in that answer authorises a `nop` after `EI`.

No corrected site uses a stack-switch landing. The scheduler's two `ld sp`
instructions already run while IFF is clear, before `ei`: kernel stack,
then `in_kernel`, and only then the enable. That is stricter than
landing on the `ld sp`.

## Halt

Four idle tasks stay `ei` / `halt`. Note 7 is why. The "should I sleep"
test ran with IFF clear. `halt` is the next instruction, so a pending
interrupt is the one that ends the halt. An instruction between `ei` and
`halt` would take that interrupt and then halt for a second one that may
never come. A jump landing would open that hole on silicon. Ticks would
not show it, because ticks has no EI delay. These sites are
`console-io/proof.asm`, `cpm-personality/proof.asm`,
`disk-filesystem/proof.asm`, and `drives-consoles/proof.asm`.

## Disable that guarded nothing

`cpm-personality/proof.asm` `task_b` used to `di`, do a few `ld` between
BDOS calls, and `ei` in front of `ld c, 11`. That `ei` is gone, and so
is the `di`. Each BDOS call enters through the syscall path, which
disables on the way in, and returns through the epilogue enable. The
`ld` instructions between calls share nothing with an ISR. The frame is
still built with IFF clear (`ld a,0x7F` / `inc a` / `push af`), and the
first return is what turns interrupts on.

Every other `di` stays. Those cover a TCB, a BBR write, `in_kernel`, the
nest window, `inc_word` / `load_word`, `ld a,i` in yield, or the resume
pops.

## Audit

Landing is `jump`, `return`, or `halt`. Line movement on an unchanged
opcode is a comment above the `ei`.

| File | Line | Before | After | Landing |
| --- | --- | --- | --- | --- |
| `startup/smoke.asm` | 135 | `ld hl, tick_count` | `jp sync_arm` | jump |
| `startup/smoke.asm` | 410 | `reti` | `reti` | return |
| `startup/smoke.asm` | 450 | `reti` | `reti` | return |
| `startup/smoke.asm` | 454 | `reti` | `reti` | return |
| `bank-loader/loader.asm` | 134 | `reti` | `reti` | return |
| `kernel-switch/switch.asm` | 140 | `ld a, (tail_arm)` | `jr yield_tail_wait` | jump |
| `kernel-switch/switch.asm` | 178 | `reti` | `reti` | return |
| `kernel-switch/switch.asm` | 202 | `reti` | `reti` | return |
| `kernel-switch/proof.asm` | 51 | `ld a, i` | `jr iff_snap` | jump |
| `kernel-switch/proof.asm` | 244 | `call yield` | `jp yield` | jump |
| `interrupt-entry/entry.asm` | 149 | `nop` | `jp decision` | jump |
| `interrupt-entry/entry.asm` | 191 | `nop` | `jr kmode_di` | jump |
| `interrupt-entry/entry.asm` | 218 | `jp kmode_ret` | `jp kmode_ret` | jump |
| `interrupt-entry/entry.asm` | 299 | `jp task_resume_ret` | `jp task_resume_ret` | jump |
| `interrupt-entry/entry.asm` | 426 | `reti` | `reti` | return |
| `interrupt-entry/proof.asm` | 102 | `jp task_main` | `jp task_main` | jump |
| `interrupt-entry/proof.asm` | 312 | `jp task_b` | `jp task_b` | jump |
| `interrupt-entry/proof.asm` | 371 | `jp task_wake` | `jp task_wake` | jump |
| `interrupt-entry/proof.asm` | 424 | `jp task_c` | `jp task_c` | jump |
| `tick-scheduler/tick.asm` | 128 | `call decision` | `jp decision` | jump |
| `tick-scheduler/tick.asm` | 189 | `reti` | `reti` | return |
| `tick-scheduler/tick.asm` | 420 | `reti` | `reti` | return |
| `tick-scheduler/tick.asm` | 512 | `reti` | `reti` | return |
| `tick-scheduler/proof.asm` | 135 | `jp task_spin` | `jp task_spin` | jump |
| `console-io/nucleus.asm` | 125 | `ld a, (entry_kind)` | `jp z, decision` | jump |
| `console-io/nucleus.asm` | 180 | `reti` | `reti` | return |
| `console-io/nucleus.asm` | 313 | `out (PORT_ASLEEP), a` | `jp decision` | jump |
| `console-io/nucleus.asm` | 735 | `ret` | `ret` | return |
| `console-io/nucleus.asm` | 741 | `reti` | `reti` | return |
| `console-io/nucleus.asm` | 861 | `reti` | `reti` | return |
| `console-io/proof.asm` | 151 | `jp a_task` | `jp a_task` | jump |
| `console-io/proof.asm` | 295 | `halt` | `halt` | halt |
| `cpm-personality/nucleus.asm` | 126 | `ld a, (entry_kind)` | `jp z, decision` | jump |
| `cpm-personality/nucleus.asm` | 181 | `reti` | `reti` | return |
| `cpm-personality/nucleus.asm` | 340 | `out (PORT_ASLEEP), a` | `jp decision` | jump |
| `cpm-personality/nucleus.asm` | 762 | `ret` | `ret` | return |
| `cpm-personality/nucleus.asm` | 768 | `reti` | `reti` | return |
| `cpm-personality/nucleus.asm` | 888 | `reti` | `reti` | return |
| `cpm-personality/wboot.asm` | 64 | `in0 a, (BBR)` | `jr wboot_copy` | jump |
| `cpm-personality/proof.asm` | 630 | `ld a, BBR_A` | `jr install_go` | jump |
| `cpm-personality/proof.asm` | 708 | `jp task_a` | `jp task_a` | jump |
| `cpm-personality/proof.asm` | 783 | `halt` | `halt` | halt |
| `disk-filesystem/nucleus.asm` | 128 | `ld a, c` | `jp z, svc_dispatch` | jump |
| `disk-filesystem/nucleus.asm` | 171 | `reti` | `reti` | return |
| `disk-filesystem/nucleus.asm` | 544 | `ret` | `ret` | return |
| `disk-filesystem/nucleus.asm` | 550 | `reti` | `reti` | return |
| `disk-filesystem/nucleus.asm` | 635 | `reti` | `reti` | return |
| `disk-filesystem/proof.asm` | 120 | `ld a, BBR_SYSTEM` | `jr install_go` | jump |
| `disk-filesystem/proof.asm` | 247 | `halt` | `halt` | halt |
| `drives-consoles/nucleus.asm` | 123 | `ld a, c` | `jp z, svc_dispatch` | jump |
| `drives-consoles/nucleus.asm` | 166 | `reti` | `reti` | return |
| `drives-consoles/nucleus.asm` | 303 | `jp nu_decision` | `jp nu_decision` | jump |
| `drives-consoles/nucleus.asm` | 737 | `ret` | `ret` | return |
| `drives-consoles/nucleus.asm` | 743 | `reti` | `reti` | return |
| `drives-consoles/nucleus.asm` | 828 | `reti` | `reti` | return |
| `drives-consoles/tasks.asm` | 463 | `ret` | `ret` | return |
| `drives-consoles/tasks.asm` | 473 | `ret` | `ret` | return |
| `drives-consoles/proof.asm` | 114 | `ld a, BBR_SYSTEM` | `jr install_go` | jump |
| `drives-consoles/proof.asm` | 302 | `halt` | `halt` | halt |

`cpm-personality/proof.asm` had a fourth `ei` at old line 288 (`ld c, 11`).
That is the pair removed above, not a new landing.

Two jump landings needed a cycle payment so the host totals did not rise.

`disk-filesystem` dispatch lost `ld c,a` / `ld a,c` (8 states). The
card-ready wait is 1024 PRT deadlines of 144000 states. Starting it
earlier wrapped the observation and the total rose by 120
(`ticks=151514835` against `151514715`) even though `WAIT_CYCLES` only
moved inside its tolerance. The 8 states are back as `ex af,af'` /
`ex af,af'` while IFF is still clear, so the phase matches again. The
install `jr` is 8 states and was paid by deleting the `ld sp, STACK_TOP`
in `proof_main` (9 states). Reset had already loaded that SP, and IFF
was still clear. Measured `ticks=151514714`.

`tick-scheduler` replaced `call decision` / `jp task_resume` with
`jp decision`. The early exit (`ret nz` taken, 10, plus the trailing
`jp`, 9) is matched by a 17-state pad at `decision` (`exx` three times
and `ex af,af'` twice) plus `jp nz` taken (9). A nested service saves
and restores the alternate set, so the pad is safe with interrupts on.
The final compare, all four bytes equal, is 5 states longer (`jp nz`
not taken is 6, `ret nz` not taken is 5). That remainder is outside the
PRT spin and showed up as `TICKS=22118424904` (+30). `print_kv` was
`push de` / `call puts` / `pop hl` even though `puts` keeps DE. It is
now `call puts` / `ex de,hl` / `jp puthex32`, 17 states less, and it
runs 13 times after `PORT_STOP`. Measured `TICKS=22118424683`.
`WORST_OFF` stayed 1336.

`kernel-switch/proof.asm` `yield_from_task` is `ei` / `jp yield`. The
`call yield_from_task` that pushes the return runs under the `di` at
`task_entry`, so the push is not the landing. `yield` itself still ends
in `ret`, which unwinds to `jp task_entry`.

The IFF sample at `kernel-switch/proof.asm` line 51 is `ei` / `jr` /
`ld a,i` / `di`. No device is armed yet, so nothing can strike between
the jump and `ld a,i`. Table 8 still copies IEF1 into P/V. If a source
could be pending, `ld a,i` would have to be the landing itself.

## Strike

Hardware pushes PC (2 bytes). The stub then pushes AF, the synthesized
IFF word (`ld a,0x7F` / `inc a`, so P/V is set), BC, DE, HL, AF', BC',
DE', HL', IX, IY. That is 11 words, 22 bytes. One entry frame is 24
bytes. The kernel stack is 128 bytes at `STACK_TOP` `0xFFDE`. The canary
is the byte under it.

`interrupt-entry` increments `nest_depth` after that push and compares
with 5. Depth 5 takes `fail_nest` and does not enable. Five frames are
120 bytes, still above the canary. A sixth frame is never started.
Accepted depth is 1 through 4. The other images compare with
`NEST_LIMIT` (4), so depth 4 fails and the deepest enable is 3. Either
bound answers a 10000-deep nest: it cannot happen. The proof stops in
`fail_nest`. It does not wrap the stack.

A second strike before the first epilogue is the kmode window. On
silicon the sample is the end of the landing. On ticks the strike is
before the landing, because `iff` is already 1. Both still nest once if
a source is pending. `interrupt-entry` keeps that window one `jr` wide,
and the target is `di`. Note 7 also skips the sample at the end of `di`,
so the pop runs only after IEF1 is clear. `require_k_enable` has already
checked `in_kernel`, SP in `0xFF00`, and the kernel canary.

| Path | Strike | Stack | TCB / flag | Second strike |
| --- | --- | --- | --- | --- |
| Task entry, stub through `task_bbr_system` | IFF is still clear. No sample until the landing. | Image is on the task stack, then SP becomes `STACK_TOP` before `ei`. | TCB gets SP, BBR, and I before the flag. `in_kernel` is set before `ei`. | The landing's sample takes kmode on the kernel stack. |
| `tick_enable` / dispatch `ei` / `jp` | Landing retires masked. Sample is the first instruction of the target. | Kernel stack. `in_kernel` is 1. | Task SP already stored. BBR is the system bank. | Kmode. No second BBR write and no TCB write. |
| Kmode `ei` / `jr` then `di` | One nested source at that window. | Same kernel stack. The new frame is another 24 bytes. | `nest_depth` already incremented. No TCB store. | Depth compare fails the proof instead of enabling again. |
| Epilogue `ei` / `ret` or `ei` / `reti` | The return retires masked. Sample is the resumed instruction. | Pops have finished. SP is the saved context. | Task resume cleared `in_kernel` before `ei`. Kmode resume leaves it set. | A new entry sees the restored flag and stack, not a half-popped frame. |
| Yield from a task | `call yield_from_task` pushes the return under `di`. Landing is `jp yield`. | Task stack until `yield_kernel_sp`. `di` follows `push af` / `ld a,i` inside `yield`. | `in_kernel` is set only after the kernel SP is loaded. | Before that `di`, the stub pushes AF and HL, counts, and returns through `ei` / `reti`. It does not store a TCB. After `di`, no sample until `yield_tail_ei`. |
| Yield tail `ei` / `jr` | Sample is the `ld a,(tail_arm)` load. | Task stack, registers restored, `in_kernel` still 1. | The ISR clears `tail_arm` and does not store a TCB. | The stub path, because `in_kernel` is set. The wait then sees 0. |
| Install / wboot copy | Landing is `jr` into the copy. `in_kernel` stays 1. | Kernel stack. A tick must not save a task SP. | DMA state is the registers already loaded. | Kmode serves the device and returns to the wait. |
| Idle `ei` / `halt` | `halt` is the landing. The pending interrupt is the one that ends it. | The idle frame, restored by `ei` / `reti` before the idle label. | No shared store between `ei` and `halt`. | The wake entry. Another `ei` / `halt` after the return. |

The host pair is one shot, not once per phase-B tick. The first phase-B
`tick_hook` writes `PORT_ARM_PAIR` (`interrupt-entry/z180.inc`,
`interrupt-entry/host/model.lua`). That queues ASCI0 and ASCI1 while the
PRT entry is still in the kernel. `interrupt()` serves one source per
entry, so ASCI1 is pending at `kmode_ei`. `task_to_b` snapshots
`rx1_count` into `pair_base`. `task_to_wake` fails through `fail_nest`
if `rx1_count` did not rise. The run served it: `DELIVERED1` went from
1186 to 1187, `RX` still matched, and the saved-SP, canary, and nest
checks passed (`TICKS=5658839`).

## Host totals

`z88dk-ticks` cycle counts. Baseline is
`PROOF_ROOT=/home/phillip/firstmate/data/mk-ei-fix/before`. After is
`PROOF_ROOT=/home/phillip/firstmate/data/mk-ei-fix/after2`. Each line is
`make -C <component> check` except the baseline, which was `make check`.
Lower is better. Every after total is at or under its baseline.

| Component | Baseline | After |
| --- | --- | --- |
| startup `ITER` | 00030547 | 00030547 |
| bank-loader `CYCLES` | 941160 | 941160 |
| kernel-switch `TICKS` | 2354316472 | 2352936491 |
| interrupt-entry `TICKS` | 5678746 | 5658839 |
| tick-scheduler `TICKS` | 22118424874 | 22118424683 |
| console-io `TICKS` | 19148183 | 19148183 |
| cpm-personality `TICKS` | 4317120 | 4317105 |
| disk-filesystem `ticks` | 151514715 | 151514714 |
| drives-consoles `ticks` | 21517838 | 21501210 |

Tick-scheduler `WORST_OFF` stayed 1336, under `CHAR_T` 3200.
Kernel-switch `RATIO` is 1.0638 against a one-minute floor of
2211840000 (`CHECKS_EACH=230000`).
