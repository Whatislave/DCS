.include "m8def.inc" ; Регистры ATmega8.
; Макросы записи.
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

    .equ FREQ_CPU = 16000000 ; Частота ядра, Гц.
    .equ BAUDRATE = 9600 ; Скорость UART, бод.
    .equ TIMER1_INTERVAL = 10
    .equ TIMER2_INTERVAL = 20

; Векторы прерываний.

    .CSEG
    .org $000  ; Сброс.
    RJMP Reset
    .org OC2Addr ; Сравнение Timer2.
    RETI ; Пустой обработчик.
    .org OC1Aaddr  ; Сравнение Timer1 с OCR1A.
    RETI
    .org  URXCaddr ; Приём байта USART.
    RETI
    .org INT_VECTORS_SIZE

Reset:
    OUTI SPL, low(RAMEND) ; Вершина стека.
    OUTI SPH, high(RAMEND)

Main:
    RJMP Main

    ; Строки с CR, LF и двумя нулевыми байтами.
    TIMER1_STR_DEF: .db "ping", 0x0D, 0x0A, 0, 0
    TIMER2_STR_DEF: .db "pong", 0x0D, 0x0A, 0, 0

; Буферы в SRAM.
    .DSEG
    TIMER1_STR: .byte 32 ; Строка T1.
    TIMER2_STR: .byte 32 ; Строка T2.
    TIMER1_LEN: .byte 1 ; Длина строки T1.
    TIMER2_LEN: .byte 1 ; Длина строки T2.
