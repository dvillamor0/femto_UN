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
# ---------------------------------------------------------------------------------------
#  Uso:  <numero><operador><numero> <Enter>      p. ej.  123+456 <Enter>   ->   123+456 = 579
#   * Operadores: + - * /      Numeros: hasta 4 digitos cada uno (el 5.o digito se ignora).
#   * Cada numero puede llevar '-' delante (negativo):  -7-1 = -8,  5*-3 = -15,  -9/2 = -4.
#     La division es entera, truncada hacia cero.
#   * Enter (CR o LF) delimita la operacion; el operador delimita el 1.er numero.
#   * Se ignora cualquier caracter que no tenga sentido en ese momento (letras, espacios,
#     Enter sin digitos, operador sin 1.er numero...).
#   * Resultado sin ceros a la izquierda, con '-' si es negativo. x/0 -> mensaje de error.
#  Registros: s0 = 1.er numero, s1 = operador (ASCII), s2 = 2.o numero, s3..s6 = resultado/impresion.
#  putchar/getchar solo tocan t0, t1, gp, a0; mult/div respetan s0..s6.
# ---------------------------------------------------------------------------------------
loopM:
	la   a0, command
	call putstring

	li   a1, 0              # modo 0: el numero termina con un operador
	call read_num
	mv   s0, a0             # s0 = 1.er numero
	mv   s1, a1             # s1 = operador

	li   a1, 1              # modo 1: el numero termina con Enter
	call read_num
	mv   s2, a0             # s2 = 2.o numero

	la   a0, eq_str         # " = "
	call putstring

	li   t1, '/'
	beq  s1, t1, op_div
	li   t1, '*'
	beq  s1, t1, op_mul
	li   t1, '-'
	beq  s1, t1, op_sub

op_add:                         # '+'
	add  a0, s0, s2
	j    show
op_sub:
	sub  a0, s0, s2
	j    show
op_mul:
	call abs_args           # a0 = |s0|, a1 = |s2|, s3 = 1 si el resultado es negativo
	call mult
	j    apply_sign
op_div:
	beqz s2, div_zero
	call abs_args
	call div                # a0 = |s0| / |s2| (entero)
apply_sign:
	beqz s3, show
	sub  a0, zero, a0
	j    show

div_zero:
	la   a0, err_div
	call putstring
	j    loopM

show:                           # a0 = resultado (con signo)
	bge  a0, zero, pr_num
	sub  s3, zero, a0       # s3 = -a0
	li   a0, '-'
	call putchar
	mv   a0, s3
pr_num:
	call print_u
	la   a0, crlf
	call putstring
	j    loopM


# abs_args: prepara * y / con valores absolutos (mult/div trabajan sin signo).
#   salida: a0 = |s0|, a1 = |s2|, s3 = 1 si los signos de s0 y s2 son distintos.
abs_args:
	li   s3, 0
	mv   a0, s0
	bge  a0, zero, aa_b
	sub  a0, zero, a0
	xori s3, s3, 1
aa_b:
	mv   a1, s2
	bge  a1, zero, aa_end
	sub  a1, zero, a1
	xori s3, s3, 1
aa_end:
	ret


# read_num: lee un numero de hasta 4 digitos (con '-' opcional delante), con eco.
#   entrada: a1 = 0 -> termina con un operador (+ - * /)
#            a1 = 1 -> termina con Enter (CR o LF)
#   salida : a0 = valor (con signo), a1 = caracter terminador (el operador queda con eco)
#   t3 = signo (1 = negativo), t4 = modo, t5 = valor, t6 = n.o de digitos
#   (putchar/getchar no modifican t2..t6)
read_num:
	addi sp, sp, -4
	sw   ra, 0(sp)
	mv   t4, a1
	li   t3, 0
	li   t5, 0
	li   t6, 0
rn_loop:
	call getchar
	li   t0, '0'
	blt  a0, t0, rn_other
	li   t0, '9'+1
	bge  a0, t0, rn_other
	li   t0, 4
	bge  t6, t0, rn_loop    # ya hay 4 digitos: se ignora
	addi t6, t6, 1
	slli t1, t5, 3          # t5 = t5*10 + digito
	slli t5, t5, 1
	add  t5, t5, t1
	addi t1, a0, -0x30
	add  t5, t5, t1
	call putchar            # eco
	j    rn_loop
rn_other:
	bnez t6, rn_term
	bnez t3, rn_loop        # sin digitos: solo se admite UN '-' inicial como signo
	li   t0, '-'
	bne  a0, t0, rn_loop
	li   t3, 1
	call putchar            # eco del signo
	j    rn_loop
rn_term:
	bnez t4, rn_enter
	li   t0, '+'
	beq  a0, t0, rn_op
	li   t0, '-'
	beq  a0, t0, rn_op
	li   t0, '*'
	beq  a0, t0, rn_op
	li   t0, '/'
	beq  a0, t0, rn_op
	j    rn_loop
rn_op:
	call putchar            # eco del operador
	j    rn_end
rn_enter:
	li   t0, 13
	beq  a0, t0, rn_end
	li   t0, 10
	beq  a0, t0, rn_end
	j    rn_loop
rn_end:
	mv   a1, a0             # terminador
	mv   a0, t5             # valor
	beqz t3, rn_ret
	sub  a0, zero, a0       # numero negativo
rn_ret:
	lw   ra, 0(sp)
	addi sp, sp, 4
	ret


# print_u: imprime a0 (entero >= 0, < 2^31) en decimal, sin ceros a la izquierda.
#   Resta potencias de 10 (no usa bin_to_bcd, que solo muestra 4 digitos).
#   Usa s3 = valor restante, s4 = puntero a la tabla, s5 = ya se imprimio algo, s6 = digito.
print_u:
	addi sp, sp, -4
	sw   ra, 0(sp)
	mv   s3, a0
	la   s4, pow10
	li   s5, 0
pu_next:
	lw   t2, 0(s4)          # potencia de 10 actual
	li   s6, 0
pu_sub:
	bltu s3, t2, pu_digit
	sub  s3, s3, t2
	addi s6, s6, 1
	j    pu_sub
pu_digit:
	li   t3, 1
	beq  t2, t3, pu_emit    # ultima posicion: siempre se imprime (para mostrar el 0)
	bnez s6, pu_emit
	beqz s5, pu_skip        # cero a la izquierda: no se imprime
pu_emit:
	li   s5, 1
	addi a0, s6, 0x30
	call putchar
pu_skip:
	lw   t2, 0(s4)
	li   t3, 1
	beq  t2, t3, pu_end
	addi s4, s4, 4
	j    pu_next
pu_end:
	lw   ra, 0(sp)
	addi sp, sp, 4
	ret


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

.section .rodata            # datos de solo lectura: se leen de la flash
.balign 4
pow10:
	.word 1000000000, 100000000, 10000000, 1000000, 100000, 10000, 1000, 100, 10, 1
command:
	.asciz "programa calculator:\r\n"
eq_str:
	.asciz " = "
crlf:
	.asciz "\r\n"
err_div:
	.asciz "Error: division por 0\r\n"

#https://luplab.gitlab.io/rvcodecjs/