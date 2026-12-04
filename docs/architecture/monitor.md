# SC131 shell

The shell is the command line in `src/monitor/`. Reset enters it, because it is linked at address 0 and runs with `BBR` left at 0 (`src/monitor/monitor.asm:23–28`, `src/monitor/monitor.asm:23–28`). It is the place a hung bank returns to. It is not a CP/M command processor.

Three files are easy to mix up.

| What | Where | Reset does |
| --- | --- | --- |
| Device in U1 | Polled loader, read back as `sc131-loader-poll.bin`, sha256 `b28d20d6a24579bca58c078368d1b21afb87cdfbe34e8b5a7df4587e92c2bd22` | One `COPY` line, then halt. No prompt. |
| Shell image, not in the socket | `/Users/phillip/Container/ubuntu-data/rom-backups/sc131-yash.bin`, 524288 bytes, sha256 `7c1e4c068bbfdede7c31d76cc249d33ed565c124bab79db5c4489ba41b12cf2a` | `SC131 yash`, then `> `. |
| Committed ROM | `rom/sc131.bin`, sha256 `aab815172163e18078c2e0dac09e1e2340d2b77cdd358f144023f6011b1a1205` | The smoke image. It halts. It does not enter the shell or the loader (`docs/rom/rom-layout.md`). |

The shell image is the 64 KB monitor at address 0 and `rom/sc131.bin` from `0x10000` to the end (`src/monitor/pack.py`). Packing does not write the socket. Do not burn it unless that was asked for. The rollback for the chip that is in U1 is `rom-backups/known-good-romwbw.bin`, sha256 `8d743d54c1e88dd363e5688f78fb8815e4f4a347fa0d33b5f427d7389abdbb55`.

## For an agent

Build and prove on the Ubuntu container. The repository is `/data/microkernel-z180` there and `/Users/phillip/Container/ubuntu-data/microkernel-z180` on the Mac. Programmer and serial stay on the Mac.

```
hc exec --on ubuntu --timeout 200 -- bash -lc 'cd /data/microkernel-z180 && make monitor-check'
```

The last line is `PASS`. This proof is not part of `make check`.

`z88dk-ticks -mz180` keeps the built-in Z180 MMU. The host model must not define `memory_read`. `io_out` returns `-1` for the MMU ports (`0x38`, `0x39`, `0x3A`, `0x3F`) so the emulator still sees `CBR`, `BBR`, `CBAR`, and `ICR` (`tests/models/shell-monitor.lua`).

The console holder is the existing `rc-screen` session. Do not open a second screen on the FTDI. Do not use `rc-screen --stuff` for raw bytes. Write host-to-board bytes to the PTY slave. Lines from the board end in LF. Take a transcript with `rc-screen --hardcopy`. On macOS, `cat -v` shows the bytes. `cat -A` does not.

Programmer, when a burn has been asked for:

- Part name for minipro 0.7.4 is `SST39SF040`. `SST39SF040@DIP32` is not in that database.
- `rc-burn` with no `-p` selects `SST27SF256@DIP28`. That is the wrong part.
- `rc-burn` passes `-y`. A wrong ID does not stop the erase. Read the ID first. `0xBFB7` is this flash. `0xFFFF` is an empty socket. Overcurrent protection means the chip is in backwards. Power the programmer down and reseat it. Do not retry the same seating.
- A `.bin` must be 524288 bytes. A short file is rejected, and a write erases the whole device.
- Seat the 32-pin DIP in the 40-pin ZIF with the notch toward the lever. The 32 pins are the ones farthest from the lever. The 8 positions nearest the lever stay empty.

## Banks

`CBAR` is `0xF0`. Logical `0x0000`–`0xEFFF` is the `BBR` bank. Logical `0xF000`–`0xFFFF` is common (`CBR` `0xF0`).

`BBR` `0xF0` aliases that common page. It is not a CP/M bank (`src/monitor/monitor.asm:25`).

| Number | `BBR` | Use |
| --- | --- | --- |
| 0 | `0x00` | This shell, in flash. Refused. |
| 1–6 | `0x90`, `0xA0`, `0xB0`, `0xC0`, `0xD0`, `0xE0` | Guest banks (`src/monitor/monitor.asm:522–533`). |
| 7 | `0x80` | System RAM (`src/monitor/monitor.asm:534–537`). |

`parse_bank` keeps the bank number. The add that builds `BBR` would otherwise leave that number in `A` (`src/monitor/monitor.asm:506–538`).

`mkb` copies 256 bytes from `page0_template`. Offset `0x0000` is `JP mon_break`. Offset `0x0005` is `JP bdos_unready`. The word at `0x0035` is `0xF000`. `bank_go` loads `SP` from `0x0035`. The JPs after `0x0005` are packed. They are not on the RST boundaries. `rmb` clears the warm lock only. `cpb` copies `0x0000`–`0xEFFF` and the lock, and refuses a copy onto itself.

