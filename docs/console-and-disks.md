# Console switch, drive map, and one-bank relog

This is the operator path proved in `bank-switch/`. The socket image stays `drives-consoles`. `rom/sc131.bin` does not pack this image (`docs/rom-layout.md`). The procedure of the machine underneath is `docs/method-of-operation.md`.

Seven application banks (`BANK_SLOTS`, `bank-switch/z180.inc:179`). Bank `n` is `BBR` `0x90 + (n - 1) * 0x10` (`index_bbr`, `bank-switch/policy.asm:744–751`). Digit `1` is `0x90`. Digit `7` is `0xF0`. This image installs the system bank and banks 1–3. Banks 4–7 have an entry word of zero (`bank-switch/policy.asm:786–793`).

## Switching consoles

The lead-in is Ctrl-^ (`0x1E`, `SW_PREFIX`). The next byte is the command (`bank-switch/policy.asm:3–7`, `bank-switch/z180.inc:180–181`).

| Second byte | What the console path does |
| --- | --- |
| `1`–`3` | Attach this serial port to that bank. |
| `4`–`7` | Consume the pair. The entry word is zero, so the console stays (`apply_run`, `bank-switch/policy.asm:238–246`). |
| `R` | Relog the bank currently attached to this port. |
| `8` or `9` | Consume the pair. The guest does not see it. |
| a second `0x1E` | Deliver one lead-in byte to the guest. |
| anything else | Deliver the lead-in, then that byte. |

Ctrl plus a digit is the wrong key. CCP line editing already uses `0x01`–`0x08` (`bank-switch/policy.asm:6–7`). A program that calls `CONIN` would see those bytes. Ctrl-^ is outside that set, so the console path can take it before the guest ring.

`serve_port` runs the generated ASCI receive body, then `classify` walks only the bytes that serve stored (`bank-switch/policy.asm:15–57`, `bank-switch/policy.asm:61`). A command is queued (`cmd_push`, four slots) and removed from the ring (`feed`, `bank-switch/policy.asm:116–160`). The guest program does not have to call `CONIN`. A computing loop can be switched away on the next decision. `cmd_push` keeps the classify cursor in `DE` (`bank-switch/policy.asm:187–206`). The decision applies one queued command (`apply_pend`, `bank-switch/policy.asm:226–236`). A switch is applied before a relog that was typed after it, because the queue is first in, first out.

The receive drain stays disabled from `in0` of the data register until every new FIFO byte is in the ring. `bank-switch/host/rx_order.py` removes the `ei` the generated driver places between that `in0` and the store. A burst of Ctrl-^ `3`, Ctrl-^ `R` stays in the order it was typed. The enable sites that remain are `docs/ei-landing.md`.

One console belongs to one bank. `cons_attach` starts as ASCI0 on bank 1 (`BBR 0x90`) and ASCI1 on nobody (`bank-switch/nucleus.asm:1178–1181`). `bank_cons` is the reverse map. Attaching a bank that already owns the other port detaches that port first (`attach_port`, `bank-switch/policy.asm:275–315`). Selecting the bank that already owns this port does nothing.

What the task is doing when its console leaves:

| Task state | While the console is gone |
| --- | --- |
| Computing, `READY` | Stays `READY`. The scheduler keeps running it. |
| `CONOUT` | Up to 16 bytes sit in that bank's slot at `OUT_BASE` (`0x0240`, stride 22, `bank-switch/z180.inc:165–177`). The 17th byte is the in-flight byte and the task blocks. A further `CONOUT` while that flag is set fails the call. |
| `CONIN` | The port's wait arm is cleared. The task is parked (`OUT_FLAG_CONIN`) and stays blocked. Keystrokes that arrive after the detach belong to the bank that now owns the port. |
| `CONST` | Returns 0 and yields (`sys_const`, `bank-switch/nucleus.asm:341–364`). BDOS checks the console before each printed character, so a detached printing program yields inside that check and still queues its character when the check returns. |

Coming back flushes the 16 buffered bytes, then the in-flight byte, then wakes that `CONOUT` (`flush_bank`, `flush_putc`, `bank-switch/policy.asm:475–508`). `flush_n` counts flushed bytes for bank 1. A parked `CONIN` is armed again after the flush, and only if the ring still has a byte is the wake flag set (`bank-switch/policy.asm:430–457`). Bytes typed while the bank was away are not replayed. They were delivered to the bank that held the port.

The host proof types Ctrl-^ `2` after four `A` bytes, waits until bank 2 has printed, types Ctrl-^ `1`, and requires bank 1's counter to have moved while the console was away. The banner line `F=` is how many of those saved `A` bytes the flush sent. The line after it is `PASS`.

## Drive letters

One disk thread is the only caller of mini-FAT (`bank-switch/disk.asm:1–9`). One FAT volume. CP/M 2.2 has no record lock. The operational rule is one writer per file until an MP/M lock layer exists (`bank-switch/disk.asm:8`, `bank-switch/disk.asm:231`).

