.option arch, +zicsr

.equ UART_BASE,    0x400000
.equ UART_DAT,     8
.equ UART_CTL,     16
.equ STACK_TOP,    0x00030080

.equ COLS,         36          # columnas 1..36
.equ DINO_COL,     7
.equ GROUND_ROW,   12          # fila del dino en el suelo (suelo en fila 13)
.equ JUMP_LEN,     10          # duracion del salto en frames
.equ IRQ_COOLDOWN, 4           # frames con MEIE apagado tras pulsar
.equ FRAME_DELAY,  2500        # subir a 5000..12000 si va demasiado rapido

# s0  = LED (0 o 4)
# s1  = fila actual del dino
# s2  = indice en jump_tab (0 = en suelo, 1..JUMP_LEN = en aire)
# s3  = fila anterior del dino
# s4  = cactus_x (1..COLS)
# s5  = altura del cactus (1 o 2)
# s6  = score (0..99)
# s7  = lfsr16
# s8  = cooldown de IRQ en frames
# s11 = bandera de IRQ (apagar LED / reiniciar en game_over)

.section .text
.globl _start

_start:
    nop
    li    sp, STACK_TOP
    lui   gp, 0x400
    li    s0, 0
    sw    s0, UART_CTL(gp)

    la    t0, isr
    csrw  mtvec, t0
    li    t0, (1 << 11)         # MEIE
    csrw  mie, t0
    li    t0, (1 << 3)          # MIE
    csrw  mstatus, t0

reset_game:
    li    s1, GROUND_ROW
    li    s2, 0
    li    s3, GROUND_ROW
    li    s4, COLS
    li    s5, 1
    li    s6, 0
    li    s7, 0xACE1
    li    s8, 0
    li    s11, 0
    li    s0, 0
    sw    s0, UART_CTL(gp)

    li    t0, (1 << 11)
    csrs  mie, t0

    la    a0, str_init
    jal   ra, puts
    jal   ra, draw_ground
    jal   ra, draw_score

    li    a0, GROUND_ROW
    li    a1, DINO_COL
    li    a2, 'R'
    jal   ra, put_at

game_loop:
    jal   ra, delay_frame

    # Rearma MEIE al vencer cooldown
    beqz  s8, irq_ready
    addi  s8, s8, -1
    bnez  s8, irq_wait
    li    t0, (1 << 11)
    csrs  mie, t0
irq_ready:
irq_wait:

    beqz  s11, no_led_off
    li    s11, 0
    li    s0, 0
    sw    s0, UART_CTL(gp)
no_led_off:

    # Avanza arco de salto si s2 > 0
    beqz  s2, on_ground
    la    t0, jump_tab
    addi  t1, s2, -1
    add   t0, t0, t1
    lbu   t2, 0(t0)             # altura sobre el suelo (0..4)
    li    t3, GROUND_ROW
    sub   s1, t3, t2

    addi  s2, s2, 1
    li    t0, JUMP_LEN
    ble   s2, t0, jump_done
    li    s2, 0
    li    s1, GROUND_ROW
    j     jump_done
on_ground:
    li    s1, GROUND_ROW
jump_done:

    # Redibuja dino solo si cambio de fila
    beq   s1, s3, skip_dino_draw
    mv    a0, s3
    li    a1, DINO_COL
    li    a2, ' '
    jal   ra, put_at
    mv    s3, s1
    mv    a0, s3
    li    a1, DINO_COL
    li    a2, 'R'
    jal   ra, put_at
skip_dino_draw:

    # Borra cactus viejo
    li    t0, 1
    blt   s4, t0, skip_erase_cactus
    li    t0, COLS
    bgt   s4, t0, skip_erase_cactus
    mv    a0, s4
    li    a1, ' '
    jal   ra, draw_cactus
skip_erase_cactus:

    addi  s4, s4, -1

    # Si salio por la izquierda: +1 punto y nuevo cactus
    bgtz  s4, draw_new_cactus
    addi  s6, s6, 1
    li    t0, 100
    blt   s6, t0, 1f
    li    s6, 0
1:
    jal   ra, draw_score
    jal   ra, next_cactus

draw_new_cactus:
    li    t0, COLS
    bgt   s4, t0, check_hit
    mv    a0, s4
    li    a1, '#'
    jal   ra, draw_cactus

check_hit:
    li    t0, DINO_COL
    bne   s4, t0, keep_running

    # Choca si fila_dino > GROUND_ROW - altura_cactus
    li    t1, GROUND_ROW
    sub   t1, t1, s5
    bgt   s1, t1, game_over

keep_running:
    # Si el cactus paso justo sobre DINO_COL sin chocar, asegura el dino visible
    mv    a0, s3
    li    a1, DINO_COL
    li    a2, 'R'
    jal   ra, put_at
    j     game_loop

game_over:
    la    a0, str_over
    jal   ra, puts
    li    s11, 0
    li    s8, IRQ_COOLDOWN
wait_restart:
    jal   ra, delay_frame
    beqz  s8, 2f
    addi  s8, s8, -1
    bnez  s8, 2f
    li    t0, (1 << 11)
    csrs  mie, t0
