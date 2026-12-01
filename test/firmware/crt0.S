/* crt0.S -- arranque para el silicio femto_UN (commit f15fccd)
 *
 * Reglas de silicio aplicadas aquí:
 *  R1  La instrucción de la dirección 0 NUNCA se ejecuta (la 1ª lectura tras reset se pierde, DEF-R1):
 *      se coloca un NOP sacrificial.
 *  R2  Los registros arrancan con basura: se ponen todos a 0 antes de usarlos.
 *  R3  La pila va SOLO en la RAM de pila (0x30000..0x3007F, sp = _stack_top = 0x30080), con sb/sh/sw libres.
 *      Las variables globales viven en la mini RAM (0x20000): se copia .data desde la flash y se pone .bss a 0.
 */
    .section .init, "ax"
    .globl _start
_start:
    nop                         /* R1: dirección 0, se pierde */
    li   x1,  0                 /* R2 */
    li   x3,  0
    li   x4,  0
    li   x5,  0
    li   x6,  0
    li   x7,  0
    li   x8,  0
    li   x9,  0
    li   x10, 0
    li   x11, 0
    li   x12, 0
    li   x13, 0
    li   x14, 0
    li   x15, 0
    li   x16, 0
    li   x17, 0
    li   x18, 0
    li   x19, 0
    li   x20, 0
    li   x21, 0
    li   x22, 0
    li   x23, 0
    li   x24, 0
    li   x25, 0
    li   x26, 0
    li   x27, 0
    li   x28, 0
    li   x29, 0
    li   x30, 0
    li   x31, 0
    la   sp, _stack_top         /* R3: pila en la RAM de pila */
    /* copiar .data (flash -> mini RAM), por palabras */
    la   t0, _data_load
    la   t1, _data_start
    la   t2, _data_end
2:  bgeu t1, t2, 3f
    lw   t3, 0(t0)
    sw   t3, 0(t1)
    addi t0, t0, 4
    addi t1, t1, 4
    j    2b
3:  /* poner .bss a 0 */
    la   t1, _bss_start
    la   t2, _bss_end
4:  bgeu t1, t2, 5f
    sw   zero, 0(t1)
    addi t1, t1, 4
    j    4b
5:  call main
1:  j    1b
