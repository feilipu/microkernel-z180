# Console switch

The product shell is `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. CP/M clients 1 to 7 are `BBR` `0x80` through `0xE0`. `cpm n` starts bank `n` and returns to the prompt. `cpm n` on a running bank gives this port to that bank, and the shell waits with no port. `rmb n` clears that bank. There is no `con` command. The procedure of the nucleus is `docs/architecture/method-of-operation.md`.

## Switching consoles

`Ctrl-[` (`0x1B`) moves the port that received the key to the next lower started client. `Ctrl-]` (`0x1D`) moves it to the next higher started client. The shell is in that ring. A client that has not been started is skipped. The key is not delivered. With no other started client, the port stays.

The shell may hold neither port. A step back onto the shell prints `Returned` and the prompt. ASCI0 starts on the shell. ASCI1 starts unbound. A task keeps one port. The lamp is on for the shell and off for a client.

There is no `con` command and no second byte. `xget` still stores `0x1B` and `0x1D` as file data.

![The port moves with `Ctrl-[` and `Ctrl-]`](../diagrams/console-switch.svg)