## Commands

The prompt is LF, `>`, space. Names follow YAZ180 `yabios/main.c` (`src/monitor/monitor.asm:23`).

| Command | What it does |
| --- | --- |
| `mkb n` | Plant page zero and mark the bank warm. Prints `Initialised Bank: n`. |
| `rmb n` | Clear the warm lock. Prints `Deleted Bank: n`. |
| `cpb src dest` | Copy the bank. Prints `Cloned Bank: s into Bank: d`. |
| `initb n [hex]` | Enter the bank at hex, or at `0x0100`. The lock must be warm and byte 0 must be `0xC3`. |
| `loadb name n [hex]` | Read a root file into the bank. The origin must sit in `0x0100`–`0xEFFF`. |
| `saveb n name` | Write `0x0100`–`0xEFFF` (`0xEF00` bytes) to a root file. |
| `md n hex` | Print 16 bytes from the bank. |
| `disk` | Show card sectors and bytes. |
| `cpm` | Copy the ROM CCP into bank 7 and enter it. Prints `CP/M`. `exit` returns. |
| `format yes` | Cold-format the SD card as a superfloppy FAT32. Destroys a GPT layout, so a protective-MBR card demands a console retype of `yes` before any write; any other second token prints usage and does not write. |
| `xget name` | Receive one root file, XMODEM-128 checksum. |
| `banks` | Print banks 1–7 as warm (`W`) or cold (`C`). |
| `halt` | Print `HALT` and stop. |
| `help` | Print the full command, state, message, startup, and control listing. |
| `mkcpm name` | Make CP/M drive tree `name/A`–`name/P`. Prints `Initialised CP/M: name`, or `exists` when the name is taken, or usage with no name. |

`help` lists every command with its options, the bank states (`W` warm: initialised by `mkb`/`loadb`, ready to enter; `C` cold: never initialised or cleared by `rmb`), every operation message with its short meaning (`Initialised Bank`, `Deleted Bank`, `Cloned Bank`, `Cold bank`, `cold page`, `Bank 0 refused`, `FAT32`, `GPT protective MBR`, `format aborted`, `CP/M`, `format yes` usage, `no disk`, `no FAT`, `Waiting for XMODEM`, `bytes`/`sectors`, `timeout`, `cancelled`, `Loaded`, `Returned`, `HALT`, `A>`, `Exiting CP/M`), the startup lines (`SC131 yash` banner at reset and `JP 0`, `Ctrl-^ 0x1E or JP 0 returns here`), and the control codes (`CR 0x0D`/`LF 0x0A`, `BS 0x08`/`DEL 0x7F`, XMODEM `SOH 0x01` `EOT 0x04` `ACK 0x06` `NAK 0x15` `CAN 0x18`). The startup banner stays `SC131 yash` plus a `Type help` hint; `help` is the presentation change, command behavior is byte-identical.

`CALL 5` in a guest bank (no CCP) is `ld a,0xFF` / `ret`. In bank 7 (CCP), `CALL 5` is the console BDOS (`src/monitor/ccpimage.asm:55`): function 0 reloads the CCP via `ccp_warm`, 1/2/6/9/10/11/12/13/14/25/26/32 run the console/drive/DMA/user calls, others return `0xFF`.

`cpm` reloads on every entry path: `JP 0` plants `JP ccp_warm` at `0x0000` (`cpm_page0`), BDOS function 0 `JP ccp_warm` (`ccpimage.asm`), and TPA return reloads via `ccp_patch`: the DRI return `JP CMMND1` after `CALL 0100` at `0xE75A` is overwritten with `JP ccp_warm`, so a `RET` from the TPA copies the ROM image again, replants page zero, resets BDOS state (`bd_drive`, `bd_user`, `bd_dmaa` via the copy), and re-enters `0xE000` with `C=0`. After return/reset the bank is warm and the serial port is ready the moment the shell prompt returns.

`initb` switches `BBR` from common code, loads `SP` from `0x0035`, sets receive interrupt enable, enables interrupts, and jumps (`bank_go`). Ctrl-^ (`0x1E`) in the ASCI0 service routine jumps to the shell without returning (`src/monitor/monitor.asm:1417–1424`). Any other received byte is discarded. A guest that runs with interrupts disabled does not see Ctrl-^. Reset still enters the shell, because the shell is the image at physical 0.

## Disk

The card is the SC131 SD on the clocked serial port. Chip select is external port `0x0C`: `0x08` selects, `0x0C` releases (`src/monitor/z180.inc`). The CSI/O port is bit-reversed against the card. Command framing matches the CPM-IDE SD path. SDSC is refused. The capacity comes from a version-2 CSD, and `C_SIZE` uses bits 5–0 of CSD byte 7.

