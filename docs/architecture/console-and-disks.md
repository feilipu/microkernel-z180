# Console switch, drive map, and one-bank relog

This page records the bank-switch proof in `tests/consoles/bank-switch/`. It is not the product kernel and it is not the yash file. The product moves a port with Ctrl-[ and Ctrl-]. Byte `0x1E` is not a product key. There is no `con` command. In the yash file, bank 7 is `BBR` `0x80`. The procedure of the nucleus is `docs/architecture/method-of-operation.md`.

Seven application banks (`BANK_SLOTS`, `tests/consoles/bank-switch/image/z180.inc:206`). Bank `n` is `BBR` `0x90 + (n - 1) * 0x10` (`index_bbr`, `tests/consoles/bank-switch/image/policy.asm:796–803`). Digit `1` is `0x90`. Digit `7` is `0xF0`. This image installs the system bank and banks 1–3. Banks 4–7 have an entry word of zero (`tests/consoles/bank-switch/image/policy.asm:838–845`).

## Switching consoles

Ctrl-[ (`0x1B`) moves the port that received the key to the next lower started client. Ctrl-] (`0x1D`) moves it to the next higher started client. The shell is in that ring. A client that has not been started is skipped. The key is not delivered. With no other started client, the port stays.

The shell may hold neither port. A step back onto the shell prints `Returned` and the prompt. ASCI0 starts on the shell. ASCI1 starts unbound. A task keeps one port. The lamp is on for the shell and off for a client.

There is no `con` command and no lead-in byte. Byte `0x1E` is not a switch on the product or on the yash shell. `xget` still stores `0x1B` and `0x1D` as file data.

![The port moves with Ctrl-[ and Ctrl-]. The lower band is the host proof drive row.](../diagrams/console-switch.svg)

The lines below are the host proof image. That image is not the product. Its private prefix byte is `0x1E` (`SW_PREFIX`, `tests/consoles/bank-switch/image/z180.inc:207–208`). The next byte is the command (`tests/consoles/bank-switch/image/policy.asm:31–35`). Do not type that prefix on the board.

| Second byte | What the proof image does |
| --- | --- |
| `1`–`3` | Attach this serial port to that bank. |
| `4`–`7` | Consume the pair. The entry word is zero, so the console stays (`apply_run`, `tests/consoles/bank-switch/image/policy.asm:277–285`). |
| `R` | Relog the bank currently attached to this port. |
| `8` or `9` | Consume the pair. The guest does not see it. |
| a second `0x1E` | Deliver one prefix byte to the guest. |
| anything else | Deliver the prefix, then that byte. |

A digit alone is not a command. CCP line editing already uses `0x01`–`0x08` (`tests/consoles/bank-switch/image/policy.asm:34–35`). The proof image takes the prefix before the guest ring.

`serve_port` runs the generated ASCI receive body, then `classify` walks only the bytes that serve stored (`tests/consoles/bank-switch/image/policy.asm:43–87`, `tests/consoles/bank-switch/image/policy.asm:91`). A command is queued (`cmd_push`, four slots) and removed from the ring (`feed`, `tests/consoles/bank-switch/image/policy.asm:149–199`). The guest program does not have to call `CONIN`. A computing loop can be switched away on the next decision. `cmd_push` keeps the classify cursor in `DE` (`tests/consoles/bank-switch/image/policy.asm:226–245`). The decision applies one queued command (`apply_pend`, `tests/consoles/bank-switch/image/policy.asm:265–275`). A switch is applied before a relog that was typed after it, because the queue is first in, first out.

The receive drain stays disabled from `in0` of the data register until every new FIFO byte is in the ring. `tools/rx_order.py` removes the `ei` the generated driver places between that `in0` and the store. A burst of `0x1E`, `3`, `0x1E`, `R` stays in the order it was typed. The enable sites that remain are `docs/architecture/ei-landing.md`.

One console belongs to one bank. `cons_attach` starts as ASCI0 on bank 1 (`BBR 0x90`) and ASCI1 on nobody (`tests/consoles/bank-switch/image/nucleus.asm:1237–1240`). `bank_cons` is the reverse map. Attaching a bank that already owns the other port detaches that port first (`attach_port`, `tests/consoles/bank-switch/image/policy.asm:314–354`). Selecting the bank that already owns this port does nothing.

