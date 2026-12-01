// SPDX-License-Identifier: Apache-2.0
// Banco Verilog de las PRUEBAS END-TO-END: arma el firmware de cada prueba (hola mundo, Fibonacci, eco, LED, reset, autotest ISA)
// en la flash.  cocotb (test_e2e.py) se comporta como la placa: reloj/reset, RXD, y observa solo TXD / LEDS (pines).
// tc = nº de prueba (orden de test_e2e.py).  Protocolo: ver tb/soc_bench.vh
`timescale 1ns/1ps
module femto_TB;
`include "soc_bench.vh"
integer lp;
task bld; begin
    new_prog;
    case (tc)
    1: begin fw_prologue(1); fw_puts("Hello, RISC-V!\n"); fw_wait_idle; end_prog; end
    2: begin
        fw_prologue(1);
        emit(rv_I(ADDI, 5, 0, 0)); emit(rv_I(ADDI, 6, 0, 1)); emit(rv_I(ADDI, 7, 0, 10));
        lp = pc; emit(rv_R(ADD, 8, 5, 6)); emit(rv_I(ADDI, 5, 6, 0)); emit(rv_I(ADDI, 6, 8, 0)); emit(rv_I(ADDI, 7, 7, -1)); emit(rv_B(BNE, 7, 0, lp - pc));
        fw_char("F"); fw_char("I"); fw_char("B"); fw_char("="); fw_put_hex(5'd5, 2); fw_char(8'h0A); fw_wait_idle; end_prog;
    end
    3: begin fw_echo; halt_addr = 32'hFFFFFFFF; end
    4: begin
        fw_prologue(1);
        repeat (3) begin
            emit(rv_I(ADDI, 5, 0, 4)); emit(rv_S(SW, 5, 28, 16));
            emit(rv_I(ADDI, 6, 0, 8)); lp = pc; emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, lp - pc));
            emit(rv_S(SW, 0, 28, 16));
            emit(rv_I(ADDI, 6, 0, 8)); lp = pc; emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, lp - pc));
        end
        end_prog;
    end
    5: begin fw_prologue(1); fw_puts("BOOT\n"); fw_wait_idle; end_prog; end
    6: fw_isa_selftest;
    endcase
end endtask
endmodule
