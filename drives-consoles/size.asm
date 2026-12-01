; Measures the stub. ORG 0, so bdos_block_end is the byte length.
; CCP_ORG is 0xF000 minus that length. The dummies are not part of it.
; The real bad-sector vectors live in the disk ROM, which this link omits.

        INCLUDE "z180.inc"

        ORG 0
        INCLUDE "bdos.asm"

syscall:
        ret
nu_fail:
        ret
badsctr:
        ret
badslct:
        ret
rodisk:
        ret
rofile:
        ret
