// SPDX-License-Identifier: Apache-2.0
// Banco Verilog de las PRUEBAS DE ACEPTACION (REQ-01 .. REQ-08): arma el firmware de cada requisito en la flash.
// cocotb (test_acceptance.py) mide con criterios cuantitativos desde los pines (TXD / RXD / LEDS) y hace los assert.
// tc = nº de prueba (orden de test_acceptance.py).  Protocolo: ver tb/soc_bench.vh
`timescale 1ns/1ps
module femto_TB;
`include "soc_bench.vh"
integer i;
reg [31:0] vals [0:7];
task bld; begin
    new_prog;
    case (tc)
    1, 9, 10: begin fw_prologue(1); fw_puts("OK\n"); fw_wait_idle; end_prog; end                 // REQ-01 / REQ-07 / REQ-08: banner
    2: fw_isa_selftest;                                                                          // REQ-02: autotest RV32I
    3: begin                                                                                     // REQ-03: SPI RAM 32 bits
        vals[0] = 32'h80000001; vals[1] = 32'hFFFFFFFF; vals[2] = 32'hDEADBEEF; vals[3] = 32'h12345678;
        vals[4] = 32'h80000000; vals[5] = 32'h7FFFFFFF; vals[6] = 32'hAAAAAAAA; vals[7] = 32'h55555555;
        fw_prologue(1); emit_li(10, 32'h10000); emit(rv_I(ADDI, 20, 0, 0));
        for (i = 0; i < 8; i = i + 1) begin emit_li(11, vals[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
        for (i = 0; i < 8; i = i + 1) begin emit(rv_L(LW, 12, 10, 4 * i)); emit_li(13, vals[i]); emit(rv_B(BEQ, 12, 13, 8)); emit(rv_I(ADDI, 20, 20, 1)); end
        fw_char("M"); fw_char("E"); fw_char("M"); fw_char("="); fw_put_hex(5'd20, 2); fw_char(8'h0A); fw_wait_idle; end_prog;
    end
    4: begin                                                                                     // REQ-04: ciclos/instruccion con RDCYCLE
        fw_prologue(1); emit(rv_RDCYCLE(5));
        for (i = 0; i < 100; i = i + 1) emit(rv_I(ADDI, 7, 7, 1));
        emit(rv_RDCYCLE(6)); emit(rv_R(SUB, 8, 6, 5));
        fw_char("C"); fw_char("Y"); fw_char("="); fw_put_hex(5'd8, 4); fw_char(8'h0A); fw_wait_idle; end_prog;
    end
    5: begin fw_prologue(1); emit(rv_I(ADDI, 27, 0, 8'h55)); fw_putc(5'd27); fw_wait_idle; end_prog; end   // REQ-05: transmite 0x55
    7: begin fw_echo; halt_addr = 32'hFFFFFFFF; end                                              // REQ-06: eco de lo recibido
    endcase
end endtask
endmodule
