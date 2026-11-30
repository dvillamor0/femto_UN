// SPDX-License-Identifier: Apache-2.0
// INTEGRACION POR INSTRUCCION (femto completo): una prueba por instruccion del Quark (RV32I + RDCYCLE).
// Cada programa recorre el camino real (flash QSPI -> MappedSPIMultidrop -> CPU -> decodificador) y se compara
// con el ISS de referencia (lib/rviss.vh): 1) traza de PC en el bus, 2) registros, 3) enrutado de datos.
// Port a Verilog nativo de test_integration_isa.py.   make integration_isa
`timescale 1ns/1ps
`define LEVEL "integration_isa"
`define WATCHDOG_NS 900000000
`include "soc_defs.vh"
module femto_TB;
`include "tb_common.vh"
`include "rvasm.vh"
`include "soc_tb.vh"
`include "rviss.vh"
`include "fw.vh"

localparam DATA = 32'h2000, RAMB = 32'h10000;
integer rl [0:31]; integer nrl;
integer i, k, a, b; reg [31:0] tmp32;
task rl_clear; begin nrl = 0; end endtask
task rl_add; input integer r; begin rl[nrl] = r; nrl = nrl + 1; end endtask
task put_data; integer j; reg [95:0] d; begin
    d = {8'h92,8'h34,8'h56,8'h78,8'hCA,8'hFE,8'h00,8'h80,8'h7F,8'hFF,8'h82,8'h01};
    for (j = 0; j < 12; j = j + 1) flash_put(DATA + j, d[8*j +: 8]);
end endtask

// ejecuta, compara con el ISS (trazas de PC, registros) y comprueba que las busquedas salen de la flash
task run_case; input integer maxc;
    integer n_hw, j, first_bad; reg done; integer offf;
    begin
        mon_en = 1; boot_run(maxc);
        iss_load_from_pmem; iss_run(halt_a, 200000);
        check_eq(iss_err, 0, "ISS sin errores");
        offf = 0; n_hw = 0; done = 0; first_bad = -1;
        for (j = 0; j < ev_n && !done; j = j + 1) if (ev_state[j] === 5'b00001) begin
            if (ev_cs[j] !== CS_FLASH) offf = offf + 1;
            if (n_hw < iss_nt && ev_addr[j] !== iss_trace[n_hw] && first_bad < 0) first_bad = n_hw;
            n_hw = n_hw + 1;
            if (ev_addr[j] === halt_a) done = 1;
        end
        check_eq(offf, 0, "busquedas de instruccion fuera de la flash");
        check(first_bad < 0, "traza de PC distinta de la del ISS");
        if (first_bad >= 0) $display("    primer paso distinto: %0d (bus=0x%0x ISS=0x%0x)", first_bad, ev_addr[first_bad], iss_trace[first_bad]);
        check_eq(n_hw, iss_nt, "longitud de la traza de PC");
        for (j = 0; j < nrl; j = j + 1) check_idx(rl[j], reg_get(rl[j]), iss_x[rl[j]], "registro vs ISS");
    end
endtask
function integer n_data_acc; input [6:0] cs_expect; integer j;   // accesos de datos con cs distinto del esperado
    begin n_data_acc = 0; for (j = 0; j < ev_n; j = j + 1) if (ev_state[j] !== 5'b00001 && ev_cs[j] !== cs_expect) n_data_acc = n_data_acc + 1; end
endfunction
function integer has_data_word; input [31:0] wa; integer j;
    begin has_data_word = 0; for (j = 0; j < ev_n; j = j + 1) if (ev_state[j] !== 5'b00001 && (ev_addr[j] & 32'hFFFFFFFC) === wa) has_data_word = 1; end
endfunction

task t_lui; begin new_prog; rl_clear; emit(rv_LUI(5, 20'hABCDE)); emit(rv_LUI(6, 20'h80000)); emit(rv_LUI(7, 0)); emit(rv_LUI(8, 20'hFFFFF));
    rl_add(5); rl_add(6); rl_add(7); rl_add(8); end_prog; run_case(900000); end endtask
task t_auipc; begin new_prog; rl_clear; emit(rv_AUIPC(5, 20'h00001)); emit(rv_AUIPC(6, 20'h000FF)); emit(rv_AUIPC(7, 0)); emit(rv_AUIPC(8, 20'h0A5A5));
    rl_add(5); rl_add(6); rl_add(7); rl_add(8); end_prog; run_case(900000); end endtask
task t_jal; begin
    new_prog; rl_clear;
    emit(rv_JAL(5, 12)); emit(rv_I(ADDI, 6, 0, 32'h7AD)); emit(rv_I(ADDI, 7, 0, 32'h7AD)); emit(rv_I(ADDI, 8, 0, 5));
    emit(rv_JAL(0, 12)); emit(rv_I(ADDI, 9, 0, 32'h7AD)); emit(rv_I(ADDI, 10, 0, 32'h7AD));
    emit(rv_I(ADDI, 12, 0, 3));
    emit(rv_I(ADDI, 12, 12, -1)); emit(rv_B(BNE, 12, 0, -4));
    emit(rv_JAL(13, 8)); emit(rv_I(ADDI, 14, 0, 32'h7AD)); emit(rv_I(ADDI, 15, 0, 1));
    rl_add(5); rl_add(8); rl_add(12); rl_add(13); rl_add(15); end_prog; run_case(900000);
    for (i = 0; i < 5; i = i + 1) begin k = (i==0)?6:(i==1)?7:(i==2)?9:(i==3)?10:14; check(reg_get(k) !== 32'h7AD, "se ejecuto una instruccion saltada"); end
end endtask
task t_jalr; begin
    new_prog; rl_clear;
    emit(rv_AUIPC(7, 0)); emit(rv_JALR(5, 7, 13)); emit(rv_I(ADDI, 6, 0, 32'h7AD)); emit(rv_I(ADDI, 8, 0, 9));
    emit(rv_AUIPC(9, 0)); emit(rv_JALR(9, 9, 12)); emit(rv_I(ADDI, 10, 0, 32'h7AD)); emit(rv_I(ADDI, 11, 0, 4));
    emit(rv_AUIPC(12, 0)); emit(rv_I(ADDI, 12, 12, 20)); emit(rv_JALR(0, 12, -4)); emit(rv_I(ADDI, 13, 0, 32'h7AD)); emit(rv_I(ADDI, 14, 0, 8));
    rl_add(5); rl_add(8); rl_add(9); rl_add(11); rl_add(14); end_prog; run_case(900000);
    check(reg_get(6) !== 32'h7AD && reg_get(10) !== 32'h7AD && reg_get(13) !== 32'h7AD, "JALR no salto la instruccion intermedia");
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
    rl_add(14); end_prog; run_case(900000);
    expect_reg(14, 3, "vueltas del bucle hacia atras");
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
    end_prog; run_case(900000);
    check_eq(n_data_acc(CS_FLASH), 0, "accesos de datos no enrutados a la flash");
    check(has_data_word(DATA) && has_data_word(DATA + 4), "no se vieron los accesos esperados en el bus");
end endtask

// --- stores a SPI RAM ---
task t_sw; begin
    new_prog; rl_clear;
    emit_li(1, RAMB + 32'h100); emit_li(2, 32'h12345678); emit(rv_S(SW, 2, 1, 0)); emit_li(3, 32'h2AAAAAAA); emit(rv_S(SW, 3, 1, 4));
    emit(rv_L(LW, 10, 1, 0)); emit(rv_L(LW, 11, 1, 4)); emit_li(4, RAMB + 32'h108); emit_li(5, 1); emit(rv_S(SW, 5, 4, -4)); emit(rv_L(LW, 12, 1, 4));
    rl_add(10); rl_add(11); rl_add(12); end_prog; run_case(2000000);
    k = 0; for (i = 0; i < ev_n; i = i + 1) if (ev_w[i]) begin if (ev_cs[i] !== CS_RAM) k = k + 1; end
    check_eq(k, 0, "escrituras no enrutadas a la SPI RAM");
    check_eq(ram_get_be(32'h100), 32'h12345678, "RAM[0x100]"); check_eq(ram_get_be(32'h104), 32'h00000001, "RAM[0x104]");
end endtask
task t_sb; begin
    new_prog; rl_clear;
    emit_li(1, RAMB + 32'h200); emit_li(2, 32'h11223344); emit(rv_S(SW, 2, 1, 0)); emit_li(3, 32'hAA); emit(rv_S(SB, 3, 1, 1)); emit(rv_L(LW, 10, 1, 0));
    emit_li(3, 32'h55); emit(rv_S(SB, 3, 1, 3)); emit(rv_L(LW, 11, 1, 0)); emit_li(3, 32'h77); emit(rv_S(SB, 3, 1, 0)); emit(rv_L(LW, 12, 1, 0));
    rl_add(10); rl_add(11); rl_add(12); end_prog; run_case(3000000);
end endtask
task t_sh; begin
    new_prog; rl_clear;
    emit_li(1, RAMB + 32'h300); emit_li(2, 32'h11223344); emit(rv_S(SW, 2, 1, 0)); emit_li(3, 32'hBEEF); emit(rv_S(SH, 3, 1, 0)); emit(rv_L(LW, 10, 1, 0));
    emit_li(3, 32'h7ACE); emit(rv_S(SH, 3, 1, 2)); emit(rv_L(LW, 11, 1, 0));
    rl_add(10); rl_add(11); end_prog; run_case(3000000);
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
    end_prog; run_case(900000);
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
    end_prog; run_case(900000);
end endtask
task t_sh_imm; input integer op; reg [31:0] av; integer s; begin
    new_prog; rl_clear;
    for (k = 0; k < 4; k = k + 1) begin
        case (k) 0: begin av = 32'h80000001; s = 0; end 1: begin av = 32'h80000001; s = 1; end 2: begin av = 32'hDEADBEEF; s = 31; end
                 default: begin av = (op == SLLI) ? 32'd1 : 32'h80000000; s = 16; end endcase
        emit_li(1, av); emit(rv_SH(op, 10 + k, 1, s)); rl_add(10 + k);
    end
    end_prog; run_case(900000);
end endtask

task t_rdcycle; integer d1, d2; begin
    new_prog; emit(rv_RDCYCLE(5));
    for (i = 0; i < 10; i = i + 1) emit(rv_I(ADDI, 7, 7, 1));
    emit(rv_RDCYCLE(6)); emit(rv_R(SUB, 8, 6, 5)); emit(rv_RDCYCLE(9)); emit(rv_R(SUB, 10, 9, 6)); end_prog;
    boot_run(300000);
    d1 = reg_get(8); d2 = reg_get(10);
    info("RDCYCLE delta(11 instr)", d1); info("RDCYCLE delta(2 instr)", d2);
    check(d1 >= FETCH_CYCLES_MIN * 11 && d1 <= FETCH_CYCLES_MAX * 11, "delta cycles de 11 instrucciones fuera de rango");
    check(d2 >= FETCH_CYCLES_MIN * 2 && d2 <= FETCH_CYCLES_MAX * 2, "delta cycles de 2 instrucciones fuera de rango");
    check(reg_get(6) !== reg_get(5) && reg_get(9) !== reg_get(6), "RDCYCLE no avanza");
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
    end_prog; boot_run(900000);
    expect_reg(2, 0, "x2 mtvec previo"); expect_reg(3, 32'h1234, "x3"); expect_reg(4, 32'h1234, "x4"); expect_reg(5, 32'h15, "x5");
    expect_reg(6, 32'h15, "x6"); expect_reg(7, 32'h1F, "x7"); expect_reg(8, 32'h1C, "x8");
end endtask
task t_csr_mstatus; begin
    new_prog;
    emit(rv_CSR(CSRRSI, 1, CSR_MSTATUS, 5'd8));  emit(rv_CSR(CSRRS, 2, CSR_MSTATUS, 0));   // x1 = 0, x2 = 8 (MIE)
    emit(rv_CSR(CSRRCI, 3, CSR_MSTATUS, 5'd8));  emit(rv_CSR(CSRRS, 4, CSR_MSTATUS, 0));   // x3 = 8, x4 = 0
    end_prog; boot_run(900000);
    expect_reg(1, 0, "x1"); expect_reg(2, 8, "x2 (MIE=1)"); expect_reg(3, 8, "x3"); expect_reg(4, 0, "x4 (MIE=0)");
end endtask
task t_csr_ro; begin     // mepc y mcause no son escribibles por software; cycleh arranca en 0
    new_prog; emit_li(1, 32'h555);
    emit(rv_CSR(CSRRW, 0, CSR_MEPC, 1)); emit(rv_CSR(CSRRS, 2, CSR_MEPC, 0));
    emit(rv_CSR(CSRRW, 0, CSR_MCAUSE, 1)); emit(rv_CSR(CSRRS, 3, CSR_MCAUSE, 0));
    emit(rv_CSR(CSRRS, 4, CSR_CYCLEH, 0));
    end_prog; boot_run(900000);
    expect_reg(2, 0, "mepc tras CSRRW"); expect_reg(3, 0, "mcause tras CSRRW"); expect_reg(4, 0, "cycleh");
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
task run_irq; input integer n_pulses; input integer first_cyc; input integer gap_cyc; integer j; begin
    mon_en = 0; soc_boot(1, 1); run_cycles(first_cyc);
    for (j = 0; j < n_pulses; j = j + 1) begin irq_pulse; run_cycles(gap_cyc); end
    run_to_halt(halt_a, 900000);
end endtask
task t_irq_mret; begin build_irq_prog(MRET, 1, 0); run_irq(1, 1200, 100);
    expect_reg(20, 1, "handler ejecutado una vez"); expect_reg(5, 20, "main completo tras MRET"); expect_reg(22, 32'h80000000, "mcause=1 dentro del handler");
    expect_reg(23, 0, "mcause=0 tras MRET"); tmp32 = reg_get(21); check(tmp32 !== 0 && tmp32 < 32'h200 && (tmp32 & 3) == 0, "mepc dentro de main y alineado");
end endtask
task t_irq_ecall; begin build_irq_prog(ECALL, 1, 0); run_irq(1, 1200, 100);
    expect_reg(20, 1, "handler una vez"); expect_reg(5, 20, "ECALL retorno a mepc (actua como MRET)"); expect_reg(23, 0, "mcause=0");
end endtask
task t_irq_ebreak; begin build_irq_prog(EBREAK, 1, 0); run_irq(1, 1200, 100);
    expect_reg(20, 1, "handler una vez"); expect_reg(5, 20, "EBREAK retorno a mepc (actua como MRET)"); expect_reg(23, 0, "mcause=0");
end endtask
task t_irq_masked; begin build_irq_prog(MRET, 0, 0); run_irq(1, 1200, 100);
    expect_reg(20, 0, "con MIE=0 el handler no corre"); expect_reg(5, 20, "main completo");
end endtask
task t_irq_pending_until_return; begin       // 2a peticion durante el handler: no anida, se atiende tras MRET
    build_irq_prog(MRET, 1, 12); run_irq(2, 1200, 1500);
    expect_reg(20, 2, "handler ejecutado dos veces (la 2a peticion espero a MRET)"); expect_reg(5, 20, "main completo");
end endtask

task dispatch; input integer n;
    case (n)
        `T(1,  "isa_lui",    t_lui)
        `T(2,  "isa_auipc",  t_auipc)
        `T(3,  "isa_jal",    t_jal)
        `T(4,  "isa_jalr",   t_jalr)
        `T(5,  "isa_beq",    t_br(BEQ))
        `T(6,  "isa_bne",    t_br(BNE))
        `T(7,  "isa_blt",    t_br(BLT))
        `T(8,  "isa_bge",    t_br(BGE))
        `T(9,  "isa_bltu",   t_br(BLTU))
        `T(10, "isa_bgeu",   t_br(BGEU))
        `T(11, "isa_lb",     t_ld(LB, 1))
        `T(12, "isa_lbu",    t_ld(LBU, 1))
        `T(13, "isa_lh",     t_ld(LH, 2))
        `T(14, "isa_lhu",    t_ld(LHU, 2))
        `T(15, "isa_lw",     t_ld(LW, 4))
        `T(16, "isa_sw",     t_sw)
        `T(17, "isa_sb",     t_sb)
        `T(18, "isa_sh",     t_sh)
        `T(19, "isa_add",    t_r(ADD))
        `T(20, "isa_sub",    t_r(SUB))
        `T(21, "isa_sll",    t_r(SLL))
        `T(22, "isa_slt",    t_r(SLT))
        `T(23, "isa_sltu",   t_r(SLTU))
        `T(24, "isa_xor",    t_r(XOR))
        `T(25, "isa_srl",    t_r(SRL))
        `T(26, "isa_sra",    t_r(SRA))
        `T(27, "isa_or",     t_r(OR))
        `T(28, "isa_and",    t_r(AND))
        `T(29, "isa_addi",   t_i(ADDI))
        `T(30, "isa_slti",   t_i(SLTI))
        `T(31, "isa_sltiu",  t_i(SLTIU))
        `T(32, "isa_xori",   t_i(XORI))
        `T(33, "isa_ori",    t_i(ORI))
        `T(34, "isa_andi",   t_i(ANDI))
        `T(35, "isa_slli",   t_sh_imm(SLLI))
        `T(36, "isa_srli",   t_sh_imm(SRLI))
        `T(37, "isa_srai",   t_sh_imm(SRAI))
        `T(38, "isa_rdcycle", t_rdcycle)
        `T(39, "isa_csr_mtvec_rw",            t_csr_mtvec)
        `T(40, "isa_csr_mstatus_mie",         t_csr_mstatus)
        `T(41, "isa_csr_mepc_mcause_readonly", t_csr_ro)
        `T(42, "isa_irq_taken_and_mret",      t_irq_mret)
        `T(43, "isa_irq_return_with_ecall",   t_irq_ecall)
        `T(44, "isa_irq_return_with_ebreak",  t_irq_ebreak)
        `T(45, "isa_irq_masked_when_mie0",    t_irq_masked)
        `T(46, "isa_irq_no_nesting_pending",  t_irq_pending_until_return)
    endcase
endtask
initial tb_main(46);
endmodule
