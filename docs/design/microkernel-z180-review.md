# Z180 microkernel design — adjudicated review (two lanes)

- **Input:** `microkernel-z180-design.md` (session-0 plan, 504 lines) at commit `7987b25`.
- **Method:** two independent adversarial lanes, no coordination. Lane 1 (fast) checked the local trees plus UM0050 and the Zilog Z180 Q&A via the search index, and the SC131 product page. Lane 2 (thorough) checked every cited local tree from scratch but had no UM0050 and no board manuals, and said so section by section.
- **Lane reports (private working papers):** firstmate `data/microkernel-r-deepseek/report.md`, `data/microkernel-r-muse/report.md`.
- **Adjudication rule used throughout:** a claim checked against a primary source outranks a claim checked against memory or marked unverifiable. Where the lanes disagree, the evidence is named and the winner is stated. Open items say what would close them.

## Withdrawal (2026-12-05)

The product targets are the Small Computer Workshop boards in `docs/architecture/targets.md`. YAZ180 is not a target. Finding 11 no longer selects an undoubled clock. The image always writes the doubler. A 20 MHz part is not burned. Finding 12 records an older BIOS drive count. That count is not a product plan.

## Verdict

The plan is sound and unusually honest about its hazards. Both lanes confirm the checkable core: MMU model, bank arithmetic, PRT reloads (7199/1799 exact), vector addresses, ASCI serial behavior, the FreeRTOS port facts, the FatFs configuration, and the CP/M 2.2 return contract. Nothing repudiates the architecture: banked CP/M, one dispatcher, one disk owner, the FreeRTOS-derived switch.

The lanes converge on four corrections before code and one blocking artifact, and lane 1 adds three structural gaps lane 2 missed. None requires rethinking the machine — all are paper-and-proof fixes, ordered below.

## Agreed findings (both lanes, adopt as stated)

1. **SD timeout units are wrong by ~5×, and one wait loop has no timeout at all.** The driver counts 20 ms ticks; the kernel tick is 3.9 ms, so every card timeout fires five times early. Worse, the card-ready wait loops forever — a pulled card hangs the disk thread instead of erroring. Fix: rescale every timeout, bound the ready wait, define the card-removed error path. (Lane 1 FAT-5/MISS-8, lane 2 R12.)
2. **No watchdog hardware is named, and the plan leans on it five times.** There is no on-chip watchdog in the Z180 feature set, and a stuck machine stops the timer a timer-watchdog would need. Until a supervisor chip is confirmed on the bench, the honest statement is "a stuck machine needs the reset button." (Lane 1 MISS-6, lane 2 R21.)
3. **The numbered bank map does not exist.** Nowhere is it written which value goes in which register on which board (e.g. system bank base, common-area pointer). The switch step cannot be built from the document as written. First artifact of the next session. (Lane 1 MMU-11/MISS-15, lane 2 M1.)
4. **The shared-BDOS / per-task-data split is asserted, not designed.** The stub uses absolute addresses for a ~450-byte working set; sharing one code image across banks needs either indirect addressing throughout or a per-bank copy (the smaller step). Same for the user-bank layout: the program, its stack, the CCP, and the per-task block all share 60 KB with no drawn map. (Lane 1 CPM-9/CPM-10/MISS-3/MISS-5, lane 2 coherent.)
5. **State the interrupt-table invariant in numbers** (`I`/`IL` values that place the table where the plan says), verify it after boot, and name the flag the serial ISR sets to wake a blocked task plus the code that consumes it — otherwise a wakeup can be lost between "marked" and "decided." (Lane 1 INT-5/MISS-9, lane 2 R20/R24/M3.)

## Disagreements, resolved

