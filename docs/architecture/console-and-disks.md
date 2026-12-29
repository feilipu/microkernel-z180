# Console switch

The product shell is `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. CP/M clients 1 to 7 are `BBR` `0x80` through `0xE0`. `cpm` and `cpm n` print `Bank N` and give this port to the client. The shell waits with no port and does not print `>`. A running bank takes the port the same way. `rmb n` clears that bank from the shell prompt. There is no `con` command. The procedure of the nucleus is `docs/architecture/method-of-operation.md`.

## Switching consoles

At the shell, `Ctrl-[` (`0x1B`) moves the port that received the key to the next lower started client. `Ctrl-]` (`0x1D`) moves it to the next higher started client. The shell is in that ring. A client that has not been started is skipped. With no other started client, the port stays.

A client owner receives `0x1B` and `0x1D` as data. `ESC` and `GS` reach a CP/M program. From a client, `Ctrl-\` (`0x1C`) is the step prefix on cooked console calls: BDOS function 1, BDOS function 6, and the CCP keep it. `Ctrl-\ Ctrl-[` steps down and `Ctrl-\ Ctrl-]` steps up. The prefix is consumed. The byte after it is delivered when it is not one of those two keys. A lone prefix waits and is not delivered.

BIOS `CONIN`, BIOS `READER`, and BDOS function 3 are raw: every byte is data, including `0x1C`. XMODEM `/X0` reads its packet on BIOS `CONIN`, so the hostile `1C 1B`/`1C 1D` pairs in a file do not move the port and the console does not echo file bytes. The cost is that a `/X0` transfer cannot be stepped with the prefix; let it finish, send CAN, or reset. XMODEM `/X1` uses the same raw reader and keeps its cooked abort poll.

The shell may hold neither port. A step back onto the shell prints `Returned` and the prompt. ASCI0 starts on the shell. ASCI1 starts unbound. A task keeps one port. The lamp is on for the shell and off for a client.

There is no `con` command and no second byte. `xget` still stores `0x1B` and `0x1D` as file data.

![The port moves with `Ctrl-[` and `Ctrl-]`](../diagrams/console-switch.svg)
