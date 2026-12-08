# Console switch

The product shell is `BBR` `0xF0`, physical `0xF0000` to `0xFEFFF`. CP/M clients 1 to 7 are `BBR` `0x80` through `0xE0`. `cpm n` starts bank `n` and returns to the prompt. `rmb n` clears that bank. There is no `con` command. The procedure of the nucleus is `docs/architecture/method-of-operation.md`.

In the yash file, bank 7 is `BBR` `0x80`. That file is not this map.

## Switching consoles

Ctrl-[ (`0x1B`) moves the port that received the key to the next lower started client. Ctrl-] (`0x1D`) moves it to the next higher started client. The shell is in that ring. A client that has not been started is skipped. The key is not delivered. With no other started client, the port stays.

The shell may hold neither port. A step back onto the shell prints `Returned` and the prompt. ASCI0 starts on the shell. ASCI1 starts unbound. A task keeps one port. The lamp is on for the shell and off for a client.

There is no `con` command and no second byte. `xget` still stores `0x1B` and `0x1D` as file data.

![The port moves with Ctrl-[ and Ctrl-]](../diagrams/console-switch.svg)

The yash file steps warm banks with the same two keys. That shell writes `BBR`. `md` and Ctrl-\ stay in that file.