6. **`RET` vs `RETI` — lane 1 wins.** The document's universal "`RETI` everywhere, `ret` leaves the chain stuck" rule is wrong for this machine: Zilog's own Q&A says `RET` is acceptable for on-chip sources when no Z80 peripherals use the daisy chain. The existing `ei; ret` serial and APU endings are correct, not bugs. Practical effect: delete the framed Session-1 "chain stuck" check; keep the existing ISRs as they are. Lane 2's caution (keep `RETI` as the safe superset) is harmless but unnecessary — either ending works. (Lane 1 INT-10/INT-11, lane 2 R8/R7.)
7. **The stock SC131 startup block contradicts the memory model — lane 1 wins (lane 2 missed it).** The document's 60 KB-bank / 4 KB-common arithmetic needs one register value; the stock `+scz180` startup block programs a different one (8 KB common / 56 KB bank). Burning session 1 "from the stock block" silently invalidates every bank number in the plan. Fix: write a custom startup block with the document's values, or redo the arithmetic. This is the highest-value catch of the review. (Lane 1 MISS-4.)
8. **Nested interrupts have no entry path — lane 1 wins (lane 2 missed it).** The design enables interrupts before the scheduling decision, but the switch code assumes it interrupted a task. A serial interrupt landing mid-decision would save a kernel stack pointer over the task's and reset the stack — corrupting the task. Fix: a kernel-mode entry path (already in the kernel → push, serve, return, touch nothing), plus a test that deliberately fires a serial interrupt inside the decision. The "nesting is out of scope" sentence must go: the design itself puts nesting in scope. Severity: highest correctness risk in the plan. (Lane 1 MISS-1.)
9. **The SC131 startup copy is a missing session — lane 1 wins (lane 2 missed it).** Session 1 runs from flash; session 2 needs the system bank in RAM; nothing copies it there, and the copy is non-trivial (source and destination are never visible in the same window — it needs the DMA engine or a bounce buffer, plus checksums). Insert it as its own session before any scheduler work. (Lane 1 MISS-2.)
10. **The disk-half swap is a rewrite, not a label swap — lane 1 wins on evidence.** Lane 2 verified the function labels exist; lane 1 showed function-by-function that a file API does not supply directory search, wildcards, extents, allocation maps, or rename/delete semantics. Recommendation adopted: prove the nucleus with the existing proven disk code first, and port to the single-volume filesystem only if that requirement holds firm. This is the largest work item in the plan and was budgeted as the smallest. (Lane 1 MISS-7, lane 2 R16.)
11. **Clock speed — lane 1's caution adopted.** 36.864 MHz is above the catalogue rating, and the board may be fitted with a 20 MHz-rated part. Session 1 already re-validates the clock on hardware; added requirement: read the part marking first, and do not double the clock on a 20 MHz part. (Lane 1 PRT-8/MISS-14, lane 2 R22.)
12. **Drive-model number (`_cpm_disks = 4`) — lane 1 wins.** The local tree says 16; the cited board file is absent. Drop the number or cite the source. (Lane 1 CPM-8, lane 2 R15-context.)
13. **Serial control-line wording — lane 2's correction withdrawn.** Lane 1 quotes the manual: the bit behavior is as the document states. No change. (Lane 1 SER-2, lane 2 R5.)
14. **One disk-description field (extent handling for 2 KB blocks) — open.** Lane 2 recalls a rulebook requirement the field may violate; lane 1 confirmed the field is present but not whether it is correct. Check it against the Alteration Guide before the drive-letter session; if the rulebook disagrees, either set the field or document why the synthetic layout is safe. Medium-low. (Lane 2 R15, lane 1 CPM-6.)

## Implementation path (adjudicated)

Principle both lanes share: smallest correct step first, prove clock → serial → switch → preemption → console → drives, bench-verify every silicon fact at first touch, no library rewrites.

