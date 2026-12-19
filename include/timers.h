#pragma once

// Периоды в тактах, кратные четырём.
// Текст от 1 до 32 байт без CR и LF.
#ifndef TIMER1_INTERVAL
#define TIMER1_INTERVAL 8000000
#endif
#ifndef TIMER2_INTERVAL
#define TIMER2_INTERVAL 16000000
#endif
#ifndef TIMER1_STR
#define TIMER1_STR "ping"
#endif
#ifndef TIMER2_STR
#define TIMER2_STR "pong"
#endif

#define BYTE_CYCLES 320
#define MAX_TEXT 32
#define MAX_PERIOD 0x7ffffffc
