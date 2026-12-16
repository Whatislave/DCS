// ATmega8, GNU AVR assembler. The CRT supplies reset, stack and SRAM init.
#define __SFR_OFFSET 0
#include <avr/io.h>
#include "timers.h"

#if F_CPU != 16000000L
#error "Timing and USART require a 16 MHz CPU"
#endif

// Configuration layout. first2 is a one-off delay, subsequent periods use p2.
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

// Verify the same non-overlap condition as the runtime validator.
.if size1 < 3 || size2 < 3 || size1 > MAX_TEXT+2 || size2 > MAX_TEXT+2
    .error "Timer text must contain 1..32 bytes"
.endif
.macro check_period period
    .if (\period) < 4 || (\period) > MAX_PERIOD || ((\period) & 3)
        .error "Period must be positive, signed 31-bit and divisible by 4"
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
    .space CFG_SIZE     // inactive config, swapped at a line boundary
accepted: .ascii "+\r\n"
rejected: .ascii "!\r\n"
#endif
.if divisor_a < required_bytes * BYTE_CYCLES
    .error "USART timer windows overlap"
.endif

// Only the ISR writes r2..r19 (except r11) and Z after sei.
// r11 = one-byte mailbox, published by main and cleared by the ISR.
// r2:r5, r6:r9 = cycles to next start, r10 = saved SREG
// r12:r13 = next TX address, r14 = bytes left, r15 = config offset
// r16..r19 = scratch, r1 = permanent zero.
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
    // Advance the very first compare by the fixed TX path length. From
    // the TCNT1L sample to OUT: 7 + (16 - sample) + 4 cycles.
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
    // Account for the initial CTC period before the first interrupt.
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
    // At clk/1 TCNT1L measures time since CTC reset, including the tail
    // of the interrupted instruction. Skip one NOP per elapsed cycle.
    // 4 for entry + 2 for RJMP + <=3 extra + 3 here, safely below 16.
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
    // Swap only between lines, including when the old deadline is close.
    ldi r16, CFG_SIZE
    eor r15, r16
    restart
    ldi r16, lo8(accepted)
    ldi r17, hi8(accepted)
    rjmp reply
choose_step:
#endif
    // Never leave a remainder shorter than one frame. Extend only the
    // last idle step before a deadline, to [BYTE_CYCLES, 2*BYTE_CYCLES).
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
    // The first reply byte goes out one step from now. Never delay a
    // timer to make room for a negative acknowledgement.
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
    // One extended step spans less than two frames. Drain both RX slots.
    rcall receive
    rcall receive
#endif
    out SREG, r10
    reti

// Prepare the next interrupt's byte ahead of time. A validated schedule
// guarantees that at most one counter reaches zero and TX is then free.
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