What the task is doing when its console leaves:

| Task state | While the console is gone |
| --- | --- |
| Computing, `READY` | Stays `READY`. The scheduler keeps running it. |
| `CONOUT` | Up to 16 bytes sit in that bank's slot at `OUT_BASE` (`0x0240`, stride 22, `tests/consoles/bank-switch/image/z180.inc:192–204`). The 17th byte is the in-flight byte and the task blocks. A further `CONOUT` while that flag is set fails the call. |
| `CONIN` | The port's wait arm is cleared. The task is parked (`OUT_FLAG_CONIN`) and stays blocked. Keystrokes that arrive after the detach belong to the bank that now owns the port. |
| `CONST` | Returns 0 and yields (`sys_const`, `tests/consoles/bank-switch/image/nucleus.asm:373–399`). BDOS checks the console before each printed character, so a detached printing program yields inside that check and still queues its character when the check returns. |

Coming back flushes the 16 buffered bytes, then the in-flight byte, then wakes that `CONOUT` (`flush_bank`, `flush_putc`, `tests/consoles/bank-switch/image/policy.asm:519–554`). `flush_n` counts flushed bytes for bank 1. A parked `CONIN` is armed again after the flush, and only if the ring still has a byte is the wake flag set (`tests/consoles/bank-switch/image/policy.asm:472–500`). Bytes typed while the bank was away are not replayed. They were delivered to the bank that held the port.

The host proof sends `0x1E` then `2` after four `A` bytes, waits until bank 2 has printed, sends `0x1E` then `1`, and requires bank 1's counter to have moved while the console was away. The banner line `F=` is how many of those saved `A` bytes the flush sent. The line after it is `PASS`.

Under ticks DMA the flush sends 3 saved `A` bytes. Four `A` bytes are already on the wire when the away event is posted. The fourth `CONOUT` has not stored its count, so that byte is not in the detach slot. The wire still carries all 32 `A` bytes.

## Drive letters

One disk thread is the only caller of mini-FAT (`tests/consoles/bank-switch/image/disk.asm:28–36`). One FAT volume. CP/M 2.2 has no record lock. The operational rule is one writer per file until an MP/M lock layer exists (`tests/consoles/bank-switch/image/disk.asm:35`, `tests/consoles/bank-switch/image/disk.asm:261–265`).

`_cpm_dir_sclust` is one 16-entry table. A letter's entry is the directory cluster that letter opens. Zero means the letter is not mounted. Before every `rom_go`, `drives_install` copies the calling bank's row of `drive_map` into that table (`tests/consoles/bank-switch/image/disk.asm:261–295`). Sharing is two banks naming the same cluster. Isolation is two banks naming different clusters, or one of them naming zero.

The map this **bank-switch test image** installs (`tests/consoles/bank-switch/image/disk.asm:297–304`):

| Bank | `BBR` | A: | B: | C: | D:–P: |
| --- | --- | --- | --- | --- | --- |
| 1 | `0x90` | cluster 2 | unmounted | cluster 10 | unmounted |
| 2 | `0xA0` | cluster 2 | unmounted | cluster 9 | unmounted |
| 3 | `0xB0` | cluster 2 | unmounted | unmounted | unmounted |
| 4–7 | `0xC0`–`0xF0` | unmounted | unmounted | unmounted | unmounted |

This table is not the shipped map. `src/disk/disk.asm` rows are: bank A and bank B share A: (cluster 2) and B: (cluster 6); bank A's private C: is 9 and bank B's is 10; bank A mounts D:–P: (clusters 11–23); bank B leaves P: unmounted; bank C keeps A: and its own C: (10) with no B:; the spare row mounts nothing. Do not apply the table above to `src/`.

