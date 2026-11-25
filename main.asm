.include "m8def.inc" ; так как используем Atmega8
; = Start macro.inc =================
    .macro OUTI
    LDI R16,@1
    .if @0 < 0x40
    OUT @0,R16
    .else
    STS @0,R16
    .endif
    .endm

    .macro UOUT
    .if @0 < 0x40
    OUT @0,@1
    .else
    STS @0,@1
    .endif
    .endm

    .equ FREQ_CPU = 16000000 ; frequency CPU
    .equ BAUDRATE = 9600 ; rate of data UART
    .equ TIMER1_INTERVAL = 10
    .equ TIMER2_INTERVAL = 20
;= End macro.inc =======================

;= Initialize RAM ======================
    .DSEG
;= End RAM =============================

;= FLASH ===============================
    .CSEG
    .org $000  ;(RESET)
    RJMP Reset
    .org OC2Addr ; Timer2 раньше, чтобы компилятор не прыгал на более ранне ячейку памяти ( шёл только последовательно)
    RETI ;  RETI защищает от безуспешного прыжка на ячейку памяти и возвращает его на прежнее место
    .org OC1Aaddr  ; Timer1
    RETI
    .org  URXCaddr ; Событие прихода байта по USART
    RETI
    .org INT_VECTORS_SIZE

;= End FLASH ===========================