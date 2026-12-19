// Стартовый код настраивает стек и SRAM.
#define __SFR_OFFSET 0
#include <avr/io.h>
#include "timers.h"

#if F_CPU != 16000000L
#error "Требуется частота 16 МГц"
#endif

// FIRST2 задаёт первый запуск T2. Далее действует P2.
.equ P1,     0
.equ P2,     4
.equ FIRST2, 8
.equ LEN1,  12
.equ LEN2,  13
.equ TEXT1, 14
.equ TEXT2, TEXT1 + MAX_TEXT + 2
.equ CFG_SIZE, TEXT2 + MAX_TEXT + 2

.global __do_copy_data
.section .data
config:
    .long TIMER1_INTERVAL, TIMER2_INTERVAL
    .long TIMER2_INTERVAL + size1 * BYTE_CYCLES
    .byte size1, size2
msg1:
    .ascii TIMER1_STR "\r\n"
    .equ size1, . - msg1
    .space MAX_TEXT + 2 - size1
msg2:
    .ascii TIMER2_STR "\r\n"
    .equ size2, . - msg2
    .space MAX_TEXT + 2 - size2

// Проверка интервалов при сборке.
.if size1 < 3 || size2 < 3 || size1 > MAX_TEXT+2 || size2 > MAX_TEXT+2
    .error "Длина текста от 1 до 32 байт"
.endif
.macro check_period period
    .if (\period) < 4 || (\period) > MAX_PERIOD || ((\period) & 3)
        .error "Период от 4 до 2147483644 тактов, кратный 4"
    .endif
.endm
check_period TIMER1_INTERVAL
check_period TIMER2_INTERVAL
.set divisor_a, TIMER1_INTERVAL
.set divisor_b, TIMER2_INTERVAL
.rept 48
    .if divisor_b
        .set remainder, divisor_a % divisor_b
        .set divisor_a, divisor_b
        .set divisor_b, remainder
    .endif
.endr
.set required_bytes, size1 + size2
#ifndef TIMERS_ONLY
.equ REPLY_SIZE, 3
.equ APPLY, 1
.equ REJECT, 2
.if TIMER1_INTERVAL == TIMER2_INTERVAL
    .set required_bytes, required_bytes + REPLY_SIZE
.endif
    .space CFG_SIZE     // Резервная конфигурация.
accepted: .ascii "+\r\n"
rejected: .ascii "!\r\n"
#endif
.if divisor_a < required_bytes * BYTE_CYCLES
    .error "Недостаточно времени для передачи по USART"
.endif

// После SEI обработчик использует r2–r10, r12–r19 и Z.
// r11 — запрос основной программы. Обработчик сбрасывает флаг.
// r2–r5 и r6–r9 — остатки периодов. r10 — копия SREG.
// r12–r13 — адрес байта, r14 — остаток строки, r15 — смещение настроек.
// r16–r19 — временные данные. r1 всегда равен нулю.
.macro active_config
    ldi ZL, lo8(config)
    ldi ZH, hi8(config)
    add ZL, r15
    adc ZH, r1
.endm

.macro reload_period a,b,c,d,offset
    ldd \a, Z+\offset
    ldd \b, Z+\offset+1
    ldd \c, Z+\offset+2
    ldd \d, Z+\offset+3
.endm

.macro restart
    active_config
    reload_period r2,r3,r4,r5,P1
    reload_period r6,r7,r8,r9,FIRST2
.endm

.section .text
.global main
main:
    cli
    clr r1
    out UCSRB, r1
    out UCSRA, r1
    out UBRRH, r1
    ldi r16, 1
    out UBRRL, r16
    ldi r16, (1<<URSEL) | (1<<UCSZ1) | (1<<UCSZ0)
    out UCSRC, r16
    ldi r16, (1<<TXEN) | (1<<RXEN)
    out UCSRB, r16

    clr r11
    clr r14
    clr r15
    restart
    out TCCR1B, r1
    out TCCR1A, r1
    out TCNT1H, r1
    // Первое сравнение на 27 тактов раньше для компенсации задержки OUT.
    // От чтения TCNT1L до OUT проходит 7 + (16 − TCNT1L) + 4 такта.
    ldi r16, 27
    out TCNT1L, r16
    ldi r16, hi8(BYTE_CYCLES-1)
    out OCR1AH, r16
    ldi r16, lo8(BYTE_CYCLES-1)
    out OCR1AL, r16
    ldi r16, (1<<OCF1A)
    out TIFR, r16
    ldi r16, (1<<OCIE1A)
    out TIMSK, r16
    // Учёт первого периода CTC.
    ldi r16, lo8(BYTE_CYCLES)
    ldi r17, hi8(BYTE_CYCLES)
    rcall advance
    ldi r16, (1<<WGM12) | (1<<CS10)
    out TCCR1B, r16
    sei
