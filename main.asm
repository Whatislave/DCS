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

;= FLASH ===============================

    .CSEG ; Объявление  постоянной памяти
    .org $000  ;(RESET)
    RJMP Reset
    .org OC2Addr ; Timer2 раньше, чтобы компилятор не прыгал на более ранне ячейку памяти ( шёл только последовательно)
    RETI ;  RETI защищает от безуспешного прыжка на ячейку памяти и возвращает его на прежнее место
    .org OC1Aaddr  ; Timer1
    RETI
    .org  URXCaddr ; Событие прихода байта по USART
    RETI
    .org INT_VECTORS_SIZE

Reset:
    OUTI SPL, low(RAMEND) ;  Младший байт и Старщий байт завершения озу
    OUTI SPH, high(RAMEND)

Main:
    RJMP Main

    ; Default const for response in USART
    TIMER1_STR_DEF: .db "ping", 0x0D, 0x0A, 0, 0 ; в константу записано строка в ASCII, затем символ возврата к началу строк
                                             ; затем символ новой строки и в конце 2х байтовый ноль для определния конце чтения строки
    TIMER2_STR_DEF: .db "pong", 0x0D, 0x0A, 0, 0 ;

;= End FLASH ===========================

;= Запуск RAM =================================

    .DSEG ; Объявление динамической памяти
    TIMER1_STR: .byte 32 ; Буфер для строки от таймера 1 (8 бит * 4 символа ASCII)
    TIMER2_STR: .byte 32 ; от таймера 2
    TIMER1_LEN: .byte 1 ; длина строки от таймера 1
    TIMER2_LEN: .byte 1 ; длина строки от таймера 2
;= End RAM =================================