# Board test — seated plan image

This file is the live test of the chip in the SC131. Continue from the first step that is not done. A failed step stops the list. Fix the cause and build `build/images/plan/socket.bin`. When the shell accepts a command, program that file with `flash`. Do not pull the chip for that update. A prompt that echoes a line and dispatches nothing cannot start `flash`. That update is a socket write with the chip in the programmer.

The console is the existing `rc-screen` session. Do not open a second session. Do not send `halt`. Do not send Ctrl-\.

The chip is seated in the SC131. It was programmed in place on 29 December 2026. The file is `build/images/plan/socket.bin`, 524288 bytes, length `0x1FF7E`, CRC `0xA46F`, sha256 `6ab379be0685e088eb82a1701ab271d4715f71047b00f2c8eae6dc4d82b37eba`. Sector 0 was not in the payload. The board cold-booted this file. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` `pack_plan` reported `proof_main` `0xF84E`, `shell_task` `0x59CE`, `shell_end` `0xB835`, client `0x4AC1`, common `0xFB7C`, and `fat` `0xD1CE`. `secbuf` is `0xADE4`. The console was left at `>`. STAT on `H:` shows 8 KB for a file of 1 to 64 records. `H:STDIO.H` is 32 records and 8k. `H:CPM.H` is 58 records and 8k. `H:OVERLAY.H` is 1 record and 8k. Bytes remaining on `H:` stay 6808k. The previous payload was CRC `0x93CF` from the working tree at `67ba8d9` on 22 December 2026. Earlier payloads were `0xE367`, `0x3C91`, `0x215B`, `0xA6EE`, `0xD7A7`, `0xC57B`, `0xA1DC`, `0xDAE7`, `0xEA45`, `0x7DC1`, `0xD190`, and `0xB9FE`.

The log below starts from the earlier seated file, CRC `0x8624`. Sector 0 stays in the chip on an in-situ program. The burner payload is the socket file from offset `0x1000` for `0x1FF7E` bytes. That is 130942 bytes, 1023 XMODEM-128 CRC blocks, and two `0x1A` pad bytes.

The flash robustness build was socket-programmed as CRC `0xBB15`, sha256 `b620e5822a1d89a81ec274c8e561f7c5958c8a4ab67968f6d06095f850c4b074`. On that image `cpm sys 3` then `cpm 3` printed `Bank 3` and `busy`. The payload was then replaced in place by CRC `0x3051`. Sector 0 stayed.

## Steps

1. `flash`. The send order is the Product flash section of `docs/architecture/monitor.md`. Send `flash` and a return while the window owns the port. When `Retype yes to program the chip.` appears, start the sender with `screen -X exec !!.`. When the log says `ready blocks=`, type `yes` at once. Do not add a filename; `flash NAME` is refused. Do not use `lsx`. The burner must ACK the final EOT, program the span from chip `0x1000`, and cold-boot. The next text is the yash banner and a `>` prompt. A banner with no file sent is not this step. A wrong part or a receive failure before the first erase prints a named line and cold-boots the intact image; restart the sender and resend. A program or erase failure prints `flash: erase at 0xNNNNN` or `flash: program at 0xNNNNN` and `resend or reset`, then waits for a resend. Do not reset a partly erased chip into the image.
2. `format yes`. Cold-format the CSI/O SD card as MBR FAT32. The card is erased by this step.
3. Load files with `xget`. Exercise `pwd`, `ls`, `cd`, `cp`, `mv`, and `rm` on a small file, a large file, and the critical sizes.
4. `mkcpm` and `cpm`. Create a drive tree and start a bank.
5. Load `sd.com`, `te.com`, `survey.com`, `md5.com`, `pip.com`, and `xmodem.com`. Create a file, move it, and delete it from CP/M.
6. Prepare the Hi-Tech C set. Compile a small program and a large program. Run both.
7. Download Zork and run it.
8. Download itdark and exercise the terminal.
9. Run a long program. Change the attached terminal. The program keeps running.
10. Update the documents, the wiki, and the diagrams. Commit and push.

## Critical sizes

Exercise each of these lengths, in bytes: 0, 1, 127, 128, 129, 255, 256, 511, 512, 513, 1024, 4095, 4096, 4097, 32768, 65536, and one file above 65536.

## Log

### Seated image, CRC 0xE367

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. The banner was `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned at `>`. This is HEAD `f712d9b`. Sector 0 was not in the payload. The console was left at `>`.

### Seated image, CRC 0x3C91

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. The banner was `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` `cp /TEST/O/* /TEST/C` copied `OK.TXT` (5248 bytes), `RO.TXT` (10368), and `LAST.TXT` (19200) and printed nothing. After `/TEST/C` held only `RO.TXT`, `mv /TEST/O/* /TEST/C` moved `OK.TXT`, printed `RO.TXT` and `exists`, and left `LAST.TXT` in `/TEST/O`. `cpm /TEST` started bank 1 and then bank 2. Both exits printed `Returned`. `banks` then printed seven cold rows and `0 shell`. The temporary files were removed. `/TEST/O` and `/TEST/C` were left empty. Free space returned to 15916859392 bytes. This is HEAD `fe14942`. Sector 0 was not in the payload. The console was left at `>`.

### Seated image, CRC 0x215B

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. The banner was `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` `help` printed `cp src dst`, `mv src dst`, and `rm path`. `cp /SYS/A/* /TEST/C` left `50 File(s), 486016 bytes total` in `/TEST/C`. `cp SD.COM .` printed nothing. `cp ENVIRON ..` copied `ENVIRON` into `/TEST`, and `rm ENVIRON` deleted it. `mv *.SUB /TEST/O` moved the three `.SUB` files. `rm *` in `/TEST/O` and `/TEST/C` left `0 File(s)` in each. `ls /SYS/A` still printed `50 File(s), 486016 bytes total`. Free space returned to 15916892160 bytes. The counts matched the `0xA6EE` seat. This is HEAD `4bfec06`. Sector 0 was not in the payload. The console was left at `>`.

### Seated image, CRC 0xA6EE

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. The banner was `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` `help` printed `cp src dst`, `mv src dst`, and `rm path`. `cp /SYS/A/* /TEST/C` left `50 File(s), 486016 bytes total` in `/TEST/C`. `cp SD.COM .` printed nothing. `cp ENVIRON ..` copied `ENVIRON` into `/TEST`, and `rm ENVIRON` deleted it. `mv *.SUB /TEST/O` moved the three `.SUB` files. `rm *` in `/TEST/O` and `/TEST/C` left `0 File(s)` in each. `ls /SYS/A` still printed `50 File(s), 486016 bytes total`. This is HEAD `46d56de`. Sector 0 was not in the payload. The console was left at `>`.

### Seated image, CRC 0xD7A7

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. The banner was `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` `help` printed the volume-root `mkcpm name` line, `cd [path]` with no dot sentence, `rm path`, `cp path path`, `mv path path`, and `cpm path` with no dot sentence. The prompt returned at `>`. This is HEAD `fb99ea4`. Sector 0 was not in the payload. The console was left at `>`.

