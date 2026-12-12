; Generated from the z88dk ASCI0 driver. Do not edit.
; SECTION and INCLUDE lines are removed so this assembles inside
; Common Area 1. Init frame is 8N2. See bank-loader/host/z88dk_adapt.py.

; /home/phillip/src/z88dk/libsrc/arch/z180/z180/asm_z180_push_di.asm

; ===============================================================
; Stefano Bodrato
; aralbrec: accommodate nmos z80 bug
; ===============================================================
;
; void z180_push_di(void)
;
; Save the current ei/di status on the stack and disable ints.
;
; ===============================================================


PUBLIC asm_z180_push_di
PUBLIC asm_cpu_push_di

asm_z180_push_di:
asm_cpu_push_di:

   ; exit  : stack = ei_di_status
   ;
   ; uses  : af

   ex (sp),hl
   push hl

   ld a,i
   
   di
   
   push af
   pop hl                      ; hl = ei_di status
   
   pop af                      ; af = ret
   ex (sp),hl                  ; restore hl, push ei_di_status
   
   push af
   ret

; /home/phillip/src/z88dk/libsrc/arch/z180/z180/asm_z180_pop_ei.asm

; ===============================================================
; Stefano Bodrato
; ===============================================================
;
; void z180_pop_ei(void)
;
; Pop the ei_di_status from the stack and restore the di/ei
; state to what it was previously when a push was called.
;
; The "ei" in the function name has no bearing on what the
; function does; the name is meant to balance "z80_push_di".
;
; ===============================================================


PUBLIC asm_z180_pop_ei
PUBLIC asm0_z180_pop_ei
PUBLIC asm_z180_pop_ei_jp

PUBLIC asm_cpu_pop_ei
PUBLIC asm0_cpu_pop_ei
PUBLIC asm_cpu_pop_ei_jp

asm_z180_pop_ei:
asm_cpu_pop_ei:

   ; enter  : stack = ei_di_status, ret
   ;
   ; uses  : af

   ex (sp),hl
   pop af                      ; af = old hl
   
   ex (sp),hl                  ; hl = ei_di_status
   push af
   
   ex (sp),hl                  ; hl restored

asm0_z180_pop_ei:
asm0_cpu_pop_ei:
asm_z180_pop_ei_jp:
asm_cpu_pop_ei_jp:

   ; enter : stack = ret, ei_di_status
   ;
   ; uses  : af

   pop af                      ; af = ei_di_status
   jp po, di_state

ei_state:

   ei
   ret

di_state:

   di
   ret

; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/__asci0_data_Rx.asm



PUBLIC asci0RxCount, asci0RxIn, asci0RxOut, asci0RxLock

asci0RxCount:    defb 0                 ; Space for Rx Buffer Management 
asci0RxIn:       defw asci0RxBuffer     ; non-zero item in bss since it's initialized anyway
asci0RxOut:      defw asci0RxBuffer     ; non-zero item in bss since it's initialized anyway
asci0RxLock:     defb $FE               ; lock flag for Rx exclusion

IF  __ASCI0_RX_SIZE = 256
ENDIF
IF  __ASCI0_RX_SIZE = 128
ENDIF
IF  __ASCI0_RX_SIZE = 64
ENDIF
IF  __ASCI0_RX_SIZE = 32
ENDIF
IF  __ASCI0_RX_SIZE = 16
ENDIF
IF  __ASCI0_RX_SIZE = 8
ENDIF
IF  __ASCI0_RX_SIZE%8 != 0
    ERROR "__ASCI0_RX_SIZE not 2^n"
ENDIF

PUBLIC asci0RxBuffer

asci0RxBuffer:   defs __ASCI0_RX_SIZE   ; Space for the Rx Buffer

; pad to next boundary

IF  __ASCI0_RX_SIZE = 256
    ALIGN   256
ENDIF
IF  __ASCI0_RX_SIZE = 128
    ALIGN   128
ENDIF
IF  __ASCI0_RX_SIZE = 64
    ALIGN   64
ENDIF
IF  __ASCI0_RX_SIZE = 32
    ALIGN   32
ENDIF
IF  __ASCI0_RX_SIZE = 16
    ALIGN   16
ENDIF
IF  __ASCI0_RX_SIZE = 8
    ALIGN   8
ENDIF


; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/__asci0_data_Tx.asm



PUBLIC asci0TxCount, asci0TxIn, asci0TxOut, asci0TxLock

asci0TxCount:    defb 0                 ; Space for Tx Buffer Management
asci0TxIn:       defw asci0TxBuffer     ; non-zero item in bss since it's initialized anyway
asci0TxOut:      defw asci0TxBuffer     ; non-zero item in bss since it's initialized anyway
asci0TxLock:     defb $FE               ; lock flag for Tx exclusion

IF  __ASCI0_TX_SIZE = 256
ENDIF
IF  __ASCI0_TX_SIZE = 128
ENDIF
IF  __ASCI0_TX_SIZE = 64
ENDIF
IF  __ASCI0_TX_SIZE = 32
ENDIF
IF  __ASCI0_TX_SIZE = 16
ENDIF
IF  __ASCI0_TX_SIZE = 8
ENDIF
IF  __ASCI0_TX_SIZE%8 != 0
    ERROR "__ASCI0_TX_SIZE not 2^n"
ENDIF

PUBLIC asci0TxBuffer

asci0TxBuffer:   defs __ASCI0_TX_SIZE  ; Space for the Tx Buffer

; pad to next boundary

IF  __ASCI0_TX_SIZE = 256
    ALIGN   256
ENDIF
IF  __ASCI0_TX_SIZE = 128
    ALIGN   128
