; Measures the stub. code_bdos is ORG 0, so bdos_block_end is the
; byte length. CCP_ORG is 0xF000 minus that length. The dummies stay
; in this section and are not part of the length.

        INCLUDE "z180.inc"

        SECTION code_bdos
        ORG 0
        INCLUDE "bdos.asm"

wboot:
        ret
syscall:
        ret
report:
        ret
