// Input: Y points to the candidate bank. Timers keep running from the
// active bank throughout validation, including the worst-case GCD loop.
validate:
    ldd r24, Y+LEN1
    rcall byte_time
    ldd r20, Y+P2
    ldd r21, Y+P2+1
    ldd r22, Y+P2+2
    ldd r23, Y+P2+3
    add r20, r24
    adc r21, r25
    adc r22, r1
    adc r23, r1
    store_number FIRST2

    ldd r20, Y+P1
    ldd r21, Y+P1+1
    ldd r22, Y+P1+2
    ldd r23, Y+P1+3
    ldd r24, Y+P2
    ldd r25, Y+P2+1
    ldd r26, Y+P2+2
    ldd r27, Y+P2+3
    cp r20, r24
    cpc r21, r25
    cpc r22, r26
    cpc r23, r27
    brne unequal
    // Equal periods fill the same two windows every time. Reserve a
    // negative reply. Unequal periods leave a whole unused window.
    ldi r24, REPLY_SIZE
    rjmp check_windows
unequal:
    rcall gcd
    clr r24
check_windows:
    ldd r25, Y+LEN1
    add r24, r25
    ldd r25, Y+LEN2
    add r24, r25
    rcall byte_time
    cp r20, r24
    cpc r21, r25
    cpc r22, r1
    cpc r23, r1
    brsh publish
    rjmp bad_command
publish:
    ldi r20, APPLY
    mov r11, r20
    rjmp commands

// r25:r24 = r24 * 320 = r24 * 5 * 64, at most 71 bytes.
#if BYTE_CYCLES != 320
#error "Update byte_time and USART divider together"
#endif
byte_time:
    mov r0, r24
    clr r25
    lsl r24
    rol r25
    lsl r24
    rol r25
    add r24, r0
    adc r25, r1
    .rept 6
    lsl r24
    rol r25
    .endr
    ret

// Binary GCD (Stein). Positive 32-bit inputs A=r23:r20, B=r27:r24.
// Strip shared powers of two, then reduce the larger odd operand.
// Unlike repeated subtraction, a large ratio does not stall the parser.
gcd:
    clr r0
reduce:
    sbrc r20, 0
    rjmp a_odd
    sbrc r24, 0
    rjmp halve_a
    inc r0
    rcall shift_b
halve_a:
    lsr r23
    ror r22
    ror r21
    ror r20
    rjmp reduce
a_odd:
    sbrs r24, 0
    rjmp halve_b
    cp r20, r24
    cpc r21, r25
    cpc r22, r26
    cpc r23, r27
    breq restore
    brlo subtract_a
    sub r20, r24
    sbc r21, r25
    sbc r22, r26
    sbc r23, r27
    rjmp halve_a
subtract_a:
    sub r24, r20
    sbc r25, r21
    sbc r26, r22
    sbc r27, r23
halve_b:
    rcall shift_b
    rjmp reduce
shift_b:
    lsr r27
    ror r26
    ror r25
    ror r24
    ret
restore:
    tst r0
    breq gcd_done
    lsl r20
    rol r21
    rol r22
    rol r23
    dec r0
    rjmp restore
gcd_done:
    ret
