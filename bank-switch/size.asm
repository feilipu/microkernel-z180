; Measures the stub. code_bdos is ORG 0, so bdos_block_end is the
; byte length. CCP_ORG is 0xF000 minus that length. The dummies stay
; in this section and are not part of the length.
; The real bad-sector vectors live in the disk ROM, which this link omits.

        INCLUDE "z180.inc"

        SECTION code_bdos
        ORG 0
        INCLUDE "bdos.asm"

syscall:
        ret
nu_fail:
        ret
com_mode:
        defb 0
bank_cons:
        defs 7, 0
badsctr:
        ret
badslct:
        ret
rodisk:
        ret
rofile:
        ret