0. **Bench inventory, no code.** Record part markings (CPU speed grade, flash speed, oscillator), serial cable wiring (is the modem-control line connected?), card on hand. Go/no-go on the doubled clock. (Lane 1 step 0.)
1. **Removed.** The image that halted after a banner is not in this tree. Sector 0 is `src/boot/bootrom.asm`. The custom startup block (fix 7) stays in that file and in the loader.
2. **Bank loader.** Flash→RAM copy of system and app images via DMA or bounce buffer, checksummed, executed from RAM twice across power cycles. (Fix 9.)
3. **Register switch, cooperative.** Both register files, index registers, interrupt flag, bank register and table register saved per task; torture loop over a minute; deliberate interrupt during the switch tail. (Both lanes' sessions 2–3.)
4. **Kernel-mode interrupt entry.** Fix 8 plus the lost-wakeup test (byte arrives inside the block window, a thousand iterations). Highest-risk proof; do not proceed on a green flood alone.
5. **Preemptive tick + two-port flood.** Ten minutes, zero overruns, both counters advance, worst interrupts-off interval measured. Pre-authorized fallback if it fails: fewer ready lists, same shapes — no redesign pause. (Both lanes' session 4.)
6. **Blocking console, no filesystem.** Common entry, task blocks, serial wakes it; `CONST` yields. (Both lanes' session 5.)
7. **Console personality.** Shared stub with the drawn bank map (fix 4); test program moves its stack to the top; two tasks keep independent state; warm-boot copy moves to cycle-steal here (it owns the DMA-mode change both lanes left homeless). (Both lanes' session 6 + lane 1 MISS-12/23.)
8. **Disk server, proven backend first.** One owner, mount, named read under flood, timeout units proven with a measured 4-second timeout, card-pull returns a defined error. (Fix 1 + lane 1 step 8.)
9. **One drive letter, then two consoles.** Directory operations, stable repeated copies, background task stays responsive, spawn-too-big fails with a defined refusal. (Both lanes' sessions 8–9.)
10. **Defer:** second personality decision, 1 kHz tick (note: it re-opens every timeout and delay, not a one-line change), external watchdog scope, device servers, record locking, ring shrink, undocumented-opcode support.

Prove first, in order: (1) doubled clock at chosen waits, (2) serial survival baseline before the tick exists, (3) the two bank-switch sequences, (4) kernel-mode entry, (5) tick + flood. Any failure in 1–5 stops the line; nothing above builds on an unproven nucleus.

## What changed in the document's plan

- Three insertions: bench inventory (0), bank loader (2), kernel-mode entry (4).
- One substitution: custom startup block for the stock one (fix 7).
- One reorder: proven disk backend before the filesystem port (fix 10).
- One deletion: the "chain stuck" framing of the APU/serial endings (fix 6).
- Five paper fixes before code: timeout rescale + bounded wait (1), watchdog honesty (2), bank map (3), shared-stub design + bank map drawing (4), table-register invariant + wakeup flag (5), plus the open extent-field check (14).

## Verification against the updated design (2026-11-30)

A third pass checked this review's 14 items against the updated design (742 lines, working tree). Verdict: 13 addressed in substance, 1 deliberately half-open, plus 5 new findings below. Detail: verifier's per-item table (private working paper).

Addressed: 1 (timeouts rescaled, ready-wait bounded — error constant still unnamed, Increment 8 detail), 2 (no on-chip watchdog; reset button stated), 4 (611-byte working set itemised, per-bank copy chosen, bank map drawn), 5 (table values explicit, wake flags named, thousand-iteration test — consumer is protocol, not a symbol), 6 (universal rule withdrawn, existing endings kept), 7 (stock values recorded, custom block, stock block out of scope), 8 (design right — see N1), 9 (loader increment with checksum + power-cycle test), 10 (proven backend first, port conditional), 11 (part-marking gate, no doubler on 20 MHz parts), 12 (both counts cited; YAZ180 half points at an absent tree), 13 (wording confirmed, no change), 14 (extent field closed via the local secondary source; rulebook table not quoted directly).

Half-open: 3 — prototype board fully numbered; later board's numbers explicitly deferred (accepted deferral unless the GAL decode is written).

New findings from the update (design-doc fixes, not review changes):

- **N1 (critical): enable-interrupts before the kernel flag is set.** Three places describe clear-timer → enable → set-flag → decide. A serial byte in the gap takes the task-entry path and corrupts the task pointer — the exact hazard item 8 closed. Fix: load kernel stack + set flag before enabling; add a test firing the interrupt between timer-clear and enable.
- **N2 (high): system bank register set while the fetch is still in flash.** Code that runs from flash and then writes the RAM bank value fetches the next instruction from RAM and leaves the flash. Fix: keep the reset value until the copy is in RAM. The loader writes the system value after the checksum, before the jump. The seated cold boot does not copy sector 0. It stays at `BBR` 0. `burn_enter` copies the sector into SRAM before it writes `BBR` `0x80`.
- **N3 (medium): later-board wait-state claim regressed.** Now states 1 memory / 2 I/O waits for the boot preamble; prior draft and available source say 1/3. Reconcile against the cited board-tree file or restore.
- **N4 (low): wrong review filename** in the design front matter (one word off — breaks the cross-reference).
- **N5 (low): "consumed" overstates the wakeup recheck** — the flag persists and the next decision wakes; a delay, not a loss.

Status: the design update is a genuine response, not cosmetic — but not final until N1 and N2 are corrected. No redesign implied.
