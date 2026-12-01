// SPDX-License-Identifier: Apache-2.0
// Banco Verilog de las PRUEBAS FUNCIONALES (femto completo): arma el programa RV32I de cada prueba en la flash y publica la
// referencia (rvasm.vh: ref_alu / ref_br / literales) en exp_idx/exp_val.  cocotb (test_functional.py) arranca la CPU,
// observa pines (TXD, RXD, LEDS), lee registros y hace los assert.  tc = nº de prueba; sub = caso (pruebas con varios programas).
`timescale 1ns/1ps
module femto_TB;
`include "soc_bench.vh"
integer i, k, r, s, n;
reg [31:0] a, b, v;
reg [7:0] dbytes [0:11];
reg [31:0] rl_exp [0:63]; integer rl_reg [0:63];

task t_f01; begin   // 3 pares de operandos (sub), 10 operaciones registro-registro
    case (sub) 0: begin a = 32'h80000000; b = 32'h1F; end 1: begin a = 32'hDEADBEEF; b = 32'h12345678; end default: begin a = 32'hFFFFFFFF; b = 1; end endcase
    nsub = 3; new_prog; emit_li(1, a); emit_li(2, b);
    for (k = 0; k < 10; k = k + 1) emit(rv_R(k, 10 + k, 1, 2));
    end_prog; for (k = 0; k < 10; k = k + 1) ex_reg(10 + k, ref_alu(k, a, b));
end endtask
task t_f02; integer imm; begin   // 4 pares (registro, inmediato), 6 operaciones con inmediato
    case (sub) 0: begin a = 32'h7FFFFFFF; imm = 1; end 1: begin a = 32'h80000000; imm = -1; end 2: begin a = 32'h12345678; imm = -2048; end default: begin a = 32'hFFFF; imm = 2047; end endcase
    nsub = 4; new_prog; emit_li(1, a);
    for (k = 0; k < 6; k = k + 1) emit(rv_I(k, 10 + k, 1, imm));
    end_prog; for (k = 0; k < 6; k = k + 1) ex_reg(10 + k, ref_alu((k==0)?ADD:(k==1)?SLT:(k==2)?SLTU:(k==3)?XOR:(k==4)?OR:AND, a, sext32(imm, 12)));
