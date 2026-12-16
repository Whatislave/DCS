// Command reception. The ISR produces bytes, main consumes them.
// Leave room for complete lines while checking a new pair of periods.
.equ RX_MASK, 127
.equ MAX_LINE, MAX_TEXT + 3
.global __do_clear_bss
.section .bss
rx_head:    .space 1
rx_tail:    .space 1
rx_bad:     .space 1
rx_buffer:  .space RX_MASK + 1
line:       .space MAX_LINE + 1

.section .text
receive:
    in r16, UCSRA
    sbrs r16, RXC
    ret
    in r17, UDR
    andi r16, (1<<FE) | (1<<DOR) | (1<<PE)
    lds r18, rx_bad
    or r16, r18
    brne rx_discard
    cpi r17, 0xff            // reserved end-of-damaged-line marker
    brne rx_enqueue
    clr r17                  // parser rejects NUL
    rjmp rx_enqueue
rx_discard:
    cpi r17, 10
    brne rx_overflow
    ldi r17, 0xff
    sts rx_bad, r1
rx_enqueue:
    lds r16, rx_head
    mov r18, r16
    inc r18
    andi r18, RX_MASK
    lds r19, rx_tail
    cp r18, r19
    breq rx_overflow
    ldi ZL, lo8(rx_buffer)
    ldi ZH, hi8(rx_buffer)
    add ZL, r16
    adc ZH, r1
    st Z, r17
    sts rx_head, r18
    ret
rx_overflow:
    ldi r16, 1
    sts rx_bad, r16
    ret

// Foreground owns r0, r20..r29 (including X and Y). No CLI, even during
// decimal conversion or GCD. Only one configuration may be pending.
commands:
    tst r11
    brne commands
    ldi XL, lo8(line)
    ldi XH, hi8(line)
    clr r20                  // line length
    clr r21                  // 0 = body, 1 = CR, 2 = invalid
read_byte:
    lds r22, rx_tail
    lds r23, rx_head
    cp r22, r23
    breq read_byte
    ldi YL, lo8(rx_buffer)
    ldi YH, hi8(rx_buffer)
    add YL, r22
    adc YH, r1
    ld r23, Y
    inc r22
    andi r22, RX_MASK
    sts rx_tail, r22
    cpi r23, 0xff
    breq bad_command
    cpi r23, 10
    breq end_line
    tst r21
    brne bad_byte
    cpi r23, 13
    breq got_cr
    cpi r23, 32
    brlo bad_byte
    cpi r23, 127
    brsh bad_byte
    cpi r20, MAX_LINE
    brsh bad_byte
    st X+, r23
    inc r20
    rjmp read_byte
got_cr:
    ldi r21, 1
    rjmp read_byte
bad_byte:
    ldi r21, 2
    rjmp read_byte
bad_command:
    ldi r20, REJECT
    mov r11, r20
    rjmp commands
end_line:
    cpi r21, 2
    breq bad_command
    st X, r1
    // Copy active to inactive. The ISR cannot swap until APPLY is posted.
    ldi XL, lo8(config)
    ldi XH, hi8(config)
    movw YL, XL
    add XL, r15
    adc XH, r1
    ldi r22, CFG_SIZE
    sub r22, r15
    add YL, r22
    adc YH, r1
    ldi r22, CFG_SIZE
1:
    ld r23, X+
    st Y+, r23
    dec r22
    brne 1b
    subi YL, lo8(CFG_SIZE)
    sbci YH, hi8(CFG_SIZE)
    ldi XL, lo8(line)
    ldi XH, hi8(line)
    ld r21, X+
    ld r22, X+
    cpi r21, 'R'
    brne not_restart
    tst r22
    brne bad_command
    rjmp publish
not_restart:
    cpi r21, 'T'
    brne not_pair
    cpi r22, ' '
    breq set_pair
not_pair:
    cpi r22, '1'
    breq check_separator
    cpi r22, '2'
    brne bad_command
check_separator:
    ld r23, X+
    cpi r23, ' '
    brne bad_command
    cpi r21, 'T'
    breq set_single
    cpi r21, 'S'
    brne bad_command
    // S1 text / S2 text. Payload may contain spaces. MAX_LINE already
    // bounds it to MAX_TEXT bytes. Store the length including CR LF.
    subi r20, 3
    breq bad_command
    mov r24, r20
    subi r24, -2
    push YL
    push YH
    cpi r22, '2'
    breq second_text
    std Y+LEN1, r24
    adiw YL, TEXT1
    rjmp copy_text
second_text:
    std Y+LEN2, r24
    adiw YL, TEXT2
copy_text:
    ld r21, X+
    st Y+, r21
    dec r20
    brne copy_text
    ldi r21, 13
    st Y+, r21
    ldi r21, 10
    st Y, r21
    pop YH
    pop YL
    rjmp validate

.macro store_number offset
    std Y+\offset, r20
    std Y+\offset+1, r21
    std Y+\offset+2, r22
    std Y+\offset+3, r23
.endm

set_pair:
    rcall number
    brcs reject_number
    cpi r24, ' '
    brne reject_number
    store_number P1
    ldi r22, '2'
set_single:
    mov r0, r22
    rcall number
    brcs reject_number
    tst r24
    brne reject_number
    mov r24, r0
    cpi r24, '2'
    breq second_period
    store_number P1
    rjmp validate
second_period:
    store_number P2
    rjmp validate
reject_number:
    rjmp bad_command

// Parse one unsigned decimal at X. Return r23:r20, separator in r24,
// carry on error. Shift-and-add keeps r1 zero across interrupts.
number:
    clr r20
    clr r21
    clr r22
    clr r23
digit:
    ld r24, X+
    cpi r24, '0'
    brlo number_end
    cpi r24, '9'+1
    brsh number_end
    subi r24, '0'
    // Reject values above floor(INT32_MAX/10) before multiplying.
    ldi r25, 0xcd
    cp r20, r25
    ldi r25, 0xcc
    cpc r21, r25
    cpc r22, r25
    ldi r25, 0x0c
    cpc r23, r25
    brsh number_error
    push XL
    push XH
    push YL
    push YH
    lsl r20
    rol r21
    rol r22
    rol r23
    movw r26, r20
    movw r28, r22
    .rept 2
    lsl r20
    rol r21
    rol r22
    rol r23
    .endr
    add r20, r26
    adc r21, r27
    adc r22, r28
    adc r23, r29
    pop YH
    pop YL
    pop XH
    pop XL
    add r20, r24
    adc r21, r1
    adc r22, r1
    adc r23, r1
    sbrs r23, 7
    rjmp digit
number_error:
    sec
    ret
number_end:
    mov r25, r20
    andi r25, 3
    brne number_error
    mov r25, r20
    or r25, r21
    or r25, r22
    or r25, r23
    breq number_error
    clc
    ret

#include "validate.inc"
