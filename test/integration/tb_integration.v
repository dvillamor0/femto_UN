// SPDX-License-Identifier: Apache-2.0
// Banco Verilog de las PRUEBAS DE INTEGRACION (femto completo): arma el programa de cada prueba en la flash y publica las
// expectativas; cocotb (test_integration.py) arranca la CPU, lee registros / pines / modelos y hace los assert.
// tc = numero de prueba (orden de test_integration.py).  Protocolo: ver tb/soc_bench.vh
`timescale 1ns/1ps
module femto_TB;
`include "soc_bench.vh"
integer i, k;
reg [31:0] vals [0:7];

task bld; begin
    new_prog;
    case (tc)
    1: begin   // i01: primer fetch desde la flash
        emit(rv_I(ADDI, 5, 0, 7)); end_prog; ex_reg(5, 7);
    end
    2: begin   // i00: la instruccion de la direccion 0 se ejecuta
        emit(rv_I(ADDI, 5, 0, 11)); emit(rv_I(ADDI, 6, 0, 22)); end_prog; ex_reg(5, 11); ex_reg(6, 22);
    end
    3: begin   // i02: integridad del flujo de instrucciones (40 instrucciones consecutivas)
        emit(rv_I(ADDI, 5, 0, 1)); k = 1;
        for (i = 2; i <= 20; i = i + 1) begin emit(rv_I(ADDI, 5, 5, i)); k = k + i; end
        vals[0] = 0;
        for (i = 0; i < 20; i = i + 1) begin emit(rv_I(XORI, 6, (i ? 6 : 0), 32'h55 + i)); vals[0] = vals[0] ^ (32'h55 + i); end
        end_prog; ex_reg(5, k); ex_reg(6, vals[0]); ex_info(0, pc / 4);
    end
    4: begin   // i03: decodificador de direcciones
        emit_li(10, 32'h00001000); emit(rv_L(LW, 11, 10, 0));
        emit_li(10, 32'h00010000); emit(rv_L(LW, 11, 10, 0));
        emit_li(10, 32'h00400010); emit(rv_L(LW, 11, 10, 0));
        emit_li(10, 32'h00020000); emit(rv_L(LW, 11, 10, 0));
        emit_li(10, 32'h01400010); emit(rv_L(LW, 11, 10, 0));
        end_prog;
    end
    5: begin   // i04: sw/lw de palabras a la SPI RAM
        vals[0] = 32'h1; vals[1] = 32'h12345678; vals[2] = 32'h7FFFFFFF; vals[3] = 32'h55555555; vals[4] = 32'h2AAAAAAA;
        emit_li(10, 32'h10000);
        for (i = 0; i < 5; i = i + 1) begin emit_li(11, vals[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
        for (i = 0; i < 5; i = i + 1) emit(rv_L(LW, 12 + i, 10, 4 * i));
        end_prog; for (i = 0; i < 5; i = i + 1) begin ex_reg(12 + i, vals[i]); ex_ram(4 * i, vals[i]); end
    end
    6: begin   // i05: palabras de 32 bits con el bit 31 en 1
        vals[0] = 32'h80000000; vals[1] = 32'hFFFFFFFF; vals[2] = 32'hDEADBEEF; vals[3] = 32'h80000001;
        emit_li(10, 32'h10100);
        for (i = 0; i < 4; i = i + 1) begin emit_li(11, vals[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
        for (i = 0; i < 4; i = i + 1) emit(rv_L(LW, 12 + i, 10, 4 * i));
        end_prog; for (i = 0; i < 4; i = i + 1) ex_reg(12 + i, vals[i]);
    end
    7: begin   // i06: sb / lbu / lhu sobre la SPI RAM
        emit_li(10, 32'h10200); emit_li(11, 32'h11223344); emit(rv_S(SW, 11, 10, 0));
        emit_li(12, 32'hAA); emit(rv_S(SB, 12, 10, 1));
        emit(rv_L(LW, 13, 10, 0)); emit(rv_L(LBU, 14, 10, 2)); emit(rv_L(LHU, 15, 10, 2));
        end_prog; ex_reg(13, 32'h1122AA44); ex_reg(14, 32'h22); ex_reg(15, 32'h1122);
    end
    8: begin   // i07: handshake busy
        emit_li(10, 32'h10000); emit_li(11, 5); emit(rv_S(SW, 11, 10, 0));
        emit_li(12, UART_BASE); emit(rv_S(SW, 0, 12, 16)); end_prog;
    end
    9: begin   // i08: camino de escritura de la UART
        fw_prologue(0);
        emit(rv_I(ADDI, 5, 0, "Z")); emit(rv_S(SW, 5, 28, 8)); emit(rv_I(ADDI, 6, 0, 8)); emit(rv_S(SW, 6, 28, 16)); emit(rv_S(SW, 0, 28, 16));
        end_prog;
    end
    10: begin  // i09: camino de lectura del estado de la UART
        fw_prologue(0);
        emit(rv_I(ADDI, 5, 0, 8'h55)); emit(rv_S(SW, 5, 28, 8)); emit(rv_I(ADDI, 6, 0, 8)); emit(rv_S(SW, 6, 28, 16)); emit(rv_S(SW, 0, 28, 16));
        emit(rv_L(LW, 7, 28, 16));
        k = pc; emit(rv_L(LW, 8, 28, 16)); emit(rv_B(BNE, 8, 0, k - pc));
        emit(rv_L(LW, 9, 28, 16));
        end_prog; ex_reg(9, 0);
    end
    11: begin  // i10: sin diafonia flash / RAM
        emit_li(10, 32'h10000); emit_li(11, 9); emit(rv_S(SW, 11, 10, 0)); emit(rv_L(LW, 12, 10, 0)); end_prog;
    end
    12: begin  // i11: un store al espacio de la flash se ignora
        emit_li(10, 32'h2000); emit_li(11, 32'h1234); emit(rv_S(SW, 11, 10, 0)); emit(rv_I(ADDI, 5, 0, 77)); end_prog; ex_reg(5, 77);
    end
    13: begin  // i12: direcciones no mapeadas hacen alias a la flash (0x500000 & 0x3FFFFF = 0x100000)
        emit_li(10, 32'h00500000); emit(rv_L(LW, 5, 10, 0)); emit_li(10, 32'h00100000); emit(rv_L(LW, 6, 10, 0)); end_prog;
        flash_put(32'h100000, 8'h11); flash_put(32'h100001, 8'hEE); flash_put(32'h100002, 8'hFF); flash_put(32'h100003, 8'hC0);
        ex_reg(5, 32'hC0FFEE11); ex_reg(6, 32'hC0FFEE11);
    end
    endcase
end endtask
endmodule