In the test image, banks 1, 2, and 3 share A:. Bank 1's C: and bank 2's C: are different empty directories. Bank 3 keeps A: so the program that runs after a relog can open the fixture file on that letter. `disk_letters` writes cluster 2 on A: and cluster 6 on B: once, at mount, and checks that cluster 2 starts with `H`, cluster 6 starts with `O`, and clusters 9 and 10 start empty (`tests/consoles/bank-switch/image/disk.asm:163–210`). That write only checks the volume. The next request replaces the table from `drive_map`, so B: is unmounted for the banks above.

The test image's one-writer table is four slots (`OW_N`, `OW_SZ` 14). The shipped table is eight slots. The key is the directory cluster plus the 11-byte name. The owner is the bank's `BBR`.

| BDOS function | Rule |
| --- | --- |
| 15 open, 20 read | Do not claim. A second bank may read a file another bank is writing. The write updates the directory size before close. |
| 21, 22, 34 | Take the slot (`ow_take`). The same bank may take it again. |
| 23 rename | Refuse when another bank holds either name (`ow_rename_go`); otherwise run the ROM and move this bank's claim from the old name to the new one. A refused rename keeps the old claim because the file still has the old name. |
| 30 attributes | Refuse when another bank holds the name (`ow_other`); the call does not take or release a claim. |
| 16 close | Release this bank's slot (`ow_release`). |
| 19 erase | Refuse when another bank holds the name (`ow_other`), otherwise release. |
| `FN_KILL` | Record the dead bank's `BBR` (`reap_add`); the disk thread releases its claims (`disk_reap`, `ow_release_bank`) before the next request. |

A miss, an unmounted letter, or a full table denies the call. The status word is `0x00FF` and `rom_go` does not run (`tests/consoles/bank-switch/image/disk.asm:106–116`). The per-bank stub returns that low byte as `A = 0xFF`. Close uses the FCB the write updated. Rebuilding the FCB zeroes the record count, and function 16 then stores an empty directory entry over the file (`tests/consoles/bank-switch/image/tasks.asm:78–81`).

The host proof holds SHARE.TXT on the shared A: from bank 1, lets bank 2 read the record and refuse a write, lets bank 2 create OTHER.TXT on that same A: and SHARE.TXT on its private C:, and requires bank 1's search of C: to miss.

## Relog one bank

`0x1E` then `R` on a port restarts the bank attached to that port (`apply_relog`, `tests/consoles/bank-switch/image/policy.asm:291–312`). It is not `FN_KILL`. An entry word of zero refuses. The nucleus, the disk thread, and the other banks stay as they are (`tests/consoles/bank-switch/image/policy.asm:640–641`).

Under the disabled interrupt, `relog_now` defers when that bank's TCB is `disk_waiter` or still sits in `q_waiters` (`tests/consoles/bank-switch/image/policy.asm:642–680`). One deferred relog is stored. `sys_done` calls `relog_deferred` after it has woken the waiter and cleared `disk_waiter` (`tests/consoles/bank-switch/image/nucleus.asm:352–373`). `dequeue_waiter` zeroes the queue slot when it copies the TCB out (`tests/consoles/bank-switch/image/nucleus.asm:1101–1125`). A stale slot would defer every later relog of a bank that had used the disk.

The rebuild (`tests/consoles/bank-switch/image/policy.asm:706–769`):

1. If the task is `READY`, remove it from the ready list.
2. Clear that bank's console slot and disarm a wait that names its TCB.
3. `ow_release_bank` drops write claims owned by that `BBR`.
4. `plant_page0` writes page zero into the bank. It leaves `BBR` on that bank.
5. Zero from `bdos_line` through the byte before `disk_ctx_end`, then set `bdos_dma` to `0x0080`. The common canary and the other banks are outside that span.
6. Restore `BBR` to the system bank. `build_frame` plants the bank's entry with the stack at `CCP_ORG`. This path does not load `SP` with the kernel stack.
7. Clear the syscall slot, mark the task `READY`, insert it on the user list, and write `PORT_EVT` as `0x80` plus the bank number (`1`–`7`).

`c_life` lives in common. Relog does not clear it, so the second entry of the proof's wedged bank does not smash page zero again (`tests/consoles/bank-switch/image/tasks.asm:259–277`). The wedge stores `0` at `0x0005` and `0xFF` in `bdos_drive`, then yields. The yield keeps the bank runnable and leaves the rest of the tick for the other banks. The second life requires `0x0005 = 0xC3` and a drive byte of zero, then reads the fixture on A:.

