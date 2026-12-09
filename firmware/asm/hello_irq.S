.option arch, +zicsr
.equ UART_BASE, 0x400000
.equ UART_DAT,  8
.equ UART_CTL,  16
.equ STACK_TOP, 0x00030080

.section .text
.globl _start

_start:
    nop                         /* R1: la instruccion en 0x0000 se pierde tras reset */
    li    sp, STACK_TOP         # inicializa sp = 0x00030080 (primera escritura ira a 0x0003007C)
    lui   gp, 0x400             # gp = UART_BASE (0x00400000)
    li    s0, 0                 # s0 guarda el estado del LED (0 = apagado, 4 = encendido)
    sw    s0, UART_CTL(gp)      # asegura que el LED inicie apagado

    # ------------------------------------------------------------------
    # 1. Configuracion de interrupciones en FemtoRV32
    # ------------------------------------------------------------------
    la    t0, isr               # direccion de la rutina de atencion (ISR)
    csrw  mtvec, t0             # carga mtvec con la direccion de isr

    li    t0, (1 << 11)         # bit 11 (MEIE): habilita interrupcion externa
    csrw  mie, t0

    li    t0, (1 << 3)          # bit 3 (MIE): habilita interrupciones globales
    csrw  mstatus, t0

    # ------------------------------------------------------------------
    # 2. Bucle principal: imprime "Hello World from femto UN\r\n"
    # ------------------------------------------------------------------
restart:
    li    t2, 'H'
    jal   t6, send
    li    t2, 'e'
    jal   t6, send
    li    t2, 'l'
    jal   t6, send
    li    t2, 'l'
    jal   t6, send
    li    t2, 'o'
    jal   t6, send
    li    t2, ' '
    jal   t6, send
    li    t2, 'W'
    jal   t6, send
    li    t2, 'o'
    jal   t6, send
    li    t2, 'r'
    jal   t6, send
    li    t2, 'l'
    jal   t6, send
    li    t2, 'd'
    jal   t6, send
    li    t2, ' '
    jal   t6, send
    li    t2, 'f'
    jal   t6, send
    li    t2, 'r'
    jal   t6, send
    li    t2, 'o'
    jal   t6, send
    li    t2, 'm'
    jal   t6, send
    li    t2, ' '
    jal   t6, send
    li    t2, 'f'
    jal   t6, send
    li    t2, 'e'
    jal   t6, send
    li    t2, 'm'
    jal   t6, send
    li    t2, 't'
    jal   t6, send
    li    t2, 'o'
    jal   t6, send
    li    t2, ' '
    jal   t6, send
    li    t2, 'U'
    jal   t6, send
    li    t2, 'N'
    jal   t6, send
    li    t2, 0x0A
    jal   t6, send
    li    t2, 0x0D
    jal   t6, send

    j     restart

# ------------------------------------------------------------------
# Subrutina send: envia t2 por UART manteniendo el estado del LED (s0)
# ------------------------------------------------------------------
send:
    lw    t3, UART_CTL(gp)
    andi  t3, t3, 0x200         # espera a que tx_busy == 0
    bnez  t3, send
    sw    t2, UART_DAT(gp)      # carga el caracter
    ori   t4, s0, 0x08          # tx_wr = 1 conservando el LED (s0)
    sw    t4, UART_CTL(gp)
    sw    s0, UART_CTL(gp)      # tx_wr = 0 conservando el LED (s0)
    jr    t6

# ------------------------------------------------------------------
# Rutina de Atencion a Interrupcion (ISR) usando la pila en 0x00030000
# ------------------------------------------------------------------
.align 2
isr:
    # Guarda contexto en la pila (sp pasa de 0x00030080 a 0x00030070)
    addi  sp, sp, -16
    sw    t2, 0(sp)             # 0x00030070
    sw    t3, 4(sp)             # 0x00030074
    sw    t4, 8(sp)             # 0x00030078
    sw    t6, 12(sp)            # 0x0003007C (ultimo word valido de la stackram)

    # Enciende el LED (bit 2 = 4) y guarda el estado en s0
    li    s0, 4
    sw    s0, UART_CTL(gp)

    # Reutiliza la misma subrutina send para enviar '!' por la UART
    li    t2, '!'
    jal   t6, send

    # Restaura contexto desde la pila (sp vuelve a 0x00030080)
    lw    t2, 0(sp)
    lw    t3, 4(sp)
    lw    t4, 8(sp)
    lw    t6, 12(sp)
    addi  sp, sp, 16

    mret                        # retorna al punto exacto donde ocurrio la interrupcion
