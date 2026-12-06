# ---------------------------------------------------------------------------------------
# calculator.S -- version para la FPGA Colorlight i9 (FEMTO_MINI_STACK, sin SPI RAM)
#
#  * Codigo y cadenas (.rodata) en la flash. No hay .data/.bss: no se usa la mini RAM.
#  * La pila va en la RAM de pila (0x0003_0000..0x0003_007F, 128 B): sp = 0x0003_0080.
#    La SPI RAM (0x0001_0000) NO existe en esta configuracion: no usar sp = 0x10030.
#  * R1: la instruccion de la direccion 0 NO se ejecuta (la 1a lectura tras el reset se pierde),
#        por eso _start empieza con un nop sacrificial.
#  * R2: los registros pueden arrancar con basura: se ponen a 0 antes de usarlos.
# ---------------------------------------------------------------------------------------
.equ STACK_TOP, 0x00030080

.section .text
.globl _start
.globl calculator

_start:
    nop                         /* R1: direccion 0, se pierde */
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
    li   sp, STACK_TOP          /* pila en la RAM de pila (mini_stack) */

calculator:
loopM:
	la   a0, command
	call putstring

	# Receive first digit decimal number	
	call getchar    # 
	call putchar    # echo
	addi a2, a0, -0x30   #a2 first op
	
	# Receive operator	
	call getchar    # 
	call putchar    # echo	
    mv   a3, a0     # a3 = operator
	
	# Receive second  digit decimal number	
	call getchar    # 
	call putchar    # echo
	addi t0, a0, -0x30  #t0 Second op

	mv   a1,t0     # a1 = segundo operando
	mv   a0,a2     # a0 = primer operando

	li   t1, '/'   # a3 = operador
	bne  a3, t1, 1f
	call div       # a0 = a0 / a1  (a1 = 0 devuelve -1 -> se ve como 65535)
	j    2f
1:	call mult      # cualquier otro operador (p. ej. '*'): a0 = a0 * a1
2:	call bin_to_bcd
	j    loopM





putstring:
	addi sp,sp,-4 # save ra on the stack
	sw ra,0(sp)   # (need to do that for functions that call functions)
	mv t2,a0	
.L1:    lbu a0,0(t2)
	beqz a0,.L2
	call putchar
	addi t2,t2,1	
	j .L1
.L2:    
    lw ra,0(sp)  # restore ra
	addi sp,sp,4 # restore sp
	ret	

.section .rodata            # cadenas de solo lectura: se leen de la flash (lbu)
command:
	.asciz "Hello World\n"
operator:
	.asciz "Op\n"
result:
	.asciz "R=\n"

#https://luplab.gitlab.io/rvcodecjs/