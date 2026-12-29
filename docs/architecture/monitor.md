# SC131 shell

The shell is the command line in `src/monitor/`. On the operating image it is a task at `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. It is not a CP/M command processor. Bank 0 is refused. It is not this shell.

Three images are easy to mix up.

| What | Where | Reset does |
| --- | --- | --- |
| Shell file | `build/images/monitor/monitor.bin`, 65536 bytes. | `SC131 yash`, then `>`. |
| Socket pack | `build/images/monitor/sc131-yash.bin`, 524288 bytes. `src/monitor/pack.py` builds it. | Do not burn this pack unless a socket burn was asked for. |
| Plan image | `build/images/plan/socket.bin`. `make plan` builds it. | The operating image. `flash` writes the payload. |

The operating image is the plan file. Its shell is `BBR` `0xF0`. CP/M banks 1 to 7 are `BBR` `0x80` through `0xE0`. Bank 1 is `0x80`. Bank 7 is `0xE0`.
The command loop runs in that shell bank.
There is no detach command.
A ready shell at priority 3 runs before the disk thread.

`build/images/monitor/monitor.bin` is the standalone 64 KB file. It is not the operating image.
`src/monitor/pack.py` builds `build/images/monitor/sc131-yash.bin`. Do not burn that pack unless a socket burn was asked for.
The named rollback image is `rom-backups/known-good-romwbw.bin`.

## For an agent

The agent file is `AGENTS.md`. The assembler is `z88dk-z80asm` on `PATH`. Set `CPM_IDE` to a checkout of https://github.com/feilipu/CPM-IDE. `common/cpm22ccp.asm` there is the z88dk conversion. A Digital Research listing that starts with `title` does not assemble. Do not leave a file named `cpm22ccp.asm` in `src/monitor`; the assembler reads that name before `-I`. The boot link takes `Z88DK` for the z88dk tree.

`z88dk-ticks` runs Z180 DMA0. `tests/host/dma-probe` requires the 30-instruction rate loop to move 40 bytes in 360 ticks. The shell model returns `-1` for a DMA register and for the MMU ports `0x38`, `0x39`, `0x3A`, and `0x3F`. It mirrors the span into its table. The model is `tests/models/shell-monitor.lua`.

Use the existing `rc-screen` session. Do not open a second screen on the FTDI. Do not use `rc-screen --stuff` for raw bytes. Write host-to-board bytes to the PTY slave. Lines from the board end in LF. Take a transcript with `rc-screen --hardcopy`. On macOS, `cat -v` shows the bytes.

The script in this tree is `tools/rc-screen`. The screen config beside it is `tools/screenrc-rc`.

The part name for minipro 0.7.4 is `SST39SF040`. `SST39SF040@DIP32` is not in that database. Read the identifier before a socket erase. `0xBFB7` is this flash. A socket file must be 524288 bytes. The yash file's `flash` writes the 64 KB shell and does not erase sector 0. The product `flash` jumps to ROM `0x0003` and programs the plan payload from chip `0x1000`. It does not erase sector 0. The send order is Product flash. Do not use `lsx` for that command.

## Product placement

The product map is in `docs/architecture/targets.md` and in `src/kernel/z180.inc`. The kernel has no RAM bank. The shell uses `BBR` `0xF0`. Seven CP/M clients use `BBR` `0x80` through `0xE0`. Bank 7 is `BBR` `0xE0`.

The product shell does not write `BBR` from the command loop. `md` and the guest disk gate stay in the standalone shell. `cpm` prints `Bank N` and gives the shell's port to the client. The shell waits with no port and does not print `>`. `rmb` clears one from the shell prompt. The shell steps the port with `Ctrl-[` (`0x1B`) and `Ctrl-]` (`0x1D`). A client receives those two bytes as application data; `ESC` reaches a CP/M program. From a client, `Ctrl-\` (`0x1C`) is the step prefix: `Ctrl-\ Ctrl-[` steps down and `Ctrl-\ Ctrl-]` steps up. A lone prefix waits and is not delivered. The next byte steps the port when it is one of those keys. Any other next byte is delivered. The shell may be left with no port. A step back onto the shell prints `Returned`. There is no `con` command. A bank copy goes through `dma_span`. An address at or above `0xF000` is common. A zero length copies nothing.

The microkernel switch lives in common RAM. The shell bank holds the shell, the disk task, idle, and `nu_decision`. The ASCI rings are in common RAM at `0xFB80`–`0xFE7F`. Boot copies the ROM window into the shell bank. A TRAP in the shell kills that task. `JP 0` in the shell restarts the command loop.

Link addresses are symbols in `build/images/product/system.map`. `cpm` starts the CCP in the asked bank. The product BDOS base is `0xE900`. The standard entry is `0xE906`. `CALL 5` jumps there. The stub ends at `0xF000`. `xget` is in the shell client. The host check does not call it.

`flash` checks its argument and console, asks for a retype, then jumps to `0x0003` in the boot ROM. Cold boot does not enter that address. The product disk thread mounts the card on the first request.

## Product flash

`flash` takes no filename. A token after `flash` prints `flash takes no argument` and returns. The shell must own ASCI0; if it is on ASCI1 or has no port it prints `flash needs ASCI0; Ctrl-[ to return the shell` and returns. The bare command prints `Retype yes to program the chip.` and reads one line. Any answer other than `yes` prints `program aborted` and returns. Only then does it jump to ROM `0x0003`.

The burner copies sector 0 into SRAM at physical `0x80000`, then writes `BBR` `0x80` so it runs from that copy. That value matches CP/M bank 1. The burner does not start CP/M. Cold boot does not write `BBR` `0x80`. The burner reads the SST id before it receives the image. A part that is not `0xBFB7` prints `flash: id XXXX, expected BFB7` and cold-boots the intact image without an erase. A good image is received into physical RAM at `0x81000` by XMODEM-128 CRC and programmed from chip `0x1000`. Sector 0 is not erased. An address at or above `0x80000` is refused. The image length must be below `0x7EB00`: the burner's 128-byte chunk and scratch sit at `0xFFB00` and `0xFFC00`, and a longer image would overwrite them. The same header check runs at cold boot. A longer header prints `flash: image check failed` and cold-boots without an erase. A finished program cold-boots through `fl_reset`.

A failure before the first erase prints a named line and cold-boots the intact image: `flash: no image`, `flash: transfer cancelled`, `flash: image crc`, `flash: image length`, or `flash: image check failed`. A failure after the first erase prints `flash: erase at 0xNNNNN` or `flash: program at 0xNNNNN`, then `resend or reset`, and re-enters the burner at address `0x0003`. It does not boot the partly erased image; restart the sender and resend. A cold boot of an invalid image still writes `0xE5` to I/O port 1 and halts. Press the reset button for that case. Do not pulse DTR.

The file is `build/images/plan/socket.bin`. The payload starts at offset `0x1000`. The length is the 24-bit value at offset `0x1007`. Pad the payload with `0x1A` until the length is a multiple of 128. Length `0x1FF7E` needs two pad bytes. That is 1023 blocks. The burner stops at the header length. The pad bytes are not stored past that length.

Each packet is `SOH`, the block number, its complement, 128 data bytes, and a CRC. The packet CRC is CRC-16/XMODEM. The initial value is 0. The polynomial is `0x1021`. Send the high byte first. The header CRC in the file uses initial value `0xFFFF`. Leave those two header bytes as the file stored them.

The burner sends at most eight `C` bytes. A timeout uses one of those eight. After a good packet it sends ACK (`0x06`) and then another `C`. The sender waits for ACK, NAK (`0x15`), or CAN (`0x18`). It ignores the extra `C`. After the last block it sends EOT (`0x04`) and waits for ACK the same way.

Use the existing `rc-screen` session. Do not open the USB serial node. Do not start a second screen. Send `flash` while that window owns the port. Start the sender only after `Retype yes to program the chip.` A sender started earlier consumes that line. Its first `C` must arrive within 25 seconds of the process start, so type `yes` as soon as the log says `ready blocks=`.

1. Confirm the shell prompt is `>`.
2. Cut the payload from the socket file.
3. Send `flash` and a return. Do not add a filename; `flash NAME` is refused. The window must still own the port.
4. Wait until the hardcopy shows `Retype yes to program the chip.`
5. Start the sender and attach it with `screen -X exec !!.` on that session.
6. When the sender log says `ready blocks=`, type `yes` and a return at once. Any other line aborts and leaves the chip alone. The shell must own ASCI0; if it does not, the command prints the port refusal and returns.
7. Do not type until the banner returns.

`lsx` is the wrong sender. `rc-screen --send` waits one second. The eight `C` bytes end before it reads. `--delay-startup 0` writes an error onto the board. A `flash` line sent while `lsx` owns the window does not reach the board.

Write the sender log to a file. Protocol bytes go to the board only. Success is an ACK of EOT, a silent program, then the banner and `>`.

The standalone `flash name` command is the section Yash in-situ program. The operating command is Product flash.

## Banks

`CBAR` is `0xF0`. Logical `0x0000`–`0xEFFF` follows `BBR`. Logical `0xF000`–`0xFFFF` is common RAM (`CBR` `0xF0`), physical `0xFF000`–`0xFFFFF`.

The shell is `BBR` `0xF0`. It is not bank 0. `parse_bank` in `src/monitor/monitor.asm` builds the client value from `0x70` plus one stride of `0x10` for each bank number. Bank 1 is `0x80`. Bank 7 is `0xE0`.

| Number | `BBR` | Use |
| --- | --- | --- |
| shell | `0xF0` | Shell. Physical `0xF0000`–`0xFEFFF`. |
| 1 | `0x80` | CP/M bank 1. |
| 2 | `0x90` | CP/M bank 2. |
| 3 | `0xA0` | CP/M bank 3. |
| 4 | `0xB0` | CP/M bank 4. |
| 5 | `0xC0` | CP/M bank 5. |
| 6 | `0xD0` | CP/M bank 6. |
| 7 | `0xE0` | CP/M bank 7. |

The token `0` prints `Bank 0 refused` and does not write `BBR`. Any other bad token prints `Bank 1-7`.

![Shell bank and CP/M banks 1 to 7](../diagrams/shell-banks.svg)

Sector 0 is the boot ROM. The plan payload at physical `0x1000` copies the kernel from physical `0x0F000` to `0xFF000`, then the shell page from physical `0x10000` to `0xF0000`. The shell copy is `0xF000` bytes and stops at `0xFEFFF`. The shell runs from that SRAM bank. Banks `0x80` through `0xE0` stay empty until `cpm`.

![Sector 0, the shell page, and a CP/M bank](../diagrams/shell-copy.svg)

`cpm` copies the CCP and the BDOS stub from the flash window at `BBR` 0, starting at the CCP head, for the span up to `0xF000`. It then plants page zero in the asked bank. `JP` at `0x0000` is BIOS WBOOT `0xFF03`. `JP` at `0x0005` lands on `0xE906`. Address `0x0066` stays inside the FCB. NMI is not handled. The TPA runs from `0x0100` up to the BDOS entry at `0xE906`. The CCP occupies the top of that area. A program may store there. The kernel keeps no stack and no storage in it. The create copy does not fill the TPA below the CCP. A return from the program, BDOS function 0, and a warm boot copy the CCP back from the flash window at `BBR` 0. That window is not a CP/M bank.

The shell prints `Bank N`. A new client takes the port the shell holds, so a mount enters that client. The shell waits with no port. A client with no serial port stays scheduled. Its console output is held in the shared pool: 128 bytes for one detached task, or 128 each for two; a third is dropped while the task keeps running. Console input yields until a port is bound, then waits for a byte. `banks` names that client warm and prints the directory `cpm` mounted, in the same form as the yash row (`1 warm /SYS`). A stopped or running row names that directory too. A cold row does not. The shell row is the port digit, a space, and `shell`. While the shell holds ASCI0 that row is `0 shell`. `cpm n` on a client that is still held gives this port to that bank. The shell then waits with no port. A refused bind prints `busy`. A shell with no port leaves the new client detached and prints `client no port`.

A command with no bank takes the lowest bank from 1 to 7 whose drive set is empty. When all seven have a drive set, the shell prints `no bank`. `cpm name n` mounts when that bank has no client, then enters it and takes the shell's port. A live client prints `warm bank N`, keeps its drives, and is not entered again. Exit clears the warm lock and leaves the bank cold, so the same command starts it again. A missing `A` prints `A: not mounted` and stays at the prompt. `cpm n` on a bank that has never mounted still starts that client. It does not print `no drives`.

`rmb n` clears the warm lock and clears that client. The shell's saved drive set for the bank stays, so a later `cpm n` starts it again.

`Ctrl-[` and `Ctrl-]` move the port that received the key across the shell and the started clients. The shell keeps the single-key step. A client receives `0x1B` and `0x1D` as data and steps with the `Ctrl-\` prefix. The shell may be left with no port.

![cpm, the warm lock, and rmb](../diagrams/cpm-banks.svg)

## Product commands

The product dispatch is `rmb`, `rm`, `cp`, `mv`, `disk`, `cd`, `pwd`, `ls`, `cpm`, `format`, `mkcpm`, `flash`, `xget`, `banks`, `halt`, and `help`. There is no `md` and no `con`. `flash` takes no filename, asks for a retype, and jumps to ROM `0x0003`. The shell steps the port with `Ctrl-[` and `Ctrl-]`; a client uses `Ctrl-\ Ctrl-[` and `Ctrl-\ Ctrl-]`. `cpm` mounts and enters the new client when the shell holds the port. `cpm n` on a running client gives this port to that bank. `cpm n` on a bank that has never mounted starts the client and does not print `no drives`. A cold mount with no `A` still prints `A: not mounted`. `cp src dst`, `mv src dst`, and `rm path` take paths or files. A `*` or `?` in the source applies the command to every matching file. `.` and `..` are directories. When one of them, or any other existing directory, is the destination, each source keeps its raw 11-byte name. A pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name.

## Yash commands

These rows are the standalone command set. The operating commands are the section above. The prompt on that file is LF, `>`, space.

| Command | What it does |
| --- | --- |
| `rmb n` | Clear the task. Prints `Deleted Bank: n`. The saved drives for that bank stay. |
| `cd [path]` | Set the working directory. No argument returns to the volume root. A slash separates components. A failed step leaves the directory unchanged. |
| `pwd` | Print the working directory. The root prints `/`. A child prints `/NAME`. |
| `ls [path]` | List a directory path. No token lists the working directory. A name with no slash is a pattern: `*` and `?` match in the working directory. Each line prints the attribute marks, the size, and the name. A dash replaces a clear mark. A match prints the file count, the byte total, the directory count, and the free bytes. No match prints `no file`. |
| `rm path` | Delete a file, or every file a `*` or `?` pattern names. `path` is a path or a file. A directory or a read-only file is refused. A pattern skips directories. The entry is marked deleted and the cluster chain is freed. A pattern that matches nothing prints `no file`. The pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name. |
| `cp src dst` | Copy a file, or every matching file. `src` and `dst` are paths or files. A destination that is `.`, `..`, or an existing directory keeps each raw source name. The chain is copied first. An existing file that is not read-only takes the new chain and the old chain is freed. A read-only file is refused. The same name in the same directory does nothing. A pattern in `dst`, or a pattern source whose destination is not a directory, is refused. The pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name. |
| `mv src dst` | Rename or move a file, or every matching file. `src` and `dst` are paths or files. A destination that is `.`, `..`, or an existing directory keeps each raw source name. The chain is not copied. The same directory rewrites the name. Another directory writes a new entry and deletes the old name. An existing file is refused. The pattern stops at the first refused entry. Earlier entries stay done, and the shell prints that name. |
| `md n hex` | Print 16 bytes from the bank. |
| `disk` | Show card sectors and bytes. Mount a FAT32 volume when the FAT size is not zero. |
| `cpm` | Mount `A` through `P` of the working directory on the next free bank, enter the CCP, and take the shell's port. The shell prints `Bank N`. When every bank already has drives, the shell prints `no bank`. |
| `cpm path [n]` | Mount that directory path on bank `n`, or on the next free bank when `n` is absent. A warm bank prints `warm bank N` and keeps its drives. `rmb n` clears the task so a later mount can replace the drives. A missing `A` prints `A: not mounted`. |
| `cpm n` | Enter bank `n` with its saved drives. The shell prints `Bank N`. A cleared warm lock is set again. A bank that has never mounted prints `no drives`. |
| `format yes` | Cold-format the SD card as one MBR FAT32 partition of type `0x0C`. A protective MBR demands a retyped `yes` before any write. Any other second token prints usage and does not write. |
| `xget name` | Receive one file name into the working directory by XMODEM-128 CRC. A name may contain digits. A slash is refused. |
| `banks` | Print banks 1–7 as cold, warm, stopped, or running. A saved tree also prints its directory. |
| `halt` | Print `HALT` and stop. |
| `help` | Print the machine line and the copyright line, then System, Disk, and Client, then the LED line. |
| `mkcpm name` | Make CP/M drive tree `name/A`–`name/P` in the volume root. The argument is one 8.3 name. A slash is refused. Prints `Initialised CP/M: name`, or `exists` when the name is taken, or usage with no name. |
| `flash name [hhhhh]` | Program one file name from the working directory into the chip at a 4096-byte hex offset. No offset starts at address 0. A slash is refused. Retype `yes` before an erase. |

A line that matches no command prints `yash: unknown command`.
A command that lacks an argument prints `yash: expected argument`.

## Paths

A leading `/` starts at the root. Any other path starts at the working directory.
The shell splits the path on `/`. An empty component is skipped.
`.` keeps the current cluster. `..` moves to the parent.

`..` at the root stays at the root.
Any other component must be a directory.
A failed step restores the old directory.

![Path walk for cd, ls, and cpm](../diagrams/path-walk.svg)

`cd` keeps the new directory. `ls` and `cpm` restore the old directory after they use the result.

`ensure_vol` keeps `HL` across the first card mount.
`cd`, `ls`, and `cpm` pass the path in `HL`.
A later command finds the volume already mounted.

## File commands

`rm`, `cp`, and `mv` follow `ya_rm`, `ya_cp`, and `ya_mv` in CPM-IDE `common/yash.c`.
A directory named as the file is refused.
A pattern skips directory entries.
`rm` also refuses a read-only file.
The attribute test is `AM_DIR` or `AM_RDO` (`0x11`).
`rm` stores `0xE5` in the name and then frees the chain when the start cluster is at least 2.
Success prints nothing.

`free_chain` reads each link with `fat_get`.
It keeps the next link on the stack.
`fat_put` stores zero in that entry and reuses `work`.
`fsi_give` runs before the saved link returns to `work`.
A card failure drops both saved words and returns with carry clear.
The walk stops on a cluster below 2 or on an end mark.

`cp` copies one sector at a time through `secbuf`.
A sector is 512 bytes.
A remaining size of 512 bytes stops after that sector.
The copy does not allocate a cluster past the file size.
The cluster length is `vol_csize` sectors from the mounted BPB.
The new chain is complete before an old chain is freed.
A read-only destination is refused and that new chain is freed.

The same name in the same directory does nothing.
A destination that is `.`, `..`, or another existing directory keeps the raw 11-byte source name.
`cp` copies into that directory.
`mv` moves into that directory and does not copy the chain.
A `*` or `?` in the destination is refused.
A pattern source whose destination is not a directory is refused.
A pattern skips a directory, a long name, and a volume label.
`.` and `..` are directories, so a pattern skips them.
`*` fills the rest of the name.
A star with no dot fills the extension as well, so `*` and `*.*` match every file.
`?` matches one byte.
A pattern that matches nothing prints `no file`.
The pattern stops at the first refused entry. Earlier entries stay done.
The shell prints that name, then `denied`, `exists`, `no file`, or `no disk`.
A directory scan stops after 4096 entries. That end is not a card failure.
`mv` in the same directory rewrites the 11-byte name.
That rename does not allocate a cluster and does not free the chain.
A move to another directory writes a new entry with the old cluster, size, and attribute.
It then marks the source name `0xE5`.

An existing file prints `exists`.
A relative destination is resolved from the directory saved before the source walk.
`path_restore` returns to that directory.
`path_save` then keeps it while the destination is walked.

`file_advance` allocates the next cluster when `file_sec` reaches `vol_csize`.
`fa_new` copies the filled cluster into `xm_pkt` before that allocation.
`file_end` calls `fe_trim` when the sector window is empty, `file_sec` is 0, and the size is not zero.
`fe_trim` stores an end mark on the filled cluster and frees the empty cluster.
A file of size zero keeps its first cluster.
A partial last sector is written and is not trimmed.

`help` prints the machine line and the copyright line first, then System, Disk, and Client. A blank line precedes Hardware, as it does the other groups.
The copyright line is `Microkernel Z180, Copyright 2026 feilipu, MIT`.
The machine line is `36.864 MHz`, one memory wait, three I/O waits, `ASCI0` at 115200 8N2, `ASCI1` at 115200 8N2, and `CSI/O` for the SD card.
The LED line is `on - shell, off - bank, slow - disk read, fast - disk write`.
The lamp is on in the shell.
The lamp is off in a bank.
A card read blinks slowly.
A card write blinks quickly.
The shell still prints each fault when the command runs.
`help` does not list those faults.
The product startup banner is `SC131 yash`, that machine line, the copyright line, and a `Type help` hint. The yash file adds a `Ctrl-[` line after that hint.
The help heading is `SC131 yash - SC131 shell`.

The shell prints each byte on ASCI0 and on ASCI1.
In a CP/M bank the creator port is TTY and the second port joins as CRT.
The I/O byte selects the console, the reader, the punch, and the list.
BAT: reads the reader and writes the list.
A missing console port uses the other attached port.
In the yash file, Ctrl-\ detaches the port that sent it.

`CALL 5` in a guest bank with no CCP is `ld a,0xFF` / `ret`.

`cpm` copies the CCP and the BDOS stub from the flash window at `BBR` 0 into the selected bank.
`CALL 5` is the stub in `src/cpm/bdos.asm`. The entry is `0xE906`.
Function 0 reloads the CCP.
Functions 1 through 11 serve the console and the I/O byte.
An 8-bit result is in A and in L, and H is 0.
Product function 24 returns the login vector in this bank and does not enter the disk thread.
Product function 31 returns `bdos_dpb` in this bank.
Disk functions enter the disk thread in the shell bank. They do not call `bd_gate`. That gate belongs to the standalone file, and it maps bank 0.
Open (function 15) and read (function 20) do not take a claim. The product refuses both when another bank holds the name, and the caller sees `0xFF`.
Functions 21, 22, 34, and 40 take one write claim for that file. A second writer is refused.
A read does not take a claim, so a write can still start during a read.
Function 23 moves the claim. Functions 28 and 30 are refused while another bank holds the name.
Close releases this bank's claim on that name. Function 13 clears the login vector and the open-file cache. It does not drop write claims. A sequential read does not drop a claim. `rmb` records the bank so the disk thread drops its claims.
The CCP treats `0xFF` as not found, so a name with no drive tries `A:` as well.

Functions 12, 25, 26, and 32 serve the drive, DMA, and the user number.
Function 7 reads the I/O byte and function 8 stores E and returns 0.
BAT: takes console input from the reader and console output from the list.
UC1 follows CRT.
A reader that is not TTY returns Ctrl-Z.
LPT:, UL1:, and a punch that is not TTY discard the byte.

A later read looks the name up. The claim is not the file chain.

![A write claim is the directory cluster and the name](../diagrams/file-lock.svg)
Each bank keeps its own `A` through `P` cluster table.
That table survives a warm boot.

![Letter directories become CP/M drives](../diagrams/drive-mount.svg)
Erase, make, write, and rename update the drive directory.
Random read, random write, and file size use the same disk thread.

One directory on each letter holds that drive's files. File calls succeed only for user 0. Another user misses. A numbered-drive search is user 0 only. A search whose drive byte is `?` scans the current drive and does not test the user. A file call whose drive byte is `?` prints Select. A synthesized directory entry is user 0. `?` in the extent and in S2 returns every existing extent. A number in the extent returns that extent in module 0.

Function 27 returns the fixed 8 MB allocation vector in `bdos_rec`.
The vector is always 128 bytes and is not written into the TPA.
Function 31 returns the same fixed DPB in `bdos_dpb` for every letter:
BSH 6, BLM 63, DSM 1023, EXM 0, DRM 511 (512 directory entries).
All 1024 bits start free; a set bit is one allocated 8 KB block, and each file is rounded up to whole blocks before its bits are set.
A zero guard follows `bdos_rec` because SURVEY 1.0 reads one byte past the vector at this DSM.
The CP/M record buffer is `bdos_rec`, 128 bytes, inside the BDOS.
The host sector buffer is `secbuf`, 512 bytes, in the disk server's bank or in common memory.
A client read or write is a host disk call. The sector lands in `secbuf`. DMA0 then copies one 128-byte record from the shell `bdos_rec` to the caller's `bdos_dma`. Function 27 lands in the caller's `bdos_rec`.
The BDOS returns the DPB address in HL; B returns the same high byte as H.

The BIOS jump table is at `0xFF00`.
`WBOOT` is at `0xFF03`.

`cpm` stores the bank number in `cpm_bank` and the `BBR` value in `cpm_bbr`.
On this image `ccp_warm` starts that client and gives it the shell's port. The command loop then waits with no port and does not print `>`.
`plant_page0` writes `JP` at `0x0000` to `0xFF03` and `JP` at `0x0005` to `0xE906`.
A return from the program, BDOS function 0, and BIOS WBOOT take one path. It releases this bank's write claims, clears the login vector, the read-only vector, and the open file, keeps the user and drive at `0004`, logs that drive in, and does not call function 13. A TRAP kills the client.
`exit` returns to the shell prompt.
The built image copies the CCP back from the flash window at `BBR` 0 through `ccp_reload` on a program return, function 0, and warm boot, in one 2304-byte DMA, then enters `CMMND1`. The prompt is printed before any later disk call.

The shell steps the port with `Ctrl-[` (`0x1B`) and `Ctrl-]` (`0x1D`).
The shell is in that ring. The shell may hold neither port.
A client owner receives `0x1B` and `0x1D` as data, so `ESC` reaches a CP/M program.
From a client, `Ctrl-\` (`0x1C`) is the step prefix.
`Ctrl-\ Ctrl-[` steps down and `Ctrl-\ Ctrl-]` steps up.
A lone prefix waits and is not delivered.
The next byte steps the port when it is `Ctrl-[` or `Ctrl-]`.
Any other next byte is delivered.
`xget` still stores `0x1B` and `0x1D` as file data.
A step back onto the shell prints `Returned`.

### Shell line controls

The product prompt edits one 70-character line.
`BS` (`0x08`) deletes one character.
`DEL` (`0x7F`) is the cold restart. `Ctrl-Alt-Backspace` on the host sends it.
`Ctrl-P` recalls the newest of eight replay lines and `Ctrl-N` steps forward.
A recalled line is echoed and can be edited; past the newest entry the line is blank.
`Ctrl-C` abandons the line and prints `^C` and a new prompt.
`Ctrl-U` and `Ctrl-X` erase the line.
The replay ring is 640 bytes in the shell bank. The yash file does not carry it: its common window has no room for the ring.
The replay skips an empty line and a line equal to the newest entry.
The last measured build ends the shell bank at `0xCC62` with the shell image at `0xB1FF`, against the `0xE100` pack ceiling.

### BDOS input checks

BDOS function 1 reads a byte with echo and checks the console first, as the manual says at 5-11.
`CTRL-P` toggles the list echo and is not returned.
`CTRL-S` takes the next key and is not returned; `CTRL-S` `CTRL-C` warm-boots.
Function 2 and function 9 keep the `CTRL-S` check and add the same `CTRL-P` toggle.
Function 6 stays the uncooked read.
The BDOS stub stack is 128 bytes. That is 2.6 times the DRI 48-byte stack, and the 32 bytes taken from the old 160-byte reservation fund the check.

### Detached output

A task with no port holds console output in one shared pool: two 128-byte segments, handed out on demand.
One detached task can hold 128 bytes, or two can hold one segment each.
A third detached task's output is dropped.
The pool is 256 bytes and three bytes of bookkeeping per slot, not a 16-byte buffer per bank.
On this single-port product a client loses its port only while it waits in `CONIN`, so the reachable replay today is a cold client's first prompt. The pool covers a program that keeps computing with no port.
Held bytes are sent once. A port that leaves again mid-flush does not replay what was already sent.

## Disk

The card is the SC131 SD on the clocked serial port. Chip select is external port `0x0C`: `0x08` selects, `0x0C` releases (`src/monitor/z180.inc`). The CSI/O port is bit-reversed against the card.

The shell reverses each byte with the register steps of `l_mirror`.
A 512-byte move starts the next shift, then reverses the previous byte.
Each wait polls `CNTR` 256 times with `in0`.
Transmit sets `TE` alone.
Receive sets `RE` alone.
A missed poll returns with carry clear.

Command framing matches the CPM-IDE SD path. SDSC is refused. The capacity comes from a version-2 CSD, and `C_SIZE` uses bits 5–0 of CSD byte 7.

`format yes` writes an MBR at LBA 0 and one FAT32 partition of type `0x0C`.
The partition starts at LBA 2048.
A card that cannot hold a FAT32 volume there uses LBA 32.
The volume boot sector is the first sector of the partition.
Its copy is six sectors later.
FSInfo is the next sector, with a copy seven sectors after the boot sector.

Two FATs follow, and cluster 2 is the root.
Free FAT entries are 0.
The first twelve FAT bytes are `F8 FF FF 0F FF FF FF 0F FF FF FF 0F`.
The cluster size is the largest of 64, 32, 16, 8, 4, 2, 1 that still yields a FAT32 cluster count.
The host proof's card is 67584 sectors and lands on cluster size 1.
A 16 GB card lands on 64.
A cluster of 64 sectors needs six shifts.
The shift count is kept for every shift.

On the product image, `ls` copies the free-cluster count from the volume record. The disk thread stored that count on the first mount. The shell does not walk the FAT and does not write the count back.
The standalone image reads the free-count field in FSInfo.
A count at or below the cluster total is used.
An unknown count walks the FAT and is then stored.
A new or freed cluster updates that count.

LBA 1 and the last sector are cleared, so a GPT header does not remain.

`fmt_guard` (`src/monitor/disk.asm`) reads LBA 0 before any write and scans the four primary MBR slots for `0xEE`.
A hit prints `GPT protective MBR` plus the `Retype yes to format` ask and reads one console line.
The word `yes` retyped proceeds.
An empty or mismatched line prints `format aborted` and returns with no write run.
A card with no protective slot formats without asking.
An unreadable sector 0 refuses like a missing card.
`Ctrl-[` and `Ctrl-]` are not delivered to that line.
The card stays untouched.
With no warm bank, the ask stays open.
Back up a GPT card before formatting it here.

`disk` uses the same GPT checks as the linked minifat walker.
Any of the four MBR slots that holds `0xEE` selects the GPT walk.
The header, count, array, and entry checks follow `mini-fat.md`.
The shell keeps its own reader and cites that table.
When the boot sector has a FAT32 size above zero, `disk` mounts that volume.
The root cluster must be at least 2.
The shell stores the FAT start, the cluster size, and the root LBA.
`ls` of a pattern that matches nothing prints `no file`.
`no disk` means the card or the volume is not ready.

`xget` speaks XMODEM-128 with CRC-16. The receiver sends `C` to request that CRC. A block is `SOH`, the block number, its complement, 128 data bytes, and the CRC.

The polynomial is `0x1021` and the start value is 0.
A timeout sends `C` again.
The receiver stays on CRC-16.
A carriage return replaces `C` before the byte count.
The count line starts with the size.
DMA0 cycle steal copies each accepted block into the sector buffer.

A duplicate block is acknowledged and not written. `CAN` (`0x18`) cancels. Thirty `NAK`s, then the transfer stops. The host side is `sx`. Names are 8.3 in the working directory. A name may contain digits. A directory walk follows the cluster chain. Replacing a name frees the old cluster chain, including an end mark of `0x0FFFFFF8`–`0x0FFFFFFF` (`src/monitor/fatfile.asm`).

`mkcpm` makes a drive tree in the volume root. The tree is the named directory plus `A` through `P`, each with dot entries. The chain grows when one cluster is not enough (`mk_cpm_tree` in `src/monitor/fatfile.asm`). An existing name is refused. The command stays in the shell. The disk thread owns the card and runs the job.

`cpm path` stores the sixteen drive clusters for the chosen bank. `cpm n` enters that bank from the saved drives and does not walk the card.

The mount fills a spare row.
The shell copies that row when the bank has no client.
A live client keeps the old row. The shell tests again before it enters the bank.

`xm_getc` saves `HL`. The tick wait uses `HL`, and the packet pointer lives in `HL` across that wait (`monitor/monitor.asm`).

## Status LED

The orange LED is external port `0x0E` bit 2 on SC130 and SC131.
The bit is active low.
A clear bit turns the lamp on.
The 256 Hz tick drives the lamp.
Reload 7199 gives that rate from the 36.864 MHz clock.
One tick is 3.90625 ms.
A card-ready wait of 1024 ticks is 4 seconds.
A wait of 256 ticks is 1 second.
The symbols are `SD_TICKS_4S` and `SD_TICKS_1S` in `src/monitor/z180.inc`.

The shell holds the lamp on.
A guest bank holds the lamp off.
The 256 Hz tick applies that mode.
The product tick maps the shell bank for that write and restores `BBR`.
Disk read toggles the lamp every 32 ticks.
Disk write toggles the lamp every 8 ticks.
A long command keeps one rate until it returns.
A nested sector read does not change a write command's rate.
The end of the command restores the lamp the console left.
The shell lamp comes back on.
A guest lamp stays off.

## Console stall

The Z180 holds TDRE clear while CTS is high.
`putc` used to wait with no limit.
A host that stops reading can deassert RTS.
The shell then never returns to the prompt.
`putc` now leaves the wait after 32768 polls and drops that byte.
`getc` writes CNTLA0 with EFR clear when OVRN, PE, or FE is set.
Reading the data register does not clear those flags.
`xm_getc` clears them before it accepts a byte.
A failed `xget` sends CAN, closes the file, and clears the flags.
Bare `xget` still prints `yash: expected argument`.

## Yash in-situ program

This section is the yash file. The product command is Product flash.

`flash` writes one working-directory file into the SST39SF040.
The form is `flash name` or `flash name hhhhh`.
`hhhhh` is at most five hex digits and has no `0x` prefix.
The offset is a multiple of 4096.
The file must end at or before address `0x80000`.
No offset starts at address 0.

The part id must be `0xBFB7`.
A different id prints `flash: expected id BFB7, got XXXX`.
The command then writes nothing.

The parser names each refusal.
A bad digit, or more than five digits, prints `flash: offset needs 1-5 hex digits`.
An unaligned offset prints `flash: offset must be a multiple of 4096`.
An offset at or above `0x80000` prints `flash: offset must be below 0x80000`.
A file that ends past `0x80000` prints `flash: file ends past 0x80000`.
A token after the offset prints `flash: unexpected argument`.

The program routine runs from common RAM.
Interrupts stay off for one command.
The shell leaves refresh off.
A `BBR` write unmaps the shell for that bus cycle.
The program routine does not use Z180 DMA.
`ICR` stays `0xC0`.
Each write pulse sets three memory waits.
The command then restores `DCNTL`.

Write `0xAA` at `0x5555` and `0x55` at `0x2AAA`.
The action byte then goes to `0x5555`.
A sector erase uses action `0x80`, then the same unlock, then `0x30` at the sector.
A byte program uses action `0xA0` and then the data byte.
The id command uses action `0x90`.
The byte `0xF0` returns the part to read mode.
The poll reads until two consecutive pairs match.
A long poll writes `0xF0` and prints `flash: timeout ` plus the failing address from `fl_keep`.
A verify failure prints `flash: verify ` plus that address. The address is the sector for an erase timeout and the byte for a program failure, not `0x5555`.

The command does not erase the whole chip.
The command does not erase the first 4096 bytes.
When those bytes differ from the file, it prints `sector 0 kept` and still programs from address `0x1000`.
When those bytes match, it programs from address `0x1000` with no extra line.
A sector that already matches stays as it is.
The command erases a sector that differs, then programs it.
The operator retypes `yes` before the first erase.
Any other answer prints `program aborted`.

Before the prompt, a file that does not fill its last 4096-byte sector prints `flash: last sector is partial; tail becomes 0xFF`. The erase unit stays 4096 bytes, so the bytes after the file in that sector read `0xFF`.
A file with more than 65536 bytes left to stage prints `flash: more than 64 KB to stage` before the prompt.
A zero-length file prints `flash: file is empty`.
When an offset-0 file matches sector 0 and has no bytes left, it prints `flash: sector 0 matches; nothing to program`. A differing sector 0 with no bytes left prints `sector 0 kept`, then `flash: nothing to program`.
The staging bank is bank 7 (`BBR` `0x80`). When bank 7 is running or locked, the command prints `flash: bank 7 holds a client; rmb 7 first` and stages nothing.
A failed program prints `flash: timeout ` or `flash: verify ` and the failing address from `fl_keep`, then halts with the message on the screen. It does not reset into a partly erased image; reset the board or restore the chip with the socket programmer.

`flash` compares the file with the chip in sectors of 4096 bytes. Two staged bytes share one SRAM map and one flash map. An odd index, a last byte, or a 4 KB edge stays one byte.
The command adds nothing for a sector that matches.
The count adds the bytes compared in a sector that differs.
A full sector adds 4096.
The command prints `Programmed N bytes`.
`N` is that sum.

The command does not write a file byte of `0xFF` when the chip byte is already `0xFF`.
That byte still belongs to the counted sector.
With no offset, the command compares sector 0 before `yes` and leaves it out of `N`.

The CCP in this file is linked at `0xE000`. Common code and the vectors share `0xF000`. Bytes between the shell and the CCP stay `0x00`. A differing sector adds 4096 to the programmed count.

The product command does not erase sectors itself.
It jumps to the ROM burner at `0x0003`.
The burner copies sector 0 to SRAM, reads the part id, receives the payload by XMODEM at `0x81000`, and programs from chip `0x1000` in 4 KB sectors.
The disk is not read during the burn.
Sector 0 is never erased.
A finished program cold-boots through address 0.
The 512-byte disk-read streamer is not linked.

![Yash flash sectors](../diagrams/flash-sectors.svg)

The standalone shell copies at most 65536 bytes into bank 7 SRAM before the first erase.
That copy overwrites bank 7 guest memory, so a running or locked bank 7 is refused.
A longer file prints `flash: more than 64 KB to stage` and erases nothing.
A successful command resets through address 0.

A failed program halts with `flash: timeout ` or `flash: verify ` and the address on the screen.
The first 4096 bytes stay in place, but a sector above `0x1000` can be partly erased.
The command does not reset into that image.
Reset the board or restore the chip with the socket programmer.

The reset stub stays in the first 4096 bytes.
`shell_main` stays at address `0x1000`.
A later image with the same stub matches sector 0.
`flash` then replaces the shell above that address.
A stub that differs stays on the chip.
The old stub still jumps to `0x1000`, so the new shell still starts.

The reserved slots at `0x10000`, `0x20000`, `0x30000`, and `0x40000` are above sector 0.
`flash` can write a file at those offsets.
The part has 128 sectors of 4096 bytes.

One socket write installs this image.
Later updates use `flash`.
Sector 0 stays when it differs.
The shell above `0x1000` is still programmed.

FLASH4 by Will Sowerbutts is GPL-3.
The source is `https://github.com/willsowerbutts/flash4`.
This tree does not copy that program.
The command bytes above are the SST sequence.

## Reserved clients

Do not build these clients in this image.
The slots are erased `0xFF` so a later file can occupy them.
`CBAR` stays `0xF0`.
Each slot is 65536 bytes on the chip.
The bank window shows `0x0000` to `0xEFFF` of the slot.
The top 4096 bytes of the slot stay hidden by common RAM.

CP/M 3 banked resident BDOS is 6 pages, 1536 bytes.
The Programmer's Guide states that size.
The System Guide shows a banked BDOS of 11K in bank 0.
The loader attached to the CCP is 3 pages, 768 bytes.
Common memory must hold the 1536-byte resident BDOS and the common BIOS.
This shell has 4096 bytes of common RAM.
That fits the resident BDOS and leaves 2560 bytes for the common BIOS.
Slot `0x10000`, BBR `0x10`, holds the CP/M 3 BDOS images.
Slot `0x20000`, BBR `0x20`, holds the CP/M 3 CCP and the loader.

MP/M II RESBDOS is about `0xB00` bytes.
BNKBDOS is about `0x2300` bytes.
The Programmer's Guide gives the XDOS segment as about 23008 bytes.
A 64 KB slot holds those three modules.
MP/M II also wants about 13K to 16K of common memory.
This shell has 4096 bytes of common RAM.
Do not start MP/M II until a later common size is chosen.
Slot `0x30000`, BBR `0x30`, holds the MP/M II BDOS images.
Slot `0x40000`, BBR `0x40`, holds the MP/M II CLI.
The yash pack fills these four slots with `0xFF`.

MP/M II places the resident system in common memory of about 13 KB to 16 KB.
A 16 KB common region on a 64 KB machine starts at `0xC000`.
The program area below that base is 48896 bytes.
This shell uses 4096 bytes of common memory and a program area of 59398 bytes, from `0x0100` up to the BDOS entry at `0xE906`.
The larger area holds one program, and the other warm banks keep theirs.
MP/M II uses the common memory so several programs can run.

The SC130 and the SC126 use this flash and RAM map. The IDE driver is not in this image. `docs/architecture/targets.md` names the planned disk and the other Workshop boards.

## Host check

This is the contract of `make monitor-check`. `make flash-check` is the separate standalone flash contract. Neither is a record of one run.

`tests/shell/monitor/check.sh` assembles the image, runs it under `z88dk-ticks` to `mon_done`, and checks the transcript and the card dump. The scripted card carries a protective MBR, so `format yes` runs the gate four times: an empty retype aborts, a mistyped retype aborts, a retyped `yes` formats, and the next plain run finds that MBR and formats without asking. The model dumps the card at the last refusal; that dump must still show the protective MBR at LBA 0, the `EFI PART` header at LBA 1, and none of the format's boot or FAT sectors written. The card then receives `HELLO.COM`, receives `SPIN.COM`, replaces `HELLO.COM`, and receives `RET.COM` (`C9`, return). `mkcpm SYS` builds the drive tree. The shell enters `SYS`, `P`, the parent, and `A`, and `pwd` prints those paths. It receives `MD5.COM` in `A`. `ls` prints `----A 128  MD5.COM`. `cd ../..` returns to `/`. `cd /SYS/B` enters `B`. `cd ../a` returns to `A`. From `/SYS`, `cpm . 1` prints `warm bank 1` after that bank already has drives.
`cp *.* /SYS/B` copies every file in `A`.

Three more runs load a crafted card. One card has `HELLO.COM` and a name whose second byte is `0x82`. `cp * DEST` copies both raw names and does not print `no file`. One card has a lower-case `hello.com`. `cp * .` does not create `HELLO.COM`. One card has `OK.TXT` and read-only `RO.TXT`. `rm *` deletes `OK.TXT`, prints `RO.TXT` and `denied`, and leaves `RO.TXT`. `cp OK.TXT RO.TXT` prints `denied` and leaves the read-only bytes in place.

`cpm SYS 1` mounts drives `A` through `P` in bank 1 and enters the CCP.
The CCP selects `B:` and runs `MD5`.
The file is not on `B:`, so the CCP opens it on `A:`.
The program returns, the CCP reloads, and the prompt stays `B>`.
`exit` returns to the shell.
The dump of address 0 starts with `C3`.

The dump of address `0x66` starts with `ED 45`.
`banks` shows bank 1 stopped on `/SYS`.
`rmb 1` clears the task and the drive tree stays.
`banks` shows bank 1 cold on `/SYS`.
`mkcpm ALT` makes a second drive tree.
`cpm ALT 1` mounts that tree in bank 1.
`MD5` is absent there, so the CCP prints `MD5?`.
`cpm 1` enters from those saved drives and prints `MD5?` again.
The ROM bytes at `0xE75A` are `C3 5A E3`.

The host check then mounts `SYS` on bank 2.
Byte `0x1E` stays in that bank and the CCP prints `?`.
`Ctrl-[` enters bank 1, which has no saved program, so the CCP starts.
`Ctrl-]` resumes bank 2 at its command line, then `Ctrl-]` returns to the shell.
`Ctrl-[` from the shell resumes bank 2, then bank 1, then returns to the shell.

The card holds `MD5.COM` in `A` with size 128 and first byte `C9`.

The shell copies `MD5.COM` to `MD5B.COM` and replaces that copy.
It renames the copy to `MD5C.COM` and deletes `MD5C.COM`.
It copies `MD5.COM` into `B` as `MD5D.COM` and deletes that file.
Each name `MD5B.COM`, `MD5C.COM`, and `MD5D.COM` appears once.

From the root, `cp *.COM .` copies each COM file onto itself and prints nothing.
`cp *.COM /SYS/B` copies `HELLO.COM`, `SPIN.COM`, and `RET.COM` into `B`.
`cp /SYS/A/* .` copies `MD5.COM` into `B`.
`cp H?LLO.COM .` matches `HELLO.COM`.
`cp MD5.COM ..` copies that file into `SYS`, and `rm MD5.COM` deletes the copy there.
`mv *.COM ../C` moves the COM files from `B` into `C`.
`rm *.COM` deletes them.
A following `ls *.COM` prints `no file`.
`help` names `cp src dst`, `mv src dst`, and `rm path`, and says the arguments are paths or files.

The checker requires the command lines and the LED status line in `help`.
It requires the three hazard asks and two abort lines.
It requires the machine line and the copyright line on the banner and in `help`, two `A>` prompts, and three `Exiting CP/M` lines.
The abort-time card dump must keep the protective MBR.
The final card dump must hold the `HELLO`, `SPIN`, and `RET` bodies.
The `SYS` tree must hold all 16 letter directories, dot entries, and the grown parent cluster.

The model reads the first shell line on ASCI1.
It reads a join byte on ASCI1 while CP/M runs.
The CP/M prompt stays on the creator port.
The checker requires the mirror line, the join read, the TTY line, and the 115200 8N2 program line.

The script also sends `cpm 0`, `cpm SYS 8`, `cpm 1`, `zzz`, and `ls NOSUCH.COM`.
The transcript must show `Bank 0 refused`, `Bank 1-7`, `no drives`, `yash: unknown command`, and `no file`.
That `ls` runs after `disk` and before `format yes`, so the mount is the GPT volume.

Do not pass `-b lua`. Do not pass `-w`. `-w` makes ticks exit 1 after a run that reached `-end`. The checker wants exit 0 and no `counter limit` line.

`tests/storage/product/check.sh` runs the shipped product image. Besides the shell, DIR, attach, warm, restart, and flash cases, it proves these kernel cases: a client that calls every privileged or unknown syscall gets `A = 0xFF` and the board stays up; F5 reads `0xE87F` and requires that byte is not the kernel canary, and a legal TPA stack stays warm. The contract is `docs/architecture/targets.md`. A READY non-owner node at the head of a console chain is unlinked so `wake_port` reaches the shell; an absent kill search over a full chain returns absent instead of stopping the board; all seven client banks can be killed into the eight-slot reap table without losing the shell; and two compute-bound clients share the `READY1` round robin within the tolerance (the model counts `select_next` index writes, not tick samples). The console cases drive `0x1B` and `0x1D` into a client parked in cooked BDOS function 6 input and require `RX=1B` and `RX=1D` with no `Returned`; they step the port with `Ctrl-\ Ctrl-[` and `Ctrl-\ Ctrl-]`, require a lone prefix to be consumed and the next byte delivered, and require the shell's single-key step to still work. A one-block XMODEM `/X0` packet of `1C 1B 1C 1D` patterns must land as `HOSTILE.BIN` with no binary byte echoed and no `Returned`, which pins BIOS `CONIN` as raw. The BDOS function 1 case injects `CTRL-P` and `CTRL-S` and requires the list flag to toggle and neither byte to be returned, with `CTRL-S` `CTRL-C` warm-booting. The shell case requires `Ctrl-P` replay, `Ctrl-C`, `Ctrl-U`, and the `DEL` cold restart (the banner twice). The attach case requires the cold client's `A>` to stay off the screen until the port is bound. It also records the shell, disk, and idle stack high-water marks for `ls`, `mkcpm M`, and `format yes`: `shell=54 disk=56 idle=28` bytes of the 128-byte task budget in the last measured run.

`tests/shell/monitor/check.sh` does not run `flash`.
`make flash-check` runs `tests/shell/flash/check.sh`, which adds an SST39SF040 model to the same shell image.
That proof programs a 128-byte file at `0x10000` and checks the partial-sector warning, the retype, the programmed bytes, and the `0xFF` tail.
It injects a program fault and checks the named failure and halt.
It also checks the parser refusals, the 64 KB refusal, the bank-7 refusal, the sector-0 match, and the empty file.
An id read and the unlock writes stay in the model's flash table.