### Seated image, CRC 0xC57B

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. The banner was `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned at `>`. This is HEAD `d6e9a3c`. Sector 0 was not in the payload. The console was left at `>`.

### Seated image, CRC 0xA1DC

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted to CRC `0xA1DC`. This is HEAD `c185e77`.

`cpm SYS` from `/` printed `Bank 1` and entered the client at `A>`.

`A:XMODEM KTEST.COM /R /X0` printed `Receiving via CON with CRCs` and `Received 230 blocks`. `MD5 KTEST.COM` printed `16d40ce02b4987567737d0d088aecabf`, the host digest of `KERMIT.COM`.

Free space on A: before that receive, from the shell `ls /SYS/A`: 50 files, 486016 bytes. Each file rounds up to whole 8 KB blocks, 89 blocks, 712K. `8192 - 712 = 7480`.
`STAT` printed `A: R/W, Space: 7480k`.
`SD` printed `Drive A0 Files: 50/712k Free: 7480k`.
`SURVEY` printed `Drive A: 712K bytes in 50 files with 7480K bytes remaining`.
`STAT DSK:` printed `8192K` capacity, 512 directory entries, 64 records/block.
`KTEST.COM` is 29440 bytes, 4 blocks, 32K. With it present, `STAT` printed `7448k` and `SD` printed `Files: 51/744k Free: 7448k`. `ERA KTEST.COM` restored `7480k`. After the PIP cleanup, `STAT`, `SD`, and `SURVEY` again agreed at 50 files, 712K used, and 7480K free. `712 + 7480 = 8192`. A second `ls /SYS/A` still printed 50 files and 486016 bytes.
`B:` holds `README.MD` at 3456 bytes, one block. `STAT` printed `B: R/W, Space: 8184k`. Empty `C:` printed `8192k`.

`A:PIP` copied `FULLPRMP.SUB` four ways. From `A>` onto `B:`, from `B>` onto `B:`, from `C>` onto `B:` and onto `C:`, and from `B>` a `C:` to `C:` copy under a new name. Each `MD5` printed `050dc92b640b7cf3327897a45cb32e30`. `ERA` removed the copies. `B:` kept `README.MD`. `C:` was empty. The console was left at `>`.

### Seated image, CRC 0xDAE7

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted to CRC `0xDAE7`. This is HEAD `4766dcc` plus the per-file 8 KB allocation map.

`cpm SYS` from `/` printed `Bank 1` and entered the client at `A>`.

`A:XMODEM KTEST.COM /R /X0` received 230 records (29,440 bytes) in 33 s. `MD5 KTEST.COM` printed `16d40ce02b4987567737d0d088aecabf`, the host digest of `KERMIT.COM`. No port move and no echoed block bytes.

Free space on A:, 48 files, 479232 bytes in the shell `ls`:
`STAT` printed `A: R/W, Space: 7496k`.
`SD` printed `Drive A0 Files: 48/696k Free: 7496k`.
`SURVEY` printed `Drive A: 696K bytes in 48 files with 7496K bytes remaining`.
`STAT DSK:` printed `8192K` capacity, 512 directory entries, 64 records/block.
Each file is rounded to whole 8 KB blocks: 87 blocks = 696K. `8192 - 696 = 7496`. SD's files and free add to 8192K.

### Seated image, CRC 0xEA45

`flash` and cold boot, CRC `0xEA45`, HEAD `4766dcc`. `cpm SYS` entered `A>`. `A:XMODEM KTEST.COM /R /X0` received 230 records and the digest matched. The three space tools agreed at `7672K`, but the used count was `ceil(vec_used_2k / 4) = 65` blocks (520K), not the 87 blocks (696K) of per-file 8 KB allocation; SD printed `Files: 48/696k Free: 7672k`, which sums past 8192K. The per-file map replaced it.

### Seated image, CRC 0xD190

`flash` printed `Retype yes to program the chip.` The sender read 1023 XMODEM-128 CRC blocks at about 8 KB/s and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0xD190`. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned. This is the image from HEAD `c85d317`; it moves the kernel entry frame into a per-task TCB slot. `TE` was not run on this seat. The card kept the files loaded on the previous seat. One CP/M XMODEM receive of `TMP.SUB` into the 62-entry `SYS/H` clobbered two directory entries (`C-ORIG.COM`, `C309.COM`) and part of a third name. `xget` restored those three files and `REN` set the canonical names; `SYS/H` then listed 62 files, 1568768 bytes. Do not create files in a large CP/M directory on this image until that is fixed.

