; Kernel-mode and task-entry interrupt paths for increment 4.
;
; Included by proof.asm. The code lives in Common Area 1.
;
; Register image, FreeRTOS Z180 port order (portSAVE_CONTEXT_IN_ISR):
;   AF, synthesized IFF (ld a,0x7F / inc a sets P/V; ld a,i would see
;   the flag the acknowledge just cleared), BC, DE, HL,
;   AF', BC', DE', HL', IX, IY.
; Hardware has already pushed PC. The stub has already pushed AF.
;
; Task entry, taken when in_kernel is clear, is that image on the task
; stack, then the map/load: hold SP, write BBR = BANK_0, store SP, BBR
; and I in the TCB, load the kernel stack, set in_kernel. No ei sits
; between the load and the flag.
;
; Kernel-mode entry, taken when in_kernel is set, pushes the same image
; on the stack it found (the kernel stack) and returns on that stack.
; It does not read or write pxCurrentTCB, the saved task SP, or BBR.
;
; PRT clear is the shipped asm_system_tick pair: read TCR, then TMDR0L.
; ASCI service is the shipped asm_asci*_interrupt receive loop: STAT,
; RDR, error drop, drain while RDRF. The ring and the driver's own
; ei/ret stay in that driver. This top half stores the byte and sets
; asci0_rx_wake or asci1_rx_wake.
;
; Two scheduler writes of BBR, and no others in this file:
;   task_bbr_system  maps BANK_0. SP is in HL across that out0.
;   task_bbr_task    maps the task. SP is in HL across that out0.
; No push, call, or ld sp sits between either out0 and the ld sp that
; follows it. Kernel-mode has neither write.

entry_start:

; Vector stubs. AF is the first word of the image, on the current stack.
prt0_isr:
        push af
        ld a, SRC_PRT
        jr isr_join
asci0_isr:
        push af
        ld a, SRC_ASCI0
        jr isr_join
asci1_isr:
        push af
        ld a, SRC_ASCI1

isr_join:
        ld (isr_source), a
        ; Synthesize "interrupts were enabled". P/V is the bit jp po reads.
        ld a, 0x7F
        inc a
        push af
        push bc
        push de
        push hl
        exx
        ex af, af'
        push af
        push bc
        push de
        push hl
        push ix
        push iy

        ld a, (in_kernel)
        or a
        jp nz, kmode_entry

; ----- task entry: image is on the task stack; map and load -----
task_entry:
        ld a, (gap_arm)
        or a
        jr z, task_gap_ok
        ld hl, gap_task
        call inc32
        xor a
        ld (gap_arm), a
        jp fail_gap
task_gap_ok:
        ; Still the task bank. A kernel SP here is the N1 bug.
        ld hl, 0
        add hl, sp
        ld a, h
        cp 0xF0
        jp nc, fail_sp

        ld a, (TASK_CANARY)
        cp CANARY_TASK
        jp nz, fail_canary_task

        in0 a, (BBR)
        ld c, a
        ld a, i
        ld b, a

task_bbr_system:
        ; Scheduler BBR write 1 of 2. Map BANK_0. SP stays in HL.
        ld a, BBR_SYSTEM
        out0 (BBR), a
        ld de, (pxCurrentTCB)
        ld a, l
        ld (de), a
        inc de
        ld a, h
        ld (de), a
        inc de
        ld a, c
        ld (de), a
        inc de
        ld a, b
        ld (de), a

task_entry_sp:
        ; Kernel stack first.
        ld sp, STACK_TOP
        ; Then the flag. No ei until both of those stores have retired.
        ld a, 1
task_entry_flag:
        ld (in_kernel), a

        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel

        ld hl, task_entries
        call inc32

        ld a, (isr_source)
        cp SRC_PRT
        jp z, tick_from_task
        call serve_source
        jp task_resume

; PRT from a task. Clear the timer, let the proof arm the gap plant,
; and only then enable. The decision runs with interrupts on.
tick_from_task:
        in0 a, (TCR)
        in0 a, (TMDR0L)
        call tick_hook
        ; Flag-plus-stack before enable (N1).
        ; task_entry_sp loaded STACK_TOP. task_entry_flag set in_kernel.
        ; TCR has been read, so the PRT flag is clear before this ei.
        ; UM0050 Table 47 note 7: interrupts are not sampled at the end
        ; of EI, so this jp is the landing and still runs masked. The
        ; sample is the first instruction of decision. A nop would move
        ; that sample onto the following call.
        call require_k_enable
tick_enable:
        ei
        jp decision

; ----- kernel-mode: image was pushed on the kernel stack -----
kmode_entry:
        ; Do not load SP. Do not write BBR. Do not touch pxCurrentTCB
        ; or the TCB's saved task SP. The canary is checked again in
        ; require_k_enable, immediately before the enable.
        ld hl, nest_depth
        inc (hl)
        ld a, (hl)
        cp 5
        jp nc, fail_nest
        ld hl, nest_max
        cp (hl)
        jr c, kmode_depth_ok
        ld (nest_max), a
kmode_depth_ok:
        ld hl, kmode_count
        call inc32

        ld a, (gap_arm)
        or a
        jr z, kmode_not_gap
        ld hl, gap_kmode
        call inc32
        xor a
        ld (gap_arm), a
kmode_not_gap:
        call serve_source

        ; Flag-plus-stack before enable (N1).
        ; This entry pushed on the kernel stack it found. in_kernel was
        ; already set by the task entry that owns the stack. The enable
        ; lets a second source nest on that same stack.
        ; UM0050 Table 47 note 7: no sample at the end of EI. The jr
        ; is the landing and still runs masked, so the sample is this
        ; di. One nested source can be accepted there. The pop runs
        ; only after di has cleared IEF1.
        call require_k_enable
        ld hl, nest_depth
kmode_ei:
        ei
        jr kmode_di
kmode_di:
        di
        dec (hl)

kmode_pop:
        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ex af, af'
        exx
        pop hl
        pop de
        pop bc
        pop af
        jp po, kmode_iff
        pop af
        ; Flag-plus-stack before enable (N1).
        ; require_k_enable passed at kmode_ei. This path does not clear
        ; in_kernel and does not load a new SP. The restored IFF is on.
        ; AF is popped before the enable, so a ticks entry in this
        ; window (no EI delay) sees a whole image and the kernel stack.
kmode_ei2:
        ei
        jp kmode_ret
kmode_iff:
        pop af
kmode_ret:
        reti

; in_kernel is set, SP is the kernel stack, IFF is still off.
; HL and AF are scratch. Does not return on failure.
require_k_enable:
        ld a, (in_kernel)
        or a
        jp z, fail_flag
        ld hl, 0
        add hl, sp
        ld a, h
        cp 0xFF
        jp nz, fail_sp
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel
        ret

; Pop the image, load the task, then enable. in_kernel is cleared only
; after ld sp has the task stack, and only while IFF is still off.
; The PRT decision returns with interrupts on, so this epilogue turns
; them off before it moves SP or the flag.
task_resume:
        di
        ld a, (nest_depth)
        or a
        jp nz, fail_nest
        ld a, (KERNEL_CANARY)
        cp CANARY_KERNEL
        jp nz, fail_canary_kernel

        ld hl, (pxCurrentTCB)
        ld e, (hl)
        inc hl
        ld d, (hl)
        inc hl
        ld c, (hl)
        inc hl
        ld b, (hl)
        ex de, hl
        ld a, h
        cp 0xF0
        jp nc, fail_sp

task_bbr_task:
        ; Scheduler BBR write 2 of 2. Map the task. SP stays in HL.
        ld a, c
        out0 (BBR), a
        ld sp, hl
        ld a, b
        ld i, a

        pop iy
        pop ix
        pop hl
        pop de
        pop bc
        pop af
        ex af, af'
        exx
        pop hl
        pop de
        pop bc
        pop af
        jp po, task_resume_iff
        xor a
        ld (in_kernel), a
        pop af
task_resume_ei:
        ; Flag-plus-stack before enable (N1).
        ; task_bbr_task has loaded the task SP. in_kernel was just
        ; cleared, so this ei is the task resume, not a kernel enable.
        ; The kernel enables are tick_enable, kmode_ei and kmode_ei2,
        ; and each of those runs only after task_entry_sp and
        ; task_entry_flag. AF is already restored: ticks has no EI
        ; delay, and an entry here is a new task entry on the task stack.
        ei
        jp task_resume_ret
