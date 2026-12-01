; Measures the stub. ORG 0, so bdos_block_end is the byte length.
; CCP_ORG is 0xF000 minus that length. The dummies are not part of it.

        INCLUDE "z180.inc"

        ORG 0
        INCLUDE "bdos.asm"

wboot:
        ret
syscall:
        ret
report:
        ret