#ifdef TIMERS_ONLY
idle:
    rjmp idle
#else
    rjmp commands
#endif

.global TIMER1_COMPA_vect
TIMER1_COMPA_vect:
    in r10, SREG
    tst r14
    breq schedule
    // Пропуск одного NOP за каждый такт после сброса TCNT1.
    // До чтения TCNT1L проходит не более 12 тактов.
    in r16, TCNT1L
    ldi ZL, lo8(pm(tx_pad))
    ldi ZH, hi8(pm(tx_pad))
    add ZL, r16
    adc ZH, r1
    ijmp
tx_pad:
    .rept 16
    nop
    .endr
    movw ZL, r12
    ld r16, Z+
    movw r12, ZL
tx_write:
    out UDR, r16
    dec r14
    breq schedule
    rjmp one_byte

schedule:
#ifndef TIMERS_ONLY
    mov r16, r11
    cpi r16, APPLY
    brne choose_step
    // Смена настроек между строками.
    ldi r16, CFG_SIZE
    eor r15, r16
    restart
    ldi r16, lo8(accepted)
    ldi r17, hi8(accepted)
    rjmp reply
choose_step:
#endif
    // Последний шаг перед передачей занимает 320–636 тактов.
    movw r16, r2
    movw r18, r4
    cp r6, r16
    cpc r7, r17
    cpc r8, r18
    cpc r9, r19
    brsh 1f
    movw r16, r6
    movw r18, r8
1:
#ifndef TIMERS_ONLY
    tst r11
    breq no_reply
    // Ответ об ошибке должен завершиться до следующей строки.
    // Первый байт ответа уходит на следующем шаге.
    cpi r16, lo8((REPLY_SIZE+1)*BYTE_CYCLES)
    ldi ZL, hi8((REPLY_SIZE+1)*BYTE_CYCLES)
    cpc r17, ZL
    cpc r18, r1
    cpc r19, r1
    brlo no_reply
    ldi r16, lo8(rejected)
    ldi r17, hi8(rejected)
reply:
    movw r12, r16
    ldi r16, REPLY_SIZE
    mov r14, r16
    clr r11
    rjmp one_byte
no_reply:
#endif
    or r18, r19
    brne one_byte
    cpi r16, lo8(2*BYTE_CYCLES)
    ldi r18, hi8(2*BYTE_CYCLES)
    cpc r17, r18
    brlo set_step
one_byte:
    ldi r16, lo8(BYTE_CYCLES)
    ldi r17, hi8(BYTE_CYCLES)
set_step:
    movw r18, r16
    subi r18, 1
    sbci r19, 0
    out OCR1AH, r19
    out OCR1AL, r18
    rcall advance
#ifndef TIMERS_ONLY
    // За один шаг возможен приём двух байтов.
    rcall receive
    rcall receive
#endif
    out SREG, r10
    reti

// Подготовка байта к следующему прерыванию.
// При допустимых периодах обнуляется не более одного счётчика.
advance:
    sub r2, r16
    sbc r3, r17
    sbc r4, r1
    sbc r5, r1
    brne 1f
    active_config
    reload_period r2,r3,r4,r5,P1
    ldd r14, Z+LEN1
    adiw ZL, TEXT1
    movw r12, ZL
1:
    sub r6, r16
    sbc r7, r17
    sbc r8, r1
    sbc r9, r1
    brne 2f
    active_config
    reload_period r6,r7,r8,r9,P2
    ldd r14, Z+LEN2
    adiw ZL, TEXT2
    movw r12, ZL
2:
    ret

#ifndef TIMERS_ONLY
#include "commands.inc"
#endif