ENDIF
IF  __ASCI0_TX_SIZE = 64
    ALIGN   64
ENDIF
IF  __ASCI0_TX_SIZE = 32
    ALIGN   32
ENDIF
IF  __ASCI0_TX_SIZE = 16
    ALIGN   16
ENDIF
IF  __ASCI0_TX_SIZE = 8
    ALIGN   8
ENDIF


; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/asm_asci0_flush_Rx.asm


    PUBLIC asm_asci0_flush_Rx_di
    PUBLIC asm_asci0_flush_Rx


    asm_asci0_flush_Rx_di:

        push af
        push hl

        call asm_z180_push_di       ; di

        call asm_asci0_flush_Rx

        call asm_z180_pop_ei        ; ei

        pop hl
        pop af

        ret

    asm_asci0_flush_Rx:

        xor a
        ld (asci0RxCount), a        ; reset the Rx counter (set 0)  		

        ld hl, asci0RxBuffer        ; load Rx buffer pointer home
        ld (asci0RxIn), hl
        ld (asci0RxOut), hl

        ret

    

; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/asm_asci0_flush_Tx.asm


    PUBLIC asm_asci0_flush_Tx_di
    PUBLIC asm_asci0_flush_Tx


    asm_asci0_flush_Tx_di:

        push af
        push hl

        call asm_z180_push_di       ; di
        
        call asm_asci0_flush_Tx
        
        call asm_z180_pop_ei        ; ei
    	
        pop hl
        pop af
    	
        ret

    asm_asci0_flush_Tx:
    
        xor a
        ld (asci0TxCount), a        ; reset the Tx counter (set 0)

        ld hl, asci0TxBuffer        ; load Tx buffer pointer home
        ld (asci0TxIn), hl
        ld (asci0TxOut), hl

        ret



; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/asm_asci0_reset.asm


    PUBLIC asm_asci0_reset


    asm_asci0_reset:

        ; interrupts should be disabled
        
        call asm_asci0_flush_Rx
        call asm_asci0_flush_Tx

        ret


; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/asm_asci0_init.asm

    

    PUBLIC asm_asci0_init


    asm_asci0_init:
    
        call asm_z180_push_di       ; di

        ; initialise the ASCI0
                                    ; load the default ASCI configuration
                                    ; BAUD = 115200 8n2
                                    ; receive enabled
                                    ; transmit enabled
                                    ; receive interrupt enabled
                                    ; transmit interrupt disabled

        ld      a,CNTLA0_RE|CNTLA0_TE|CNTLA0_MODE_8N2
        out0    (CNTLA0),a          ; output to the ASCI0 control A reg

                                    ; PHI / PS / SS / DR = BAUD Rate
                                    ; PHI = 36.864MHz
                                    ; BAUD = 115200 = 36864000 / 10 / 2 / 16 
                                    ; PS 0, SS_DIV_2, DR 0
        ld a,CNTLB0_SS_DIV_2
        out0    (CNTLB0),a          ; output to the ASCI0 control B reg

        ld      a,STAT0_RIE         ; receive interrupt enabled
        out0    (STAT0),a           ; output to the ASCI0 status reg

        jp asm_z180_pop_ei_jp       ; ei


; /home/phillip/src/z88dk/libsrc/target/scz180/device/asci/z180/asm_asci0_putc.asm



    PUBLIC asm_asci0_putc


    asm_asci0_putc:
        ; enter    : l = char to output
        ; exit     : l = 1 if Tx buffer is full
        ;            carry reset
        ; modifies : af, hl
        ld a,(asci0TxCount)         ; get the number of bytes in the Tx buffer
        or a                        ; check whether the buffer is empty
        jr NZ,put_buffer_tx         ; buffer not empty, so abandon immediate Tx

        di
        in0 a,(STAT0)               ; get the ASCI0 status register
        and STAT0_TDRE              ; test whether we can transmit on ASCI0
        jr Z,put_buffer_tx_ei       ; if not, so abandon immediate Tx
        out0 (TDR0),l               ; output the Tx byte to the ASCI0
        ld l,0                      ; indicate Tx buffer was not full
        ei
        ret                         ; and just complete

    put_buffer_tx_ei:
        ei
    put_buffer_tx:
        ld a,(asci0TxCount)         ; Get the number of bytes in the Tx buffer
        cp __ASCI0_TX_SIZE - 1      ; check whether there is space in the buffer
        ld a,l                      ; Tx byte

        ld l,1
        jr NC,clean_up_tx           ; buffer full, so drop the Tx byte and clean up

        ld hl,asci0TxCount
        di
        inc (hl)                    ; atomic increment of Tx count
        ld hl,(asci0TxIn)           ; get the pointer to where we poke
        ei
        ld (hl),a                   ; write the Tx byte to the asci0TxIn

        inc l                       ; move the Tx pointer low byte along
IF __ASCI0_TX_SIZE != 0x100
        ld a,__ASCI0_TX_SIZE-1      ; load the buffer size, (n^2)-1
        and l                       ; range check
        or asci0TxBuffer&0xFF       ; locate base
        ld l,a                      ; return the low byte to l
ENDIF
        ld (asci0TxIn),hl           ; write where the next byte should be poked

        ld l,0                      ; indicate Tx buffer was not full

    clean_up_tx:
        in0 a,(STAT0)               ; load the ASCI0 status register
        and STAT0_TIE               ; test whether ASCI0 interrupt is set
        ret NZ                      ; if so then just return

        di                          ; critical section begin
        in0 a,(STAT0)               ; get the ASCI status register again
        or STAT0_TIE                ; mask in (enable) the Tx Interrupt
        out0 (STAT0),a              ; set the ASCI status register
        ei                          ; critical section end
        ret