end endtask
task t_f03; integer sh_list [0:4]; begin
    sh_list[0] = 0; sh_list[1] = 1; sh_list[2] = 5; sh_list[3] = 16; sh_list[4] = 31;
    a = 32'h80000001; new_prog; emit_li(1, a); r = 5; n = 0;
    for (i = 0; i < 5; i = i + 1) begin
        s = sh_list[i]; emit_li(2, (32'hABC << 5) | s);
        for (k = 0; k < 3; k = k + 1) begin emit(rv_R((k==0)?SLL:(k==1)?SRL:SRA, r, 1, 2)); ex_reg(r, ref_alu((k==0)?SLL:(k==1)?SRL:SRA, a, s)); r = r + 1; end
        for (k = 0; k < 3; k = k + 1) if (r <= 27) begin emit(rv_SH(k, r, 1, s)); ex_reg(r, ref_alu((k==0)?SLL:(k==1)?SRL:SRA, a, s)); r = r + 1; end
    end
    end_prog;
end endtask
task t_f04; integer op, kk; reg [63:0] pr; begin
    new_prog; r = 10;
    for (op = 0; op < 6; op = op + 1) for (kk = 0; kk < 2; kk = kk + 1) begin
        case (op)
            BEQ:  pr = (kk == 0) ? {32'd5, 32'd5} : {32'd5, 32'd6};
            BNE:  pr = (kk == 0) ? {32'd5, 32'd6} : {32'd7, 32'd7};
            BLT:  pr = (kk == 0) ? {32'hFFFFFFFF, 32'd1} : {32'd1, 32'hFFFFFFFF};
            BGE:  pr = (kk == 0) ? {32'd1, 32'hFFFFFFFF} : {32'hFFFFFFFF, 32'd1};
            BLTU: pr = (kk == 0) ? {32'd1, 32'hFFFFFFFF} : {32'hFFFFFFFF, 32'd1};
            default: pr = (kk == 0) ? {32'hFFFFFFFF, 32'd1} : {32'd1, 32'hFFFFFFFF};
        endcase
        emit_li(1, pr[63:32]); emit_li(2, pr[31:0]); emit(rv_I(ADDI, r, 0, 1)); emit(rv_B(op, 1, 2, 8)); emit(rv_I(ADDI, r, 0, 0));
        ex_reg(r, ref_br(op, pr[63:32], pr[31:0])); r = r + 1;
    end
    end_prog;
end endtask
task t_f05; integer call1, ret1, end_jump, func, lp, tgt; begin
    new_prog; emit(rv_I(ADDI, 20, 0, 0));
    call1 = pc; emit(rv_JAL(1, 0));
    ret1 = pc; emit(rv_I(ADDI, 21, 20, 0)); end_jump = pc; emit(rv_JAL(0, 0));
    func = pc; emit(rv_I(ADDI, 20, 20, 5)); emit(rv_JALR(0, 1, 0));
    patch(call1, rv_JAL(1, func - call1));
    patch(end_jump, rv_JAL(0, pc - end_jump));
    emit(rv_I(ADDI, 4, 0, 0)); emit(rv_I(ADDI, 5, 0, 10));
    lp = pc; emit(rv_R(ADD, 4, 4, 5)); emit(rv_I(ADDI, 5, 5, -1)); emit(rv_B(BNE, 5, 0, lp - pc));
    emit(rv_I(ADDI, 6, 0, 0));
    tgt = pc; emit(rv_AUIPC(7, 0)); emit(rv_JALR(8, 7, 13));
    emit(rv_I(ADDI, 9, 0, 32'h7AD)); emit(rv_I(ADDI, 10, 0, 32'h2A));
    end_prog;
    ex_reg(1, ret1); ex_reg(20, 5); ex_reg(21, 5); ex_reg(4, 55); ex_reg(8, tgt + 8); ex_reg(10, 32'h2A);
end endtask
task t_f06; integer pa, pb; begin
    new_prog; emit(rv_LUI(1, 20'h12345)); emit(rv_LUI(2, 20'hFFFFF)); emit(rv_LUI(3, 20'h80000));
    pa = pc; emit(rv_AUIPC(4, 20'h00001)); pb = pc; emit(rv_AUIPC(5, 20'h000FF)); end_prog;
    ex_reg(1, 32'h12345000); ex_reg(2, 32'hFFFFF000); ex_reg(3, 32'h80000000); ex_reg(4, pa + 32'h1000); ex_reg(5, (pb + 32'hFF000) & 32'h00FFFFFF);
end endtask
task t_f07; integer sz, off, op; reg [31:0] raw; begin
    {dbytes[11],dbytes[10],dbytes[9],dbytes[8],dbytes[7],dbytes[6],dbytes[5],dbytes[4],dbytes[3],dbytes[2],dbytes[1],dbytes[0]} = {8'h92,8'h34,8'h56,8'h78,8'hCA,8'hFE,8'h00,8'h80,8'h7F,8'hFF,8'h82,8'h01};
    new_prog; emit_li(1, 32'h2000); r = 10;
    for (i = 0; i < 12; i = i + 1) flash_put(32'h2000 + i, dbytes[i]);
    for (op = 0; op < 5; op = op + 1) begin
        sz = (op == LB || op == LBU) ? 1 : (op == LH || op == LHU) ? 2 : 4;
        for (off = 0; off < 12; off = off + sz) if (r <= 30) begin
            emit(rv_L(op, r, 1, off));
            raw = 0; for (k = 0; k < sz; k = k + 1) raw = raw | (dbytes[off + k] << (8 * k));
            ex_reg(r, (op == LB || op == LH) ? sext32(raw, 8 * sz) : raw); r = r + 1;
        end
    end
    end_prog;
end endtask
task t_f08; integer call1, donej, fact, to_epi, rec, loop, epi; begin
    new_prog; emit_li(2, 32'h10FF0); emit(rv_I(ADDI, 10, 0, 6));
    call1 = pc; emit(rv_JAL(1, 0)); donej = pc; emit(rv_JAL(0, 0));
    fact = pc;
    emit(rv_I(ADDI, 2, 2, -8)); emit(rv_S(SW, 1, 2, 4)); emit(rv_S(SW, 10, 2, 0));
    emit(rv_I(ADDI, 5, 0, 2)); emit(rv_B(BGE, 10, 5, 12));
    emit(rv_I(ADDI, 10, 0, 1)); to_epi = pc; emit(rv_JAL(0, 0));
    emit(rv_I(ADDI, 10, 10, -1)); rec = pc; emit(rv_JAL(1, fact - rec));
    emit(rv_L(LW, 6, 2, 0)); emit(rv_I(ADDI, 7, 0, 0)); emit(rv_I(ADDI, 8, 10, 0));
    loop = pc; emit(rv_R(ADD, 7, 7, 8)); emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, loop - pc));
    emit(rv_I(ADDI, 10, 7, 0));
    epi = pc; emit(rv_L(LW, 1, 2, 4)); emit(rv_I(ADDI, 2, 2, 8)); emit(rv_JALR(0, 1, 0));
    patch(to_epi, rv_JAL(0, epi - to_epi)); patch(call1, rv_JAL(1, fact - call1)); patch(donej, rv_JAL(0, pc - donej));
    end_prog; ex_reg(10, 720);
end endtask
task t_f09; begin
    rl_exp[0] = 32'h00000000; rl_exp[1] = 32'h7FFFFFFF; rl_exp[2] = 32'h2468ACE0; rl_exp[3] = 32'h13579BDF; rl_exp[4] = 32'h40000001; rl_exp[5] = 32'h00000002;
    rl_exp[6] = 32'h80000000; rl_exp[7] = 32'hFFFFFFFF;
    new_prog; emit_li(10, 32'h10400);
    for (i = 0; i < 8; i = i + 1) begin emit_li(11, rl_exp[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
    for (i = 0; i < 8; i = i + 1) emit(rv_L(LW, 12 + i, 10, 4 * i));
    end_prog; for (i = 0; i < 8; i = i + 1) ex_reg(12 + i, rl_exp[i]);
end endtask
task t_f10; begin
    new_prog; emit_li(10, 32'h10800); emit_li(11, 32'h01020304); emit(rv_S(SW, 11, 10, 0)); emit_li(12, 32'h7F); emit(rv_S(SB, 12, 10, 3));
    emit(rv_L(LBU, 13, 10, 3)); emit(rv_L(LBU, 14, 10, 0)); emit_li(15, 32'h1234); emit(rv_S(SH, 15, 10, 4)); emit(rv_L(LHU, 16, 10, 4));
    end_prog; ex_reg(13, 32'h7F); ex_reg(14, 32'h04); ex_reg(16, 32'h1234);
end endtask
task t_f11; begin new_prog; fw_prologue(0); fw_char("A"); end_prog; end endtask
task t_f12; integer wait_pc; begin
    new_prog; fw_prologue(0);
    wait_pc = pc; emit(rv_L(LW, 5, 28, 16)); emit(rv_I(ANDI, 5, 5, 32'h100)); emit(rv_B(BEQ, 5, 0, wait_pc - pc));
    emit(rv_L(LW, 10, 28, 8)); emit(rv_I(ADDI, 6, 0, 1)); emit(rv_S(SW, 6, 28, 16)); emit(rv_S(SW, 0, 28, 16));
    end_prog;
end endtask
task t_f13; begin
    new_prog; fw_prologue(0);
    emit(rv_I(ADDI, 5, 0, 4)); emit(rv_S(SW, 5, 28, 16)); emit(rv_S(SW, 0, 28, 16)); emit(rv_S(SW, 5, 28, 16)); emit(rv_S(SW, 0, 28, 16));
    end_prog;
end endtask
task t_f14; begin
    new_prog; emit(rv_RDCYCLE(5));
    for (i = 0; i < 10; i = i + 1) emit(rv_I(ADDI, 7, 7, 1));
    emit(rv_RDCYCLE(6)); end_prog;
end endtask
task t_f15; begin nsub = 2; new_prog; emit(rv_R(ADD, 20, 9, 0)); end_prog; end endtask      // cocotb arranca dos veces con semillas distintas
task t_f40; begin   // mini RAM (0x20000): sw/lw, sb/sh y lectura fuera de los 128 B
    new_prog; emit_li(10, 32'h20000); emit_li(11, 32'h01020304); emit(rv_S(SW, 11, 10, 0)); emit_li(12, 32'h7F); emit(rv_S(SB, 12, 10, 3));
    emit(rv_L(LW, 13, 10, 0)); emit_li(15, 32'h1234); emit(rv_S(SH, 15, 10, 4)); emit(rv_L(LHU, 16, 10, 4)); emit(rv_L(LBU, 17, 10, 1));
    emit_li(18, 32'h20080); emit(rv_L(LW, 19, 18, 0)); end_prog;
    ex_reg(13, 32'h7F020304); ex_reg(16, 32'h1234); ex_reg(17, 32'h03); ex_reg(19, 0);
end endtask
task t_f41; begin   // RAM de pila (0x30000..0x3007F): push/pop con sp
    new_prog; emit_li(2, 32'h30080); emit(rv_I(ADDI, 2, 2, -8)); emit_li(5, 32'hDEADBEEF); emit_li(6, 32'h12345678);
    emit(rv_S(SW, 5, 2, 0)); emit(rv_S(SW, 6, 2, 4)); emit(rv_L(LW, 7, 2, 4)); emit(rv_L(LW, 8, 2, 0)); emit(rv_I(ADDI, 2, 2, 8)); end_prog;
    ex_reg(7, 32'h12345678); ex_reg(8, 32'hDEADBEEF); ex_reg(2, 32'h30080);
end endtask

task bld; begin
    case (tc)
        1: t_f01;   2: t_f02;   3: t_f03;   4: t_f04;   5: t_f05;   6: t_f06;   7: t_f07;   8: t_f08;   9: t_f09;
        10: t_f10;  11: t_f11;  12: t_f12;  13: t_f13;  14: t_f14;  15: t_f15;  16: t_f40;  17: t_f41;
    endcase
end endtask
endmodule