task_resume_iff:
        xor a
        ld (in_kernel), a
        pop af
task_resume_ret:
        reti

; Device service. Interrupts are off. BC is scratch; the image holds
; the interrupted BC. One source per entry, so a second port nests
; instead of being drained here.
serve_source:
        ld a, (isr_source)
        cp SRC_ASCI0
        jr z, serve_asci0
        cp SRC_ASCI1
        jr z, serve_asci1
        cp SRC_PRT
        ret nz

; Nested PRT. Clear it and return. Do not run the decision, and do not
; touch the TCB: the outer task entry is the one dispatcher.
serve_prt_nested:
        in0 a, (TCR)
        in0 a, (TMDR0L)
        ld hl, nested_prt
        call inc32
        ret

serve_asci0:
        in0 a, (STAT0)
        ld c, a
        tst STAT_RDRF
        ret z
        in0 a, (RDR0)
        ld b, a
        ld a, c
        and STAT_ERR
        jr nz, asci0_error
        ld a, b
        ld (asci0_last), a
        ld hl, rx0_sum
        call add8_u32
        ld hl, rx0_count
        call inc32
        ld a, 1
        ld (asci0_rx_wake), a
        jr serve_asci0
asci0_error:
        ld hl, ovrn0_count
        call inc32
        in0 a, (CNTLA0)
        and 0xF7
        out0 (CNTLA0), a
        jr serve_asci0

serve_asci1:
        in0 a, (STAT1)
        ld c, a
        tst STAT_RDRF
        ret z
        in0 a, (RDR1)
        ld b, a
        ld a, c
        and STAT_ERR
        jr nz, asci1_error
        ld a, b
        ld (asci1_last), a
        ld hl, rx1_sum
        call add8_u32
        ld hl, rx1_count
        call inc32
        ld a, 1
        ld (asci1_rx_wake), a
        jr serve_asci1
asci1_error:
        ld hl, ovrn1_count
        call inc32
        in0 a, (CNTLA1)
        and 0xF7
        out0 (CNTLA1), a
        jr serve_asci1

; HL = first byte of a 4-byte little-endian counter. Preserves HL.
inc32:
        push hl
        push bc
        ld b, 4
inc32_loop:
        inc (hl)
        jr nz, inc32_done
        inc hl
        djnz inc32_loop
inc32_done:
        pop bc
        pop hl
        ret

; Add A into the 4-byte little-endian sum at HL. Preserves BC and HL.
add8_u32:
        push hl
        push bc
        add a, (hl)
        ld (hl), a
        jr nc, add8_done
        ld b, 3
add8_carry:
        inc hl
        inc (hl)
        jr nz, add8_done
        djnz add8_carry
add8_done:
        pop bc
        pop hl
        ret

spur_isr:
        push af
        ld hl, spur_hits
        inc (hl)
spur_ei:
        ; Flag-plus-stack before enable (N1).
        ; Unused vector. in_kernel and SP are left as the source found
        ; them. Kernel enables still require task_entry_sp and
        ; task_entry_flag; this ei only returns from a spur.
        pop af
        ei
        reti

; Common state the entry and the decision share.
pxCurrentTCB:   defw 0
in_kernel:      defb 0
nest_depth:     defb 0
nest_max:       defb 0
isr_source:     defb 0
gap_arm:        defb 0
pair_done:      defb 0
pair_base:      defb 0
asci0_rx_wake:  defb 0
asci1_rx_wake:  defb 0
asci0_last:     defb 0
asci1_last:     defb 0
task_blocked:   defb 0

kmode_count:    defb 0, 0, 0, 0
task_entries:   defb 0, 0, 0, 0
gap_kmode:      defb 0, 0, 0, 0
gap_task:       defb 0, 0, 0, 0
nested_prt:     defb 0, 0, 0, 0
rx0_count:      defb 0, 0, 0, 0
rx1_count:      defb 0, 0, 0, 0
rx0_sum:        defb 0, 0, 0, 0
rx1_sum:        defb 0, 0, 0, 0
ovrn0_count:    defb 0, 0, 0, 0
ovrn1_count:    defb 0, 0, 0, 0
spur_hits:      defb 0

entry_end:
