// SPDX-License-Identifier: Apache-2.0
// Banco Verilog de la INTEGRACION POR INSTRUCCION: arma el programa de cada instruccion (RV32I + CSR/IRQ) en la flash y calcula la
// referencia con el ISS (lib rviss.vh): publica en exp_idx/exp_val los registros del ISS y en iss_trace/iss_nt su traza de PC.
// cocotb (test_integration_isa.py) arranca la CPU, compara la traza de fetch del bus y los registros, y hace los assert.
// tc = numero de prueba (orden de test_integration_isa.py).  Protocolo: ver tb/soc_bench.vh
`timescale 1ns/1ps
module femto_TB;
`include "soc_bench.vh"

localparam DATA = 32'h2000, RAMB = 32'h10000;
integer rl [0:31]; integer nrl;
integer i, k, a, b; reg [31:0] tmp32;
task rl_clear; begin nrl = 0; end endtask
task rl_add; input integer r; begin rl[nrl] = r; nrl = nrl + 1; end endtask
task put_data; integer j; reg [95:0] d; begin
    d = {8'h92,8'h34,8'h56,8'h78,8'hCA,8'hFE,8'h00,8'h80,8'h7F,8'hFF,8'h82,8'h01};
    for (j = 0; j < 12; j = j + 1) flash_put(DATA + j, d[8*j +: 8]);
end endtask

// referencia: ejecuta el ISS sobre la imagen de la flash y publica los registros a comparar (rl[]) y su traza
task isa_finish; integer j; begin
    iss_load_from_pmem; iss_run(halt_a, 200000);
    for (j = 0; j < nrl; j = j + 1) ex_reg(rl[j], iss_x[rl[j]]);
    ex_info(0, iss_nt); ex_info(1, iss_err);
end endtask

task t_lui; begin new_prog; rl_clear; emit(rv_LUI(5, 20'hABCDE)); emit(rv_LUI(6, 20'h80000)); emit(rv_LUI(7, 0)); emit(rv_LUI(8, 20'hFFFFF));
    rl_add(5); rl_add(6); rl_add(7); rl_add(8); end_prog; isa_finish; end endtask
task t_auipc; begin new_prog; rl_clear; emit(rv_AUIPC(5, 20'h00001)); emit(rv_AUIPC(6, 20'h000FF)); emit(rv_AUIPC(7, 0)); emit(rv_AUIPC(8, 20'h0A5A5));
    rl_add(5); rl_add(6); rl_add(7); rl_add(8); end_prog; isa_finish; end endtask
task t_jal; begin
    new_prog; rl_clear;
    emit(rv_JAL(5, 12)); emit(rv_I(ADDI, 6, 0, 32'h7AD)); emit(rv_I(ADDI, 7, 0, 32'h7AD)); emit(rv_I(ADDI, 8, 0, 5));
    emit(rv_JAL(0, 12)); emit(rv_I(ADDI, 9, 0, 32'h7AD)); emit(rv_I(ADDI, 10, 0, 32'h7AD));
    emit(rv_I(ADDI, 12, 0, 3));
    emit(rv_I(ADDI, 12, 12, -1)); emit(rv_B(BNE, 12, 0, -4));
    emit(rv_JAL(13, 8)); emit(rv_I(ADDI, 14, 0, 32'h7AD)); emit(rv_I(ADDI, 15, 0, 1));
    rl_add(5); rl_add(8); rl_add(12); rl_add(13); rl_add(15); end_prog; isa_finish;
end endtask
task t_jalr; begin
    new_prog; rl_clear;
    emit(rv_AUIPC(7, 0)); emit(rv_JALR(5, 7, 13)); emit(rv_I(ADDI, 6, 0, 32'h7AD)); emit(rv_I(ADDI, 8, 0, 9));
    emit(rv_AUIPC(9, 0)); emit(rv_JALR(9, 9, 12)); emit(rv_I(ADDI, 10, 0, 32'h7AD)); emit(rv_I(ADDI, 11, 0, 4));
    emit(rv_AUIPC(12, 0)); emit(rv_I(ADDI, 12, 12, 20)); emit(rv_JALR(0, 12, -4)); emit(rv_I(ADDI, 13, 0, 32'h7AD)); emit(rv_I(ADDI, 14, 0, 8));
    rl_add(5); rl_add(8); rl_add(9); rl_add(11); rl_add(14); end_prog; isa_finish;
end endtask

// --- branches ---
function [63:0] br_pair; input integer op; input integer kk;     // {a,b}
    begin
        case (op)
            BEQ:  br_pair = (kk == 0) ? {32'd5, 32'd5} : {32'd5, 32'd6};
            BNE:  br_pair = (kk == 0) ? {32'd5, 32'd6} : {32'd7, 32'd7};
            BLT:  br_pair = (kk == 0) ? {32'hFFFFFFFF, 32'd1} : {32'd1, 32'hFFFFFFFF};
            BGE:  br_pair = (kk == 0) ? {32'd1, 32'hFFFFFFFF} : {32'hFFFFFFFF, 32'd1};
            BLTU: br_pair = (kk == 0) ? {32'd1, 32'hFFFFFFFF} : {32'hFFFFFFFF, 32'd1};
            default: br_pair = (kk == 0) ? {32'hFFFFFFFF, 32'd1} : {32'd1, 32'hFFFFFFFF};
        endcase
    end
endfunction
task t_br; input integer op; integer lp, d; reg [63:0] pr; begin
    new_prog; rl_clear;
    for (k = 0; k < 2; k = k + 1) begin
        pr = br_pair(op, k); d = 10 + k;
        emit_li(1, pr[63:32]); emit_li(2, pr[31:0]); emit(rv_I(ADDI, d, 0, 1)); emit(rv_B(op, 1, 2, 8)); emit(rv_I(ADDI, d, 0, 0)); rl_add(d);
    end
    emit(rv_I(ADDI, 14, 0, 0));
    if (op == BNE || op == BLT || op == BLTU) begin
        emit_li(3, 0); emit_li(4, 3); lp = pc; emit(rv_I(ADDI, 14, 14, 1)); emit(rv_I(ADDI, 3, 3, 1)); emit(rv_B(op, 3, 4, lp - pc));
    end else if (op == BGE || op == BGEU) begin
        emit_li(3, 3); emit_li(4, 1); lp = pc; emit(rv_I(ADDI, 14, 14, 1)); emit(rv_I(ADDI, 3, 3, -1)); emit(rv_B(op, 3, 4, lp - pc));
    end else begin
        emit_li(3, 0); emit_li(7, 1); lp = pc; emit(rv_I(ADDI, 14, 14, 1)); emit(rv_I(ADDI, 3, 3, 1)); emit(rv_I(SLTIU, 6, 3, 3)); emit(rv_B(op, 6, 7, lp - pc));
    end
    rl_add(14); end_prog; isa_finish;
end endtask

// --- loads (desde flash) ---
task t_ld; input integer op; input integer size; integer off; begin
    new_prog; rl_clear; put_data; emit_li(1, DATA); k = 0;
    for (off = 0; off < 12; off = off + size) begin
        if (!(off == 8 && size == 2 && 0)) begin
            if (k < 6 && (size != 4 || off <= 8)) begin emit(rv_L(op, 10 + k, 1, off)); rl_add(10 + k); k = k + 1; end
        end
    end
    emit_li(2, DATA + 8); emit(rv_L(op, 20, 2, -size)); rl_add(20);
    end_prog; isa_finish;
end endtask

// --- stores a SPI RAM ---
task t_sw; begin
    new_prog; rl_clear;
    emit_li(1, RAMB + 32'h100); emit_li(2, 32'h12345678); emit(rv_S(SW, 2, 1, 0)); emit_li(3, 32'h2AAAAAAA); emit(rv_S(SW, 3, 1, 4));
    emit(rv_L(LW, 10, 1, 0)); emit(rv_L(LW, 11, 1, 4)); emit_li(4, RAMB + 32'h108); emit_li(5, 1); emit(rv_S(SW, 5, 4, -4)); emit(rv_L(LW, 12, 1, 4));
    rl_add(10); rl_add(11); rl_add(12); end_prog; isa_finish;
    ex_ram(32'h100, 32'h12345678); ex_ram(32'h104, 32'h00000001);
end endtask
task t_sb; begin
    new_prog; rl_clear;
    emit_li(1, RAMB + 32'h200); emit_li(2, 32'h11223344); emit(rv_S(SW, 2, 1, 0)); emit_li(3, 32'hAA); emit(rv_S(SB, 3, 1, 1)); emit(rv_L(LW, 10, 1, 0));
    emit_li(3, 32'h55); emit(rv_S(SB, 3, 1, 3)); emit(rv_L(LW, 11, 1, 0)); emit_li(3, 32'h77); emit(rv_S(SB, 3, 1, 0)); emit(rv_L(LW, 12, 1, 0));
    rl_add(10); rl_add(11); rl_add(12); end_prog; isa_finish;
end endtask
task t_sh; begin
    new_prog; rl_clear;
    emit_li(1, RAMB + 32'h300); emit_li(2, 32'h11223344); emit(rv_S(SW, 2, 1, 0)); emit_li(3, 32'hBEEF); emit(rv_S(SH, 3, 1, 0)); emit(rv_L(LW, 10, 1, 0));
    emit_li(3, 32'h7ACE); emit(rv_S(SH, 3, 1, 2)); emit(rv_L(LW, 11, 1, 0));
    rl_add(10); rl_add(11); end_prog; isa_finish;
end endtask

// --- ALU ---
function [63:0] r_pair; input integer op; input integer kk;
    begin
        case (op)
            ADD:  r_pair = (kk==0) ? {32'h7FFFFFFF, 32'd1} : (kk==1) ? {32'h80000000, 32'hFFFFFFFF} : {32'd5, 32'd7};
            SUB:  r_pair = (kk==0) ? {32'd0, 32'd1} : (kk==1) ? {32'h80000000, 32'd1} : {32'd100, 32'd58};
            SLL:  r_pair = (kk==0) ? {32'd1, 32'd31} : (kk==1) ? {32'hFFFFFFFF, 32'h00001564} : {32'h80000001, 32'd0};
            SLT:  r_pair = (kk==0) ? {32'hFFFFFFFF, 32'd1} : (kk==1) ? {32'd1, 32'hFFFFFFFF} : {32'd5, 32'd5};
            SLTU: r_pair = (kk==0) ? {32'hFFFFFFFF, 32'd1} : (kk==1) ? {32'd1, 32'hFFFFFFFF} : {32'd5, 32'd5};
            XOR:  r_pair = (kk==0) ? {32'hAAAAAAAA, 32'h55555555} : (kk==1) ? {32'hFFFFFFFF, 32'hFFFFFFFF} : {32'h12345678, 32'd0};
            SRL:  r_pair = (kk==0) ? {32'h80000000, 32'd31} : (kk==1) ? {32'hF0F0F0F0, 32'd4} : {32'hDEADBEEF, 32'd35};
            SRA:  r_pair = (kk==0) ? {32'h80000000, 32'd31} : (kk==1) ? {32'hF0F0F0F0, 32'd4} : {32'h7FFFFFFF, 32'd227};
            OR:   r_pair = (kk==0) ? {32'hAAAA0000, 32'h00005555} : (kk==1) ? {32'd0, 32'd0} : {32'h80000000, 32'd1};
            default: r_pair = (kk==0) ? {32'hFFFF0000, 32'h0F0F0F0F} : (kk==1) ? {32'hFFFFFFFF, 32'h80000001} : {32'h12345678, 32'd0};
        endcase
    end
endfunction
task t_r; input integer op; reg [63:0] pr; begin
    new_prog; rl_clear;
    for (k = 0; k < 3; k = k + 1) begin pr = r_pair(op, k); emit_li(1, pr[63:32]); emit_li(2, pr[31:0]); emit(rv_R(op, 10 + k, 1, 2)); rl_add(10 + k); end
    pr = r_pair(op, 0); emit_li(1, pr[63:32]); emit_li(2, pr[31:0]); emit(rv_R(op, 1, 1, 2)); rl_add(1);
    end_prog; isa_finish;
end endtask
function [63:0] i_pair; input integer op; input integer kk;     // {a, imm}
    begin
        case (op)
            ADDI:  i_pair = (kk==0) ? {32'h7FFFFFFF, 32'd1} : (kk==1) ? {32'd0, -32'sd1} : {32'd100, -32'sd2048};
            SLTI:  i_pair = (kk==0) ? {32'hFFFFFFFF, 32'd0} : (kk==1) ? {32'd5, 32'd6} : {32'h80000000, -32'sd1};
            SLTIU: i_pair = (kk==0) ? {32'hFFFFFFFF, -32'sd1} : (kk==1) ? {32'd1, 32'd2} : {32'd0, -32'sd2048};
            XORI:  i_pair = (kk==0) ? {32'hAAAAAAAA, 32'h555} : (kk==1) ? {32'hFFFFFFFF, -32'sd1} : {32'h12345678, 32'd0};
            ORI:   i_pair = (kk==0) ? {32'h80000000, 32'h7FF} : (kk==1) ? {32'd0, -32'sd2048} : {32'h0F0F0F0F, 32'd0};
            default: i_pair = (kk==0) ? {32'hFFFFFFFF, 32'h7FF} : (kk==1) ? {32'hFFFFFFFF, -32'sd1} : {32'h12345678, 32'h0F0};
        endcase
    end
endfunction
task t_i; input integer op; reg [63:0] pr; begin
    new_prog; rl_clear;
    for (k = 0; k < 3; k = k + 1) begin pr = i_pair(op, k); emit_li(1, pr[63:32]); emit(rv_I(op, 10 + k, 1, pr[31:0])); rl_add(10 + k); end
    pr = i_pair(op, 0); emit_li(1, pr[63:32]); emit(rv_I(op, 1, 1, pr[31:0])); rl_add(1);
    end_prog; isa_finish;
end endtask
task t_sh_imm; input integer op; reg [31:0] av; integer s; begin
    new_prog; rl_clear;
    for (k = 0; k < 4; k = k + 1) begin
        case (k) 0: begin av = 32'h80000001; s = 0; end 1: begin av = 32'h80000001; s = 1; end 2: begin av = 32'hDEADBEEF; s = 31; end
                 default: begin av = (op == SLLI) ? 32'd1 : 32'h80000000; s = 16; end endcase
        emit_li(1, av); emit(rv_SH(op, 10 + k, 1, s)); rl_add(10 + k);
    end
    end_prog; isa_finish;
end endtask

task t_rdcycle; begin
    new_prog; emit(rv_RDCYCLE(5));
    for (i = 0; i < 10; i = i + 1) emit(rv_I(ADDI, 7, 7, 1));
    emit(rv_RDCYCLE(6)); emit(rv_R(SUB, 8, 6, 5)); emit(rv_RDCYCLE(9)); emit(rv_R(SUB, 10, 9, 6)); end_prog;
end endtask
// ---- CSR / interrupciones / MRET (el Quark actual ya no ejecuta ECALL/EBREAK como NOP: son MRET) ----
task t_csr_mtvec; begin
    new_prog; emit_li(1, 32'h1234);
    emit(rv_CSR(CSRRW, 2, CSR_MTVEC, 1));          // x2 = mtvec anterior (0); mtvec = 0x1234
    emit(rv_CSR(CSRRS, 3, CSR_MTVEC, 0));          // x3 = 0x1234 (lectura)
    emit(rv_CSR(CSRRWI, 4, CSR_MTVEC, 5'h15));     // x4 = 0x1234; mtvec = 0x15
    emit(rv_CSR(CSRRS, 5, CSR_MTVEC, 0));          // x5 = 0x15
    emit(rv_CSR(CSRRSI, 6, CSR_MTVEC, 5'h0A));     // x6 = 0x15; mtvec = 0x1F
    emit(rv_CSR(CSRRCI, 7, CSR_MTVEC, 5'h03));     // x7 = 0x1F; mtvec = 0x1C
    emit(rv_CSR(CSRRS, 8, CSR_MTVEC, 0));          // x8 = 0x1C
    end_prog;
    ex_reg(2, 0); ex_reg(3, 32'h1234); ex_reg(4, 32'h1234); ex_reg(5, 32'h15);
    ex_reg(6, 32'h15); ex_reg(7, 32'h1F); ex_reg(8, 32'h1C);
end endtask
task t_csr_mstatus; begin
    new_prog;
    emit(rv_CSR(CSRRSI, 1, CSR_MSTATUS, 5'd8));  emit(rv_CSR(CSRRS, 2, CSR_MSTATUS, 0));   // x1 = 0, x2 = 8 (MIE)
    emit(rv_CSR(CSRRCI, 3, CSR_MSTATUS, 5'd8));  emit(rv_CSR(CSRRS, 4, CSR_MSTATUS, 0));   // x3 = 8, x4 = 0
    end_prog;
    ex_reg(1, 0); ex_reg(2, 8); ex_reg(3, 8); ex_reg(4, 0);
end endtask
task t_csr_ro; begin     // mepc y mcause no son escribibles por software; cycleh arranca en 0
    new_prog; emit_li(1, 32'h555);
    emit(rv_CSR(CSRRW, 0, CSR_MEPC, 1)); emit(rv_CSR(CSRRS, 2, CSR_MEPC, 0));
    emit(rv_CSR(CSRRW, 0, CSR_MCAUSE, 1)); emit(rv_CSR(CSRRS, 3, CSR_MCAUSE, 0));
    emit(rv_CSR(CSRRS, 4, CSR_CYCLEH, 0));
    end_prog;
    ex_reg(2, 0); ex_reg(3, 0); ex_reg(4, 0);
end endtask
// programa con handler en 0x1000; main incrementa x5 20 veces; el handler incrementa x20, lee mepc/mcause y retorna con `ret_w`
task build_irq_prog; input [31:0] ret_w; input enable_mie; input integer hbody_nops; integer j; begin
    new_prog;
    org(32'h1000);
    emit(rv_I(ADDI, 20, 20, 1)); emit(rv_CSR(CSRRS, 21, CSR_MEPC, 0)); emit(rv_CSR(CSRRS, 22, CSR_MCAUSE, 0));
    for (j = 0; j < hbody_nops; j = j + 1) emit(NOP);
    emit(ret_w);
    org(0);
    emit(rv_I(ADDI, 5, 0, 0)); emit(rv_I(ADDI, 20, 0, 0));
    emit_li(1, 32'h1000); emit(rv_CSR(CSRRW, 0, CSR_MTVEC, 1));
    if (enable_mie) emit(rv_CSR(CSRRSI, 0, CSR_MSTATUS, 5'd8));
    for (j = 0; j < 20; j = j + 1) emit(rv_I(ADDI, 5, 5, 1));
    emit(rv_CSR(CSRRS, 23, CSR_MCAUSE, 0));
    end_prog;
end endtask
task t_irq_mret; begin build_irq_prog(MRET, 1, 0);   ex_reg(20, 1); ex_reg(5, 20); ex_reg(22, 32'h80000000); ex_reg(23, 0); end endtask
task t_irq_ecall; begin build_irq_prog(ECALL, 1, 0);  ex_reg(20, 1); ex_reg(5, 20); ex_reg(23, 0); end endtask
task t_irq_ebreak; begin build_irq_prog(EBREAK, 1, 0); ex_reg(20, 1); ex_reg(5, 20); ex_reg(23, 0); end endtask
task t_irq_masked; begin build_irq_prog(MRET, 0, 0);  ex_reg(20, 0); ex_reg(5, 20); end endtask
task t_irq_pending_until_return; begin build_irq_prog(MRET, 1, 12); ex_reg(20, 2); ex_reg(5, 20); end endtask   // 2a peticion en el handler: espera al MRET

task bld; begin
    case (tc)
        1: t_lui;
        2: t_auipc;
        3: t_jal;
        4: t_jalr;
        5: t_br(BEQ);
        6: t_br(BNE);
        7: t_br(BLT);
        8: t_br(BGE);
        9: t_br(BLTU);
        10: t_br(BGEU);
        11: t_ld(LB, 1);
        12: t_ld(LBU, 1);
        13: t_ld(LH, 2);
        14: t_ld(LHU, 2);
        15: t_ld(LW, 4);
        16: t_sw;
        17: t_sb;
        18: t_sh;
        19: t_r(ADD);
        20: t_r(SUB);
        21: t_r(SLL);
        22: t_r(SLT);
        23: t_r(SLTU);
        24: t_r(XOR);
        25: t_r(SRL);
        26: t_r(SRA);
        27: t_r(OR);
        28: t_r(AND);
        29: t_i(ADDI);
        30: t_i(SLTI);
        31: t_i(SLTIU);
        32: t_i(XORI);
        33: t_i(ORI);
        34: t_i(ANDI);
        35: t_sh_imm(SLLI);
        36: t_sh_imm(SRLI);
        37: t_sh_imm(SRAI);
        38: t_rdcycle;
        39: t_csr_mtvec;
        40: t_csr_mstatus;
        41: t_csr_ro;
        42: t_irq_mret;
        43: t_irq_ecall;
        44: t_irq_ebreak;
        45: t_irq_masked;
        46: t_irq_pending_until_return;
    endcase
end endtask
endmodule
