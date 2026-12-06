# blink.S -- parpadea el LED (bit 2 del registro de control de la UART) y manda por la UART
#            '1' (LED encendido) o '0' (LED apagado), cada uno seguido de CR LF.
# FPGA sin SPI RAM: no usa pila ni memoria de datos.
#  * R1: la instruccion de la direccion 0 no se ejecuta -> nop sacrificial.
#  * UART: +8 datos, +16 control (bit 2 = LED, bit 3 = tx_wr), estado: bit 9 = tx_busy.
.equ UART_BASE, 0x400000
.equ UART_DAT,  8
.equ UART_CTL,  16

.section .text
.globl _start
_start:
    nop                         /* R1: direccion 0, se pierde */
    lui   gp, 0x400             # gp = UART_BASE
    lui   t0, 15
    addi  t0, t0, 1060          # cuenta del retardo (~medio periodo)

loop:
    li    t1, 4                 # LED encendido (bit 2)
    li    t2, '1'
    jal   t6, send
    li    t2, 0x0D
    jal   t6, send
    li    t2, 0x0A
    jal   t6, send
    mv    t5, t0
1:  addi  t5, t5, -1
    bnez  t5, 1b

    li    t1, 0                 # LED apagado
    li    t2, '0'
    jal   t6, send
    li    t2, 0x0D
    jal   t6, send
    li    t2, 0x0A
    jal   t6, send
    mv    t5, t0
2:  addi  t5, t5, -1
    bnez  t5, 2b

    j     loop

# send: t1 = valor del LED (4 o 0), t2 = caracter. Retorna por t6. Fija el LED y transmite t2.
send:
    lw    t3, UART_CTL(gp)
    andi  t3, t3, 0x200         # espera a que la UART no este ocupada
    bnez  t3, send
    sw    t2, UART_DAT(gp)
    ori   t4, t1, 0x08          # tx_wr = 1 (conservando el LED)
    sw    t4, UART_CTL(gp)
    sw    t1, UART_CTL(gp)      # tx_wr = 0, LED = t1
    jr    t6