`_cpm_dir_sclust` is one 16-entry table. A letter's entry is the directory cluster that letter opens. Zero means the letter is not mounted. Before every `rom_go`, `drives_install` copies the calling bank's row of `drive_map` into that table (`bank-switch/disk.asm:228–262`). Sharing is two banks naming the same cluster. Isolation is two banks naming different clusters, or one of them naming zero.

The map this image installs (`bank-switch/disk.asm:264–271`):

| Bank | `BBR` | A: | B: | C: | D:–P: |
| --- | --- | --- | --- | --- | --- |
| 1 | `0x90` | cluster 2 | unmounted | cluster 10 | unmounted |
| 2 | `0xA0` | cluster 2 | unmounted | cluster 9 | unmounted |
| 3 | `0xB0` | cluster 2 | unmounted | unmounted | unmounted |
| 4–7 | `0xC0`–`0xF0` | unmounted | unmounted | unmounted | unmounted |

Banks 1, 2, and 3 share A:. Bank 1's C: and bank 2's C: are different empty directories. Bank 3 keeps A: so the program that runs after a relog can open the fixture file on that letter. `disk_letters` writes cluster 2 on A: and cluster 6 on B: once, at mount, and checks that cluster 2 starts with `H`, cluster 6 starts with `O`, and clusters 9 and 10 start empty (`bank-switch/disk.asm:130–177`). That write only checks the volume. The next request replaces the table from `drive_map`, so B: is unmounted for the banks above.

The one-writer table is four slots (`OW_N`, `OW_SZ` 14). The key is the directory cluster plus the 11-byte name. The owner is the bank's `BBR`.

| BDOS function | Rule |
| --- | --- |
| 15 open, 20 read | Do not claim. A second bank may read a file another bank is writing. The write updates the directory size before close. |
| 21, 22, 34 | Take the slot (`ow_take`). The same bank may take it again. |
| 16 close | Release this bank's slot (`ow_release`). |
| 19 erase | Refuse when another bank holds the name (`ow_other`), otherwise release. |

A miss, an unmounted letter, or a full table denies the call. The status word is `0x00FF` and `rom_go` does not run (`bank-switch/disk.asm:76–85`). The per-bank stub returns that low byte as `A = 0xFF`. Close uses the FCB the write updated. Rebuilding the FCB zeroes the record count, and function 16 then stores an empty directory entry over the file (`bank-switch/tasks.asm:51–54`).

The host proof holds SHARE.TXT on the shared A: from bank 1, lets bank 2 read the record and refuse a write, lets bank 2 create OTHER.TXT on that same A: and SHARE.TXT on its private C:, and requires bank 1's search of C: to miss.

## Relog one bank

Ctrl-^ `R` on a port restarts the bank attached to that port (`apply_relog`, `bank-switch/policy.asm:252–273`). It is not `FN_KILL`. An entry word of zero refuses. The nucleus, the disk thread, and the other banks stay as they are (`bank-switch/policy.asm:593–594`).

Under the disabled interrupt, `relog_now` defers when that bank's TCB is `disk_waiter` or still sits in `q_waiters` (`bank-switch/policy.asm:595–630`). One deferred relog is stored. `sys_done` calls `relog_deferred` after it has woken the waiter and cleared `disk_waiter` (`bank-switch/nucleus.asm:330–338`). `dequeue_waiter` zeroes the queue slot when it copies the TCB out (`bank-switch/nucleus.asm:1049–1073`). A stale slot would defer every later relog of a bank that had used the disk.

The rebuild (`bank-switch/policy.asm:631–694`):

1. If the task is `READY`, remove it from the ready list.
2. Clear that bank's console slot and disarm a wait that names its TCB.
3. `ow_release_bank` drops write claims owned by that `BBR`.
4. `plant_page0` writes page zero into the bank. It leaves `BBR` on that bank.
5. Zero from `bdos_line` through the byte before `disk_ctx_end`, then set `bdos_dma` to `0x0080`. The common canary and the other banks are outside that span.
6. Restore `BBR` to the system bank. `build_frame` plants the bank's entry with the stack at `CCP_ORG`. This path does not load `SP` with the kernel stack.
7. Clear the syscall slot, mark the task `READY`, insert it on the user list, and write `PORT_EVT` as `0x80` plus the bank number (`1`–`7`).

`c_life` lives in common. Relog does not clear it, so the second entry of the proof's wedged bank does not smash page zero again (`bank-switch/tasks.asm:232–250`). The wedge stores `0` at `0x0005` and `0xFF` in `bdos_drive`, then yields. The yield keeps the bank runnable and leaves the rest of the tick for the other banks. The second life requires `0x0005 = 0xC3` and a drive byte of zero, then reads the fixture on A:.

The host proof sends Ctrl-^ `3`, Ctrl-^ `R` as one burst after the console is back on bank 1 and the disk work has published its mark. `RELOG_BANK` must be `0x83`. Bank 1 then reads the fixture and the shared file again and prints `PASS`.