The host proof sends `0x1E` then `3`, then `0x1E` then `R`, as one burst after the console is back on bank 1 and the disk work has published its mark. `RELOG_BANK` must be `0x83`. Bank 1 then reads the fixture and the shared file again and prints `PASS`.

## Roam: drop to shell, start a guest, attach

This is the operator path proved in `tests/consoles/roam/`. The shell bank runs a roam shell instead of an interactive line editor: on attach it prints `ROAM> `, issues `FN_START` with `0xFF` (first free bank), and reports `START 5`. The started guest prints 32 `G` bytes, then reports `PASS` and stops the machine.

| Second byte | What the console path does |
| --- | --- |
| `S` | Drop this port to the shell bank (`apply_shell`). The shell is an ordinary bank, so attach runs the same path as a digit. |
| `4`–`7` | Attach this serial port to that bank. The entry word must be non-zero: `sys_start` publishes the guest's entry (`tests/consoles/roam/image/policy.asm`), so a start followed by that digit attaches. Banks without a program still refuse. |
| `1`–`3` | Attach this serial port to that bank (the counter printers and the parked bank). |

The roam image uses the same private prefix, `0x1E`. That byte is not a key on the product or on the yash shell. The proof takes the pair before the guest ring.

Three details the roam proof established beyond the bank-switch shape:

- `sys_start` restores the system bank after `plant_page0` before reading `sw_index` again, publishes the guest entry so a later digit can attach, and stamps the new TCB `PRIO_USER` so a later wake rejoins the user list instead of the idle list.
- `cl_fin` consumes the classified span instead of rewinding it: the receive count is recomputed as receive-pointer minus read-pointer each pass, and a held lead-in stays in the hold state rather than being re-fed as a second byte. Rewinding re-presents a lead-in to itself, which desynchronises the pair machine and loses commands.
- Detached output still buffers (16 bytes plus the waiter) and the reattach flush still wakes the writer. The guest's first 16 `G` bytes flush on attach; the 17th wakes it; it prints the remaining 15, reports `PASS`, and stops.

The host proof roams `1`–`2`–`1`, drops to the shell with `0x1E` then `S`, waits for the `ROAM> ` flush to drain, attaches the guest bank with `5`, and requires 32 `G` bytes plus `PASS` on the console. The banner line `F=` is how many saved `A` bytes the bank-1 reattach flush sent. The primary run waits for a quiet line so its `A_COUNT=64` snapshot stays deterministic. A second run sets `MK_ROAM_FLUSH_INJECT=1` and sends the `0x1E` `S` pair after the reattach flush emits its first byte. The pair still reaches the classifier and the shell path completes. That line is `ROAM_FLUSH_OK`. The checker's success lines are `ROAM_OK` (`EVTS=2,1,4,5`, `SHELL=1`, `STARTED=5`, `G_COUNT=32`, `A_COUNT=64`, `B_COUNT=16`) and `ROAM_FLUSH_OK`.

## Warm after return/reset, ready on reattach

A CP/M program that returns (`RET` to the CCP) or issues BDOS function 0 (system reset, `CALL 5` with `C=0`) reloads the bank to warm before the next prompt. In the shell (`src/monitor`), `JP 0` (`cpm_page0` plants `JP ccp_warm`), BDOS 0 (`JP ccp_warm`), and TPA return (`ccp_patch` rewrites the DRI `JP CMMND1` at `0xE75A` to `JP ccp_warm`) all copy the ROM CCP again, replant page zero, and re-enter `0xE000` with the logged user and drive in `C`. In the bank-switch proof the same warm shape is `plant_page0`, zero `bdos_line` through `disk_ctx_end`, `bdos_dma=0x0080`, and a fresh frame at `CCP_ORG`. After return/reset the program area is reloaded, page zero is `C3` at 0 and 5, and BDOS state is reinitialised; the moment the serial port reattaches to that bank (`attach_port` + `flush_bank` for bank-switch, shell prompt for the monitor) the bank is ready with no stale console or drive state.