`format yes` writes a super-floppy FAT32 volume: boot sector at LBA 0 and 6, FSInfo at 1 and 7, two FATs, cluster 2 as the root. Free FAT entries are 0. The first twelve FAT bytes are `F8 FF FF 0F FF FF FF 0F FF FF FF 0F`. The cluster size is the largest of 64, 32, 16, 8, 4, 2, 1 that still yields a FAT32 cluster count. The host proof's card is 67584 sectors and lands on cluster size 1. A 16 GB card lands on 64.

`format yes` writes that superfloppy layout at LBA 0, and on a GPT card that destroys the protective MBR, the GPT header, and the entry array. So `fmt_guard` (`src/monitor/disk.asm`) reads LBA 0 before any write and scans the four primary MBR slots for `0xEE` — the same any-slot rule as the mount gate. A hit prints `GPT protective MBR` plus the `Retype yes to format` ask and reads one console line: the volunteered word `yes` retyped (exact, leading spaces skipped) proceeds; an empty or mismatched line prints `format aborted` and returns with no write run. A card with no protective slot formats without asking, and an unreadable sector 0 refuses like a missing card. Ctrl-^ at the ask returns to the shell with the card untouched. Accidental `format yes` invocations therefore never erase a partition table; a deliberate reformat pays one retype. Back up a GPT card before formatting it here.

`disk` matches the linked minifat walker's GPT verdicts: any of the four MBR slots holding `0xEE` wins the GPT walk, and the header, count, array, and entry checks decide the same way the mount does. The normative contract is upstream `libsrc/classic/minifat/mini-fat.md` as of the GPT rework; the monitor keeps its own display-only reader and cites that table instead of copying it.

`xget` speaks XMODEM-128 checksum. The receiver sends `NAK` (`0x15`) to start checksum mode. A block is `SOH`, the block number, its complement, 128 data bytes, and the sum. A duplicate block is acknowledged and not written. `CAN` (`0x18`) cancels. Thirty `NAK`s, then the transfer stops. The host side is `sx`. Names are 8.3 in the root directory. Replacing a name frees the old cluster chain, including an end mark of `0x0FFFFFF8`–`0x0FFFFFFF` (`src/monitor/fatfile.asm:518–527`).

`mkcpm` makes a drive tree the CP/M launch path can mount: one root directory plus `A` through `P` subdirectories, each with dot entries, growing the cluster chain as needed (`mk_cpm_tree`, `src/monitor/fatfile.asm`). It refuses an existing name instead of merging. The tree lives on the same card the monitor formats, so the command sits in the shell rather than in a guest: the disk the tree needs is the disk the shell owns.

`xm_getc` saves `HL`. The tick wait uses `HL`, and the packet pointer lives in `HL` across that wait (`monitor/monitor.asm`).

## Proof

`tests/shell/monitor/check.sh` assembles the image, runs it under `z88dk-ticks` to `mon_done`, and checks the transcript and the card dump. The scripted card carries a protective MBR, so `format yes` runs the gate four times: an empty retype aborts, a mistyped retype aborts, a retyped `yes` formats, and the next plain run finds the superfloppy VBR and formats without asking. The model dumps the card at the last refusal; that dump must still show the protective MBR at LBA 0, the `EFI PART` header at LBA 1, and none of the format's boot or FAT sectors written. The card then receives `HELLO.COM`, receives `SPIN.COM`, replaces `HELLO.COM`, receives `RET.COM` (`C9`, return), loads each into a bank, enters them, runs `help` and `banks`, enters the CCP, runs `RET` (return reloads via `ccp_patch`), runs `exit`, clones a bank, runs `mkcpm SYS`, and halts. `HELLO.COM` is `JP 0`, so the page-zero jump returns to the shell. `RET.COM` is `RET`, so the DRI return reloads the CCP before the next `A>` prompt. `SPIN.COM` is `EI` / `JR $`, and the model injects Ctrl-^ only after `BBR` is `0xA0` and receive interrupts are enabled. The checker requires the full `help` listing (every command, `W`/`C` states, operation messages, startup and control codes), the three hazard asks and two abort lines in the transcript, two `A>` prompts (return reload) plus `Exiting CP/M` (exit), the abort-time card dump with the protective MBR intact, the final card dump with `HELLO`, `SPIN`, and `RET` bodies, and the `SYS` tree with all 16 letter directories, dot entries, and the grown parent cluster.

Do not pass `-b lua`. Do not pass `-w`. `-w` makes ticks exit 1 after a run that reached `-end`. The checker wants exit 0 and no `counter limit` line.