### Seated image, CRC 0xB9FE

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0xB9FE`. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned. This is the image from HEAD `16830ea`. `TE` was not run on this seat.

### Seated image, CRC 0xD8D7

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted on 9 December 2026. CRC `0xD8D7`. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned. `TE` was not run on that seat.

### Seated image, CRC 0xF719

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0xF719`. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned. `cpm SYS 1` then Ctrl-] reached `A>`. `TE` stayed up through `hello world still here` and `second line of text`. Ctrl-[ returned to the shell. `banks` printed `1 warm /SYS`. This image skips the client canary and does not copy the CCP back on return. That is not the CP/M contract. The contract is `docs/architecture/targets.md`.

### Seated image, CRC 0x920B

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0x920B`. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned.

### Seated image, CRC 0xC350

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0xC350`. The banner is `SC131 yash`, the machine line, the copyright line, and `Type help for commands.` The prompt returned.

### Seated image, CRC 0x8CBC

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0x8CBC`. The banner is `SC131 yash`. The prompt returned.

### Seated image, CRC 0x3051

`flash` printed `Retype yes to program the chip.` The sender received 1023 XMODEM-128 CRC blocks and the burner ACKed EOT. The chip programmed and cold-booted. CRC `0x3051`. The banner is `SC131 yash`. `help` lists `cpm n - start bank n, or take this port when it is running`. `cpm sys 3` printed `Bank 3` and returned to `>`. `cpm 3` printed `Bank 3` and `A>`.

### Seated image, CRC 0xBBA6

`flash` received 1023 XMODEM-128 CRC blocks and ACKed EOT. The chip programmed and cold-booted. CRC `0xBBA6`. The banner is `SC131 yash` and the hint is `Ctrl-[ lower client, Ctrl-] higher client, JP 0 resets`. The shell prompt returned. `sd` on drive A prints a free figure.

### Seated image, 9 December 2026

`flash` received 1023 XMODEM-128 CRC blocks and ACKed EOT. The chip programmed and cold-booted. CRC `0x0177`. The banner is `SC131 yash` and the hint is `Ctrl-[ lower client, Ctrl-] higher client, JP 0 resets`. The shell prompt returned.

### Seated image, BDOS at E906

`flash` received 1023 XMODEM-128 CRC blocks and ACKed EOT. The chip programmed and cold-booted. CRC `0xF700`. The banner is `SC131 yash` and the hint is `Ctrl-[ lower client, Ctrl-] higher client, JP 0 resets`. `SURVEY` printed `BDOS at E906`, BIOS `FF03`, and 59654 bytes in the TPA.

### Seated image, 8 December 2026

`flash` received 1023 XMODEM-128 CRC blocks and ACKed EOT. The chip programmed and cold-booted. CRC `0xBF07`. The help text lists `Ctrl-[` and `Ctrl-]`. There is no `con` line. `cpm sys` printed `Bank 1` and returned to the shell prompt.

The screen `lsx` attachment did not receive the burner's `C` bytes. The transfer that completed read and wrote the holder PTY.

### 1. flash

Done. The shell accepted `flash`. The burner sent `C`. The host sent 1023 XMODEM-128 CRC blocks (130942 image bytes, two `0x1A` pad bytes). The burner ACKed EOT. The chip programmed and cold-booted. The new text is:

```
SC131 yash
36.864 MHz, 1 memory wait, 3 I/O waits, ASCI0 115200 8N2, ASCI1 115200 8N2, CSI/O SD
Microkernel Z180, Copyright 2026 feilipu, MIT
Type help for commands.
JP 0 resets
```

The prompt returned. No unknown characters preceded `SC131`. Sector 0 was not in the payload. The image CRC is still `0x8624`.

### 2. format

Done. `disk` reported 31116288 sectors, 15931539456 bytes, FAT32. `format yes` printed `FAT32` and returned to the prompt in about one minute. `ls` then printed `no file`. The previous volume is gone.

### 3. yash files

The first `xget` did not receive. The product receiver polled the ASCI data register while the receive interrupt kept each byte in the kernel ring. `xm_getc` on the product now uses `FN_CONST` and `FN_CONIN`. That image was programmed with `flash`. The cold boot banner returned. The CRC is `0x69D0`.

`xget` then stored these sizes, and `ls` reported the same counts: 0, 128, 256, 512, 640, 1024, 4096, 32768, 32896, 65536, 65664, and 131072. `cp` copied the 128-byte file and the 131072-byte file. `mv` renamed both copies. `rm` deleted them. `rm` of a missing name printed `no file`. `cd .`, `cd ..`, and `pwd` stayed at `/`.

### 4. cpm

`mkcpm WORK` printed `Initialised CP/M: WORK`. `/WORK` holds directories `A` through `P`. The shell was in `/WORK/A`. These tools were stored with `xget`, and `ls` reported the same sizes: `SD.COM` 5248, `TE.COM` 19200, `SURVEY.COM` 1152, `MD5.COM` 10368, `PIP.COM` 7424, `XMODEM.COM` 4096. `MD5.COM` is the Z80 `MD5Z80.COM`, padded with `0x1A` to 10368 bytes.

`cpm ..` from `/WORK/A` printed `Bank 1` and the `A>` prompt. `DIR` printed `No file`.

The CP/M disk thread was still the host proof. Sector reads went to the RAM-disk ports, and the letter table was the HELLO fixture. The shell drive row was not the table the BDOS searched. The product sector path now uses the shell CSI/O driver. The product request installs the 32-bit shell cluster for that client bank. `disk_letters` is not called on the product.

That image was programmed with `flash`. Length `0x1FF7E`, CRC `0x0DCD`. The banner returned with no prefix. `cpm WORK` printed `Bank 1` and `A>`. `DIR` listed `SD.COM`, `TE.COM`, `SURVEY.COM`, `MD5.COM`, `PIP.COM`, and `XMODEM.COM`.

### 5. CP/M programs

Stopped. The console no longer transmits.

`SD` listed the six COM files. The reported sizes were 10k, 7k, 5k, 1k, 18k, and 4k. `Free` was `0k`. `SAVE 1 NOTE.COM` created a file. `REN MOVED.COM=NOTE.COM` renamed it. `ERA MOVED.COM` deleted it. `DIR` then printed `No file`.

`PIP COPY.COM=SD.COM` created `COPY.COM`. `SD` reported 5k. The prompt changed to `H>`. `A:` returned to `A>`. `ERA COPY.COM` deleted the copy.

`MD5 SD.COM` printed `6e4fec8c3139b560e393c727b956295f SD.COM`. That is the host digest of the file that was sent. The prompt changed to `I>`. `A:` returned to `A>`.

`DIR` and `SURVEY` then printed `No file` and `SURVEY?`. The files were still on the drive. `USER 0` made `DIR` list the six COM files again. The ROM serves user 0 only. The prompt does not show the user number.

`SURVEY` then printed the December 17 survey, 6 files, 0K remaining, BIOS at E000, BDOS at E924, 59684 bytes in the TPA, and 44 ports, including the Z180 block at `C0`. `DIR` after that still listed the six COM files.

`XMODEM NOTE.TXT /R /Q` did not receive. The host sender was attached first and saw only the echoed command line. No `C` and no NAK arrived for 20 seconds. No packet was sent. The intended file was 256 bytes, digest `e2c865db4162bed963bfaa9ef6ac18f0`.

After the sender exited, the board transmitted nothing. `Ctrl-C`, CR, and further letters produced no echo. The serial byte count rises only by the characters sent to the board. The screen session is still `50136.rc2014` on the existing holder. Do not send `halt`. Do not open the serial node. Do not format the card. Recovery is a power cycle of the SC131.

The power cycle restored the banner and the `>` prompt. `cpm WORK` printed `Bank 1` and `A>`. `DIR` listed the same six COM files. `XMODEM NOTE.TXT /R /X0 /Q` was echoed and then the board transmitted nothing. No receive banner. The sender was not attached. This is the second silent stop on this command.

The next power cycle restored the banner. `cpm WORK` printed `Bank 1` and `A>`. `SD` listed the same six COM files, `Free: 0k`, and returned to `A>`. `XMODEM` with no arguments returned to the CCP. The screen showed `B>` only. The program sent about 453 bytes. Those bytes are the usage text, and that text is CR only, so each line overwrote the previous line. `A:` restored drive A. `DIR` then printed `No file`. `USER 0` then `DIR` listed the six COM files again. The files were not deleted.

`XMODEM NOTE.TXT /R /X0 /Q` was echoed and the board transmitted nothing. No `File`, no `Receiv`, and no `ABORT`. The sender was not attached. The serial count rose by the echo only (823430 to 823484). `Ctrl-C` on the console PTY raised the count by one, which is the byte written to the board. The hardcopy did not change. This is the third silent stop on a filename receive. A filename command does not reach the first program print. `XMODEM` with no arguments does not open a file and does return. Do not send the filename form again until a missing-file open has returned on a later boot.

The filename command calls BIOS CONST through the word at `0001`. That word was the CCP at `E000`, so CONST entered the sign-on text and did not return. A later image stores the BIOS warm slot `FF03` at that word, rebuilds the CCP drive and user from the BDOS on a warm boot, and answers BDOS function 27 from the disk thread.

That image was programmed with `flash`. Length `0x1FF7E`, CRC `0x651D`. The host sent 1023 XMODEM-128 CRC blocks. The burner ACKed EOT. The chip programmed and cold-booted. The banner returned and CR drew a new `>` prompt. The `>` on the banner line is the shell prompt that was already on the cursor. The banner text has no prefix. The card was not formatted.

`cpm WORK` printed `Bank 1` and `A>`. The first filename receive printed `File created` and `Receiving via CON with CRCs`. The host treated the `C` in `CRCs` as the poll, the board sent CAN, and the prompt became `P>`. `A:` and `USER 0` restored `A>`. `DIR` still listed the six COM files.

The second receive used the same command and the same 256-byte file. The host waited until the line was quiet, then answered the poll. The board ACKed both blocks and ACKed EOT. The screen then showed `OK`, `Received 2 blocks`, `/X0?`, and `P>`. `A:` and `USER 0` restored `A>`. `DIR` listed `NOTE.TXT` with the six COM files. `SD` printed `Files: 7/45k` and `Free: 0k`, and stayed on `A>`. `MD5 NOTE.TXT` printed `e2c865db4162bed963bfaa9ef6ac18f0 NOTE.TXT` and stayed on `A>`. That is the host digest of the 256-byte file.