2:
    beqz  s11, wait_restart
    j     reset_game

draw_ground:
    addi  sp, sp, -8
    sw    ra, 0(sp)
    sw    s9, 4(sp)

    la    a0, str_ground_pos
    jal   ra, puts
    li    s9, COLS
1:
    li    t2, '='
    jal   t6, send
    addi  s9, s9, -1
    bnez  s9, 1b

    lw    ra, 0(sp)
    lw    s9, 4(sp)
    addi  sp, sp, 8
    ret

# Dibuja cactus en col a0 con char a1 y altura s5 (1 o 2)
draw_cactus:
    addi  sp, sp, -12
    sw    ra, 0(sp)
    sw    s9, 4(sp)
    sw    a1, 8(sp)

    mv    s9, a0
    li    a0, GROUND_ROW
    mv    a1, s9
    lw    a2, 8(sp)
    jal   ra, put_at

    li    t0, 2
    blt   s5, t0, 1f
    li    a0, GROUND_ROW - 1
    mv    a1, s9
    lw    a2, 8(sp)
    jal   ra, put_at
1:
    lw    ra, 0(sp)
    lw    s9, 4(sp)
    addi  sp, sp, 12
    ret

# LFSR-16 -> altura 1..2 y distancia inicial COLS..(COLS+7)
next_cactus:
    srli  t0, s7, 0
    srli  t1, s7, 2
    srli  t2, s7, 3
    srli  t3, s7, 5
    xor   t0, t0, t1
    xor   t0, t0, t2
    xor   t0, t0, t3
    andi  t0, t0, 1
    srli  s7, s7, 1
    slli  t0, t0, 15
    or    s7, s7, t0

    andi  t0, s7, 1
    addi  s5, t0, 1             # altura 1 o 2
    srli  t1, s7, 1
    andi  t1, t1, 7             # 0..7 columnas extra fuera de pantalla
    addi  s4, t1, COLS
    ret

draw_score:
    addi  sp, sp, -4
    sw    ra, 0(sp)
    la    a0, str_score_pos
    jal   ra, puts
    mv    a0, s6
    jal   ra, send_dec2
    lw    ra, 0(sp)
    addi  sp, sp, 4
    ret

put_at:
    addi  sp, sp, -12
    sw    ra, 0(sp)
    sw    a1, 4(sp)
    sw    a2, 8(sp)

    mv    t5, a0
    li    t2, 0x1B
    jal   t6, send
    li    t2, '['
    jal   t6, send
    mv    a0, t5
    jal   ra, send_dec2
    li    t2, ';'
    jal   t6, send
    lw    a0, 4(sp)
    jal   ra, send_dec2
    li    t2, 'H'
    jal   t6, send
    lw    t2, 8(sp)
    jal   t6, send

    lw    ra, 0(sp)
    addi  sp, sp, 12
    ret

send_dec2:
    la    t0, dec2_tab
    slli  t1, a0, 1
    add   t0, t0, t1
    lbu   t2, 0(t0)
    jal   t6, send
    lbu   t2, 1(t0)
    jal   t6, send
    ret

puts:
    lbu   t2, 0(a0)
    beqz  t2, 1f
    jal   t6, send
    addi  a0, a0, 1
    j     puts
1:
    ret

delay_frame:
    li    t0, FRAME_DELAY
1:
    addi  t0, t0, -1
    bnez  t0, 1b
    ret

send:
    lw    t3, UART_CTL(gp)
    andi  t3, t3, 0x200
    bnez  t3, send
    sw    t2, UART_DAT(gp)
    ori   t4, s0, 0x08
    sw    t4, UART_CTL(gp)
    sw    s0, UART_CTL(gp)
    jr    t6

# ------------------------------------------------------------------
# ISR: inicia salto solo si esta en el suelo (s2 == 0)
# ------------------------------------------------------------------
.align 2
isr:
    addi  sp, sp, -4
    sw    t0, 0(sp)

    bnez  s2, 1f
    li    s2, 1
1:
    li    s11, 1
    li    s8, IRQ_COOLDOWN
    li    s0, 4
    sw    s0, UART_CTL(gp)

    li    t0, (1 << 11)
    csrc  mie, t0

    lw    t0, 0(sp)
    addi  sp, sp, 4
    mret

.section .rodata
jump_tab:
    .byte 1, 2, 3, 4, 4, 4, 3, 2, 1, 0
str_init:
    .asciz "\x1b[2J\x1b[?25l"
str_ground_pos:
    .asciz "\x1b[13;01H"
str_score_pos:
    .asciz "\x1b[15;01HPTS:"
str_over:
    .asciz "\x1b[06;10HGAME OVER - IRQ"
dec2_tab:
    .ascii "00010203040506070809"
    .ascii "10111213141516171819"
    .ascii "20212223242526272829"
    .ascii "30313233343536373839"
    .ascii "40414243444546474849"
    .ascii "50515253545556575859"
    .ascii "60616263646566676869"
    .ascii "70717273747576777879"
    .ascii "80818283848586878889"
    .ascii "90919293949596979899"
