// SPDX-License-Identifier: Apache-2.0
// Banco Verilog de las PRUEBAS UNITARIAS del nucleo FemtoRV32 "Quark" (src/femtorv32_quark.v): RV32I + CSR (mstatus, mtvec, mepc,
// mcause, cycle/cycleh) + interrupcion externa + MRET.
//   VERILOG (este banco): DUT (uut), modelo de memoria con estados de espera aleatorios, mini-ensamblador (rvasm.vh), ISS de
//     referencia (rviss.vh) y el armado de cada programa de prueba + sus expectativas.
//   COCOTB (test_unit_quark.py): reset, interrupcion (pin irq), ejecucion hasta el halt, lectura de registros / memoria / traza de
//     fetch y TODOS los assert.
// Protocolo: cocotb escribe tc (prueba) y sub (caso) y da un pulso a `build`; el banco publica:
//   halt_addr, nsub, exp_a[0..nexp-1] (palabras esperadas en RES_BASE), exp_idx/exp_val (registros esperados), info[0..15],
//   ftrace[]/nft (fetch observados), iss_x/iss_trace/iss_nt/iss_mem (referencia del ISS para las pruebas aleatorias), halted.
// ECALL/EBREAK (SYSTEM con funct3 = 0) se ejecutan como MRET (PC <- mepc).   +FST=<archivo> guarda las ondas.
`timescale 1ns/1ps
`define PMEM mem
module femto_TB;
`include "rng.vh"
`include "rvasm.vh"
`include "rviss.vh"
localparam MEM_SIZE = 32'h40000, ADDR_WIDTH = 24, RF_EXTRA = 1;

reg clk = 0, reset = 0, irq = 0, mem_rbusy = 0, mem_wbusy = 0; reg [31:0] mem_rdata = 0;
wire [31:0] mem_addr, mem_wdata; wire [3:0] mem_wmask; wire mem_rstrb;
FemtoRV32 uut (.clk(clk), .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wmask(mem_wmask), .mem_rdata(mem_rdata), .mem_rstrb(mem_rstrb),
               .mem_rbusy(mem_rbusy), .mem_wbusy(mem_wbusy), .interrupt_request(irq), .reset(reset));

reg [8*256-1:0] fst_path;
initial if ($value$plusargs("FST=%s", fst_path)) begin $dumpfile(fst_path); $dumpvars(0, femto_TB); end

// ---- control / escenario ----
reg [15:0] tc = 0, sub = 0; reg build = 0;
reg [7:0] mem [0:MEM_SIZE-1];
integer rbusy_max = 0, wbusy_max = 0;
reg [31:0] ftrace [0:65535]; integer nft = 0; reg [31:0] halt_addr = 32'hFFFFFFFF; reg halted = 0; integer n_err = 0;
integer rcnt = 0, wcnt = 0, kk;
integer nsub = 1, exp_n = 0; integer exp_idx [0:63]; reg [31:0] exp_val [0:63];
reg [31:0] info [0:15];
reg [31:0] exp_a [0:8191]; integer nexp;
reg [7:0] exp_m [0:31];            // bytes esperados de una region de memoria (store_widths_and_lanes), base en info[0]
task ex_reg; input integer i; input [31:0] v; begin exp_idx[exp_n] = i; exp_val[exp_n] = v; exp_n = exp_n + 1; end endtask
task addexp; input [31:0] v; begin exp_a[nexp] = v; nexp = nexp + 1; end endtask

// ---------------- modelo de memoria (muestrea en el flanco de bajada) ----------------
always @(negedge clk) begin : memmodel
    reg [31:0] base, a;
    if (reset !== 1'b1) begin rcnt = 0; wcnt = 0; mem_rbusy <= 0; mem_wbusy <= 0; end
    else begin
        a = mem_addr;
        if (mem_wmask !== 4'b0000) begin
            base = a & 32'hFFFFFFFC & 32'h00FFFFFF;
            if (^a === 1'bx) begin n_err = n_err + 1; end
            else begin
                if (^mem_wdata === 1'bx) n_err = n_err + 1;
                if (base + 3 < MEM_SIZE) begin
                    if (mem_wmask[0]) mem[base]   = mem_wdata[7:0];
                    if (mem_wmask[1]) mem[base+1] = mem_wdata[15:8];
                    if (mem_wmask[2]) mem[base+2] = mem_wdata[23:16];
                    if (mem_wmask[3]) mem[base+3] = mem_wdata[31:24];
                end
            end
            kk = rng_range(0, wbusy_max); wcnt = kk ? kk + 1 : 0;
        end else if (wcnt > 0) wcnt = wcnt - 1;
        mem_wbusy <= (wcnt > 0);
        if (mem_rstrb === 1'b1) begin
            kk = rng_range(0, rbusy_max); rcnt = kk ? kk + 1 : 0;
            if (uut.state === 5'b00001 && ^a !== 1'bx) begin
                if (nft < 65536) ftrace[nft] = a; nft = nft + 1;
                if (a === halt_addr) halted = 1;
            end
        end else if (rcnt > 0) rcnt = rcnt - 1;
        mem_rbusy <= (rcnt > 0);
        base = a & 32'hFFFFFFFC & 32'h00FFFFFF;
        if (rcnt > 1) mem_rdata <= 32'hDEADBEEF;
        else if (^a !== 1'bx && base + 3 < MEM_SIZE) mem_rdata <= {mem[base+3], mem[base+2], mem[base+1], mem[base]};
        else mem_rdata <= 0;
    end
end
// cada reset (cocotb pone reset=0) reinicia la traza de fetch y la bandera halted
always @(negedge reset) begin halted = 0; nft = 0; end

task mem_clear; integer i; begin for (i = 0; i < MEM_SIZE; i = i + 1) mem[i] = 8'h00; pc = 0; pm_hi = 0; n_res = 0; end endtask
task rf_zero; integer i; begin for (i = 0; i < 32; i = i + 1) uut.regfile.u_sram.mem[i] = 32'd0; end endtask
function [31:0] rd32; input integer a; begin rd32 = {mem[a+3], mem[a+2], mem[a+1], mem[a]}; end endfunction
task wr32; input integer a; input [31:0] v; begin mem[a] = v[7:0]; mem[a+1] = v[15:8]; mem[a+2] = v[23:16]; mem[a+3] = v[31:24]; end endtask
task tb_init; begin mem_clear; rf_zero; rbusy_max = 0; wbusy_max = 0; halted = 0; nft = 0; n_err = 0; nexp = 0; exp_n = 0; nsub = 1; halt_addr = 32'hFFFFFFFF; end endtask
integer ha;
task prog_halt; begin emit_halt(ha); halt_addr = ha; end endtask

function [31:0] corner; input integer i; begin
    case (i) 0: corner = 0; 1: corner = 1; 2: corner = 2; 3: corner = 32'h7FFFFFFF; 4: corner = 32'h80000000; 5: corner = 32'h80000001; 6: corner = 32'hFFFFFFFF;
        7: corner = 32'hFFFFFFFE; 8: corner = 32'h0000FFFF; 9: corner = 32'hFFFF0000; 10: corner = 32'h12345678; 11: corner = 32'hDEADBEEF; 12: corner = 32'h55555555; default: corner = 32'hAAAAAAAA; endcase
end endfunction
function integer imm_corner; input integer i; begin
    case (i) 0: imm_corner = 0; 1: imm_corner = 1; 2: imm_corner = -1; 3: imm_corner = 2; 4: imm_corner = -2; 5: imm_corner = 2047; 6: imm_corner = -2048;
        7: imm_corner = 32'h7FF; 8: imm_corner = 32'h555; 9: imm_corner = -32'h556; 10: imm_corner = 32'h123; default: imm_corner = -32'h321; endcase
end endfunction
function [31:0] iop2alu_f; input integer k; begin case (k) ADDI: iop2alu_f = ADD; SLTI: iop2alu_f = SLT; SLTIU: iop2alu_f = SLTU; XORI: iop2alu_f = XOR; ORI: iop2alu_f = OR; default: iop2alu_f = AND; endcase end endfunction

task ex_info; input integer k; input [31:0] v; begin info[k] = v; end endtask
integer i, j, k, op, a_i, b_i, s, n; reg [31:0] av, bv, got, strict; integer p0, p1, p2;

// ======================================================================= PRUEBAS DIRIGIDAS
task t_reset_fetch; begin tb_init; emit(rv_I(ADDI, 1, 0, 5)); prog_halt; ex_reg(1, 5); end endtask
task t_lui_auipc; integer imm; begin
    tb_init; init_results; nexp = 0;
    for (i = 0; i < 7; i = i + 1) begin
        case (i) 0: imm = 0; 1: imm = 1; 2: imm = 32'h12345; 3: imm = 32'h7FFFF; 4: imm = 32'h80000; 5: imm = 32'hFFFFF; default: imm = 32'hABCDE; endcase
        emit(rv_LUI(1, imm)); store_result(1); addexp(imm << 12);
    end
    for (i = 0; i < 5; i = i + 1) begin
        case (i) 0: imm = 0; 1: imm = 1; 2: imm = 32'h00FFF; 3: imm = 32'h0A5A5; default: imm = 32'h000FF; endcase
        p0 = pc; emit(rv_AUIPC(2, imm)); store_result(2); addexp((p0 + (imm << 12)) & 32'h00FFFFFF);
    end
    emit(rv_LUI(0, 20'hFFFFF)); emit(rv_AUIPC(0, 20'h1234)); emit(rv_R(ADD, 3, 0, 0)); store_result(3); addexp(0);
    prog_halt;
end endtask
task t_auipc_width; begin
    tb_init; init_results; p0 = pc; emit(rv_AUIPC(1, 20'h12345)); store_result(1); prog_halt;
    ex_info(0, p0 + (32'h12345 << 12));       // valor RV32I estricto; el Quark trunca a 24 bits
end endtask
task t_alu_reg; begin
    tb_init; init_results; nexp = 0;
    for (op = 0; op < 10; op = op + 1) for (a_i = 0; a_i < 11; a_i = a_i + 1) for (b_i = 0; b_i < 11; b_i = b_i + 1) begin
        emit_li(1, corner(a_i)); emit_li(2, corner(b_i)); emit(rv_R(op, 3, 1, 2)); store_result(3); addexp(ref_alu(op, corner(a_i), corner(b_i)));
    end
    prog_halt;
end endtask
task t_alu_imm; begin
    tb_init; init_results; nexp = 0;
    for (op = 0; op < 6; op = op + 1) for (a_i = 0; a_i < 14; a_i = a_i + 1) for (b_i = 0; b_i < 12; b_i = b_i + 1) begin
        emit_li(1, corner(a_i)); emit(rv_I(op, 3, 1, imm_corner(b_i))); store_result(3); addexp(ref_alu(iop2alu_f(op), corner(a_i), sext32(imm_corner(b_i), 12)));
    end
    prog_halt;
end endtask
task t_shifts; begin
    tb_init; init_results; nexp = 0;
    for (a_i = 0; a_i < 4; a_i = a_i + 1) begin
        case (a_i) 0: av = 32'h80000001; 1: av = 32'h7FFFFFFF; 2: av = 32'hDEADBEEF; default: av = 1; endcase
        for (s = 0; s < 32; s = s + 1) begin
            for (op = 0; op < 3; op = op + 1) begin emit_li(1, av); emit(rv_SH(op, 3, 1, s)); store_result(3); addexp(ref_alu((op==0)?SLL:(op==1)?SRL:SRA, av, s)); end
            bv = (32'hABCD << 5) | s;
            for (op = 0; op < 3; op = op + 1) begin emit_li(1, av); emit_li(2, bv); emit(rv_R((op==0)?SLL:(op==1)?SRL:SRA, 3, 1, 2)); store_result(3); addexp(ref_alu((op==0)?SLL:(op==1)?SRL:SRA, av, bv)); end
        end
    end
    prog_halt;
end endtask
task t_shift_rdrs; begin
    tb_init; init_results; nexp = 0;
    emit_li(1, 32'h80000000); emit(rv_SH(SRAI, 1, 1, 4)); store_result(1); addexp(32'hF8000000);
    emit_li(2, 3); emit_li(3, 32'hF0); emit(rv_R(SLL, 2, 3, 2)); store_result(2); addexp(32'hF0 << 3);
    emit_li(4, 5); emit(rv_R(SRL, 4, 4, 4)); store_result(4); addexp(0);
    prog_halt;
end endtask
task t_branches; begin
    tb_init; init_results; nexp = 0;
    for (op = 0; op < 6; op = op + 1) for (a_i = 0; a_i < 10; a_i = a_i + 1) for (b_i = 0; b_i < 10; b_i = b_i + 1) begin
        emit_li(1, corner(a_i)); emit_li(2, corner(b_i)); emit(rv_I(ADDI, 3, 0, 1)); emit(rv_B(op, 1, 2, 8)); emit(rv_I(ADDI, 3, 0, 0)); store_result(3);
        addexp(ref_br(op, corner(a_i), corner(b_i)));
    end
    prog_halt;
end endtask
task t_loops; begin
    tb_init; init_results; nexp = 0;
    emit(rv_I(ADDI, 1, 0, 0)); emit(rv_I(ADDI, 2, 0, 20)); emit(rv_R(ADD, 1, 1, 2)); emit(rv_I(ADDI, 2, 2, -1)); emit(rv_B(BNE, 2, 0, -8)); store_result(1); addexp(210);
    emit(rv_I(ADDI, 3, 0, 10)); emit(rv_I(ADDI, 3, 3, -1)); emit(rv_B(BGE, 3, 0, -4)); store_result(3); addexp(32'hFFFFFFFF);
    emit(rv_I(ADDI, 4, 0, 0)); emit(rv_I(ADDI, 5, 0, 7)); emit(rv_I(ADDI, 4, 4, 1)); emit(rv_B(BLTU, 4, 5, -4)); store_result(4); addexp(7);
    emit(rv_I(ADDI, 6, 0, 0)); emit(rv_JAL(0, 4 * 400));
    for (i = 0; i < 399; i = i + 1) emit(rv_I(ADDI, 6, 0, 32'h7A));
    emit(rv_I(ADDI, 6, 6, 1)); store_result(6); addexp(1);
    prog_halt;
end endtask
task t_far; integer bpc, X; begin
    tb_init; init_results; nexp = 0;
    emit(rv_I(ADDI, 1, 0, 1)); bpc = pc; emit(rv_B(BEQ, 1, 1, 4092)); emit(rv_I(ADDI, 3, 0, 32'h7AD));
    org(bpc + 4092); emit(rv_I(ADDI, 4, 0, 32'h2A)); store_result(4); addexp(32'h2A);
    X = 32'h6000; emit(rv_JAL(0, X - pc));
    org(X); emit(rv_B(BEQ, 0, 0, -4096)); emit(rv_I(ADDI, 3, 0, 32'h7AD));
    org(X - 4096); emit(rv_I(ADDI, 7, 0, 32'h33)); store_result(7); addexp(32'h33); store_result(3); addexp(0);
    prog_halt;
end endtask
task t_jal; integer a_pc, c, d; begin
    tb_init; init_results; nexp = 0;
    emit(rv_I(ADDI, 6, 0, 0));
    a_pc = pc; emit(rv_JAL(5, 12)); emit(rv_I(ADDI, 6, 0, 32'h7AD)); emit(rv_I(ADDI, 6, 0, 32'h7AD)); store_result(5); addexp(a_pc + 4); store_result(6); addexp(0);
    c = pc; emit(rv_JAL(1, 8)); emit(rv_JAL(0, 12)); emit(rv_I(ADDI, 7, 0, 32'h55)); emit(rv_JALR(0, 1, 0)); store_result(7); addexp(32'h55); store_result(1); addexp(c + 4);
    d = pc; emit(rv_JAL(0, 12)); emit(rv_I(ADDI, 8, 0, 32'h66)); emit(rv_JAL(0, 8)); emit(rv_JAL(0, -8)); store_result(8); addexp(32'h66);
    emit(rv_JAL(0, 4)); emit(rv_R(ADD, 11, 0, 0)); store_result(11); addexp(0);
    prog_halt;
end endtask
task t_jalr; integer T1, T2, T3, j0, link_a, link_b; begin
    tb_init; init_results; nexp = 0; T1 = 32'h1000; T2 = 32'h1100; T3 = 32'h1200;
    emit(rv_I(ADDI, 7, 0, 0)); emit_li(5, T1 | 1); j0 = pc; emit(rv_JALR(6, 5, 0)); link_a = j0 + 4; emit(rv_I(ADDI, 7, 0, 32'h7AD));
    org(T1); store_result(6); addexp(link_a); store_result(7); addexp(0);
    emit_li(9, T2 + 32'h40); j0 = pc; emit(rv_JALR(9, 9, -32'h40)); link_b = j0 + 4; emit(rv_I(ADDI, 7, 0, 32'h7AD));
    org(T2); store_result(9); addexp(link_b);
    emit_li(10, T3 - 32'h7F0); emit(rv_JALR(0, 10, 32'h7F0)); emit(rv_I(ADDI, 7, 0, 32'h7AD));
    org(T3); emit(rv_R(ADD, 11, 0, 0)); store_result(11); addexp(0); store_result(7); addexp(0);
    prog_halt;
end endtask
reg [7:0] mem0 [0:15];
task t_loadstore; integer base, off, sz, op2, aa; reg [31:0] raw; begin
    tb_init; base = DATA_BASE + 32'h4000;
    wr32(base, 32'h80FF7F01); wr32(base + 4, 32'h01028384); wr32(base + 8, 32'hFFFF0000); wr32(base + 12, 32'h00007FFF);
    for (i = 0; i < 16; i = i + 1) mem0[i] = mem[base + i];
    init_results; nexp = 0; emit_li(1, base);
    for (op2 = 0; op2 < 5; op2 = op2 + 1) begin
        sz = (op2 == LB || op2 == LBU) ? 1 : (op2 == LH || op2 == LHU) ? 2 : 4;
        for (off = 0; off < 16; off = off + sz) begin
            emit(rv_L(op2, 3, 1, off)); store_result(3); raw = 0; for (k = 0; k < sz; k = k + 1) raw = raw | (mem0[off + k] << (8 * k));
            addexp((op2 == LB || op2 == LH) ? sext32(raw, 8 * sz) : raw);
        end
    end
    emit_li(2, base + 16);
    for (i = 0; i < 4; i = i + 1) begin
        case (i) 0: begin op2 = LW; off = -16; sz = 4; end 1: begin op2 = LH; off = -14; sz = 2; end 2: begin op2 = LBU; off = -13; sz = 1; end default: begin op2 = LB; off = -1; sz = 1; end endcase
        emit(rv_L(op2, 3, 2, off)); store_result(3); aa = 16 + off; raw = 0; for (k = 0; k < sz; k = k + 1) raw = raw | (mem0[aa + k] << (8 * k));
        addexp((op2 == LB || op2 == LH) ? sext32(raw, 8 * sz) : raw);
    end
    emit_li(4, base + 4); emit(rv_L(LW, 4, 4, 0)); store_result(4); addexp({mem0[7], mem0[6], mem0[5], mem0[4]});
    emit(rv_L(LW, 0, 1, 0)); emit(rv_R(ADD, 5, 0, 0)); store_result(5); addexp(0);
    prog_halt;
end endtask
reg [7:0] refm [0:31];
task t_storelanes; integer base, off, n2; integer ofs [0:9]; integer opn [0:9]; reg [31:0] sv; integer bad; begin
    tb_init; base = DATA_BASE + 32'h8000; for (i = 0; i < 8; i = i + 1) wr32(base + 4 * i, 32'hAABBCCDD);
    for (i = 0; i < 32; i = i + 1) refm[i] = mem[base + i];
    emit_li(1, base); emit_li(2, 32'h11223344);
    ofs[0] = 0; opn[0] = SB; ofs[1] = 5; opn[1] = SB; ofs[2] = 10; opn[2] = SB; ofs[3] = 15; opn[3] = SB; ofs[4] = 8; opn[4] = SH; ofs[5] = 14; opn[5] = SH;
    ofs[6] = 16; opn[6] = SW; ofs[7] = 23; opn[7] = SB; ofs[8] = 26; opn[8] = SH; ofs[9] = 28; opn[9] = SB;
    sv = 32'h11223344;
    for (i = 0; i < 10; i = i + 1) begin
        emit(rv_S(opn[i], 2, 1, ofs[i])); n2 = (opn[i] == SB) ? 1 : (opn[i] == SH) ? 2 : 4;
        for (k = 0; k < n2; k = k + 1) refm[ofs[i] + k] = sv[8*k +: 8];
    end
    emit_li(3, base + 32); emit_li(4, 32'h99); emit(rv_S(SB, 4, 3, -1)); refm[31] = 8'h99;
    prog_halt; info[0] = base; for (i = 0; i < 32; i = i + 1) exp_m[i] = refm[i];
end endtask
task t_x0; begin
    tb_init; init_results; nexp = 0;
    emit(rv_I(ADDI, 0, 0, 5)); emit(rv_I(ORI, 0, 0, -1)); emit(rv_R(ADD, 0, 0, 0)); emit(rv_SH(SLLI, 0, 0, 3));
    emit(rv_LUI(0, 20'hFFFFF)); emit(rv_JAL(0, 4)); emit(rv_L(LW, 0, 31, 0));
    emit(rv_R(ADD, 1, 0, 0)); store_result(1); addexp(0);
    emit(rv_R(SUB, 2, 0, 31)); store_result(2); addexp(-RES_BASE);
    prog_halt;
end endtask
task t_rdcycle; integer N; begin
    tb_init; init_results; N = 5; emit(rv_RDCYCLE(1)); for (i = 0; i < N; i = i + 1) emit(NOP); emit(rv_RDCYCLE(2)); store_result(1); store_result(2);
    emit(rv_RDCYCLE(3)); emit(NOP); emit(NOP); emit(rv_RDCYCLE(4)); store_result(3); store_result(4);
    prog_halt; ex_info(0, N);
end endtask
task t_cpi; integer cpi, x; reg [31:0] g [0:8]; begin
    tb_init; init_results; emit_li(1, DATA_BASE + 32'h100); emit_li(2, 32'h80000000); emit_li(6, 0);
    for (i = 0; i < 9; i = i + 1) begin
        emit(rv_RDCYCLE(7));
        case (i) 0: emit(rv_I(ADDI, 3, 3, 1)); 1: emit(rv_L(LW, 4, 1, 0)); 2: emit(rv_S(SW, 2, 1, 0)); 3: emit(rv_SH(SLLI, 5, 2, 0)); 4: emit(rv_SH(SLLI, 5, 2, 1));
            5: emit(rv_SH(SRAI, 5, 2, 31)); 6: emit(rv_B(BEQ, 2, 0, 8)); 7: begin emit(rv_B(BEQ, 0, 0, 8)); emit(NOP); end default: emit(rv_JAL(0, 4)); endcase
        emit(rv_RDCYCLE(8)); emit(rv_R(SUB, 9, 8, 7)); store_result(9);
    end
    prog_halt;
end endtask
task t_fib; integer arr, lp, lp2, lp3, srcsum; begin
    tb_init; arr = DATA_BASE + 32'h100; for (i = 0; i < 16; i = i + 1) wr32(arr + 4 * i, (i + 1) * 32'h101);
    init_results; nexp = 0;
    emit(rv_I(ADDI, 1, 0, 0)); emit(rv_I(ADDI, 2, 0, 1)); emit(rv_I(ADDI, 3, 0, 20)); lp = pc;
    emit(rv_R(ADD, 4, 1, 2)); emit(rv_R(ADD, 1, 0, 2)); emit(rv_R(ADD, 2, 0, 4)); emit(rv_I(ADDI, 3, 3, -1)); emit(rv_B(BNE, 3, 0, lp - pc)); store_result(1); addexp(6765);
    emit_li(5, arr); emit(rv_I(ADDI, 6, 0, 16)); emit(rv_I(ADDI, 7, 0, 0)); lp2 = pc;
    emit(rv_L(LW, 8, 5, 0)); emit(rv_R(ADD, 7, 7, 8)); emit(rv_I(ADDI, 5, 5, 4)); emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, lp2 - pc)); store_result(7);
    srcsum = 0; for (i = 0; i < 16; i = i + 1) srcsum = srcsum + (i + 1) * 32'h101; addexp(srcsum);
    emit_li(5, arr); emit_li(9, arr + 32'h100); emit(rv_I(ADDI, 6, 0, 8)); lp3 = pc;
    emit(rv_L(LBU, 8, 5, 0)); emit(rv_S(SB, 8, 9, 0)); emit(rv_I(ADDI, 5, 5, 1)); emit(rv_I(ADDI, 9, 9, 1)); emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, lp3 - pc));
    emit_li(9, arr + 32'h100); emit(rv_L(LW, 10, 9, 0)); emit(rv_L(LW, 11, 9, 4)); store_result(10); store_result(11);
    addexp(rd32(arr)); addexp(rd32(arr + 4));
    prog_halt;
end endtask

// ---- aleatorio diferencial contra el ISS ----
function [31:0] rand_val; input dummy; begin rand_val = (rng_range(0, 99) < 50) ? corner(rng_range(0, 13)) : rng_next(0); end endfunction
function integer rand_imm; input dummy; begin rand_imm = (rng_range(0, 99) < 40) ? imm_corner(rng_range(0, 11)) : rng_range(-2048, 2047); end endfunction
function integer reg_dst; input dummy; integer r; begin r = rng_range(0, 90); reg_dst = (r < 1) ? 0 : 1 + (r % 29); end endfunction
function integer reg_any; input dummy; begin reg_any = rng_range(0, 31); end endfunction
localparam NITEMS = 250;
integer it_k [0:NITEMS]; reg [31:0] it_w [0:NITEMS]; integer it_op [0:NITEMS], it_r1 [0:NITEMS], it_r2 [0:NITEMS], it_skip [0:NITEMS], it_odd [0:NITEMS], it_addr [0:NITEMS];
task gen_random_program; input integer nitems; integer idx, kk2, op2, sz, off, tgt, a, r; reg [31:0] w; begin
    for (idx = 0; idx < nitems; idx = idx + 1) begin
        kk2 = rng_range(0, 99); it_k[idx] = 0;      // 0 = palabra suelta
        if (kk2 < 22)      it_w[idx] = rv_R(rng_range(0, 9), reg_dst(0), reg_any(0), reg_any(0));
        else if (kk2 < 36) it_w[idx] = rv_I(rng_range(0, 5), reg_dst(0), reg_any(0), rand_imm(0));
        else if (kk2 < 46) it_w[idx] = rv_SH(rng_range(0, 2), reg_dst(0), reg_any(0), rng_range(0, 31));
        else if (kk2 < 52) it_w[idx] = rv_LUI(reg_dst(0), rng_next(0) & 32'hFFFFF);
        else if (kk2 < 56) it_w[idx] = rv_AUIPC(reg_dst(0), rng_next(0) & 32'hFFFFF);
        else if (kk2 < 68) begin op2 = rng_range(0, 4); sz = (op2 == LB || op2 == LBU) ? 1 : (op2 == LH || op2 == LHU) ? 2 : 4;
            off = (rng_range(-512, 511) / sz) * sz; it_w[idx] = rv_L(op2, reg_dst(0), 31, off); end
        else if (kk2 < 80) begin op2 = rng_range(0, 2); sz = (op2 == SB) ? 1 : (op2 == SH) ? 2 : 4;
            off = (rng_range(-512, 511) / sz) * sz; it_w[idx] = rv_S(op2, reg_any(0), 31, off); end
        else if (kk2 < 90) begin it_k[idx] = 1; it_op[idx] = rng_range(0, 5); it_r1[idx] = reg_any(0); it_r2[idx] = reg_any(0); it_skip[idx] = rng_range(1, 4); end
        else if (kk2 < 95) begin it_k[idx] = 2; it_r1[idx] = reg_dst(0); it_skip[idx] = rng_range(0, 3); end
        else begin it_k[idx] = 3; it_r1[idx] = reg_dst(0); it_skip[idx] = rng_range(0, 3); it_odd[idx] = rng_range(0, 1); end
    end
    it_k[nitems] = 4;
    tb_init_prog_regs;
    a = pc;
    for (idx = 0; idx <= nitems; idx = idx + 1) begin it_addr[idx] = a; a = a + ((it_k[idx] == 3) ? 8 : 4); end
    ha = it_addr[nitems];
    for (idx = 0; idx <= nitems; idx = idx + 1) begin
        tgt = it_addr[((idx + 1 + it_skip[idx]) < nitems) ? (idx + 1 + it_skip[idx]) : nitems];
        case (it_k[idx])
            0: emit(it_w[idx]);
            1: begin tgt = it_addr[((idx + 1 + it_skip[idx]) < nitems) ? (idx + 1 + it_skip[idx]) : nitems]; emit(rv_B(it_op[idx], it_r1[idx], it_r2[idx], tgt - pc)); end
            2: emit(rv_JAL(it_r1[idx], tgt - pc));
            3: begin emit(rv_AUIPC(30, 0)); emit(rv_JALR(it_r1[idx], 30, (tgt - pc + 4) + it_odd[idx])); end
            default: emit(rv_JAL(0, 0));
        endcase
    end
end endtask
task tb_init_prog_regs; integer r; begin
    for (r = 1; r < 31; r = r + 1) emit_li(r, rand_val(0));
    emit_li(31, DATA_BASE + 32'h200);
end endtask
task random_vs_iss; input integer seed; input integer rb; input integer wb; integer off, r; begin
    tb_init; rng_seed(seed); gen_random_program(NITEMS);
    for (off = 0; off < 32'h400; off = off + 4) wr32(DATA_BASE + off, rng_next(0));
    rbusy_max = rb; wbusy_max = wb; rng_seed(seed + 1000);
    iss_load_from_pmem; for (off = 0; off < 32'h400; off = off + 1) iss_mem[DATA_BASE + off] = mem[DATA_BASE + off];
    iss_run(ha, 100000); halt_addr = ha;
    for (r = 0; r < 32; r = r + 1) ex_reg(r, iss_x[r]);
    info[0] = iss_nt; info[1] = iss_err; nsub = 12;
end endtask
task t_rand0; begin random_vs_iss(100 + sub, 0, 0); nsub = 12; end endtask
task t_rand1; begin random_vs_iss(500 + sub, 4, 4); nsub = 12; end endtask

// ======================================================================= CSR / INTERRUPCIONES / MRET (Quark actual)
task t_csr_rw; begin
    tb_init; init_results; nexp = 0; emit_li(1, 32'h1234);
    emit(rv_CSR(CSRRW, 2, CSR_MTVEC, 1)); store_result(2); addexp(0);
    emit(rv_CSR(CSRRS, 3, CSR_MTVEC, 0)); store_result(3); addexp(32'h1234);
    emit(rv_CSR(CSRRWI, 4, CSR_MTVEC, 5'h15)); store_result(4); addexp(32'h1234);
    emit(rv_CSR(CSRRSI, 5, CSR_MTVEC, 5'h0A)); store_result(5); addexp(32'h15);
    emit(rv_CSR(CSRRCI, 6, CSR_MTVEC, 5'h03)); store_result(6); addexp(32'h1F);
    emit(rv_CSR(CSRRS, 7, CSR_MTVEC, 0)); store_result(7); addexp(32'h1C);
    emit(rv_CSR(CSRRSI, 8, CSR_MSTATUS, 5'd8)); store_result(8); addexp(0);
    emit(rv_CSR(CSRRS, 9, CSR_MSTATUS, 0)); store_result(9); addexp(8);
    emit(rv_CSR(CSRRCI, 10, CSR_MSTATUS, 5'd8)); store_result(10); addexp(8);
    emit(rv_CSR(CSRRS, 11, CSR_MSTATUS, 0)); store_result(11); addexp(0);
    emit_li(12, 32'hFFFFFFFF); emit(rv_CSR(CSRRW, 13, CSR_MTVEC, 12)); emit(rv_CSR(CSRRS, 14, CSR_MTVEC, 0)); store_result(14); addexp(32'h00FFFFFF);   // mtvec de ADDR_WIDTH bits
    prog_halt;
end endtask
task t_csr_ro; begin
    tb_init; init_results; nexp = 0; emit_li(1, 32'h555);
    emit(rv_CSR(CSRRW, 0, CSR_MEPC, 1)); emit(rv_CSR(CSRRS, 2, CSR_MEPC, 0)); store_result(2); addexp(0);
    emit(rv_CSR(CSRRW, 0, CSR_MCAUSE, 1)); emit(rv_CSR(CSRRS, 3, CSR_MCAUSE, 0)); store_result(3); addexp(0);
    emit(rv_CSR(CSRRS, 4, CSR_CYCLEH, 0)); store_result(4); addexp(0);
    prog_halt;
end endtask
// handler en 0x1000: guarda mepc, mcause (dentro del handler) y cuenta en x20; termina con `ret_w`
task build_irq; input [31:0] ret_w; input enable_mie; input integer hnops; integer j; begin
    tb_init; init_results; nexp = 0;
    org(32'h1000);
    emit(rv_I(ADDI, 20, 20, 1)); emit(rv_CSR(CSRRS, 21, CSR_MEPC, 0)); emit(rv_CSR(CSRRS, 22, CSR_MCAUSE, 0));
    for (j = 0; j < hnops; j = j + 1) emit(NOP);
    emit(ret_w);
    org(0); init_results;
    emit(rv_I(ADDI, 5, 0, 0)); emit(rv_I(ADDI, 20, 0, 0)); emit_li(1, 32'h1000); emit(rv_CSR(CSRRW, 0, CSR_MTVEC, 1));
    if (enable_mie) emit(rv_CSR(CSRRSI, 0, CSR_MSTATUS, 5'd8));
    for (j = 0; j < 20; j = j + 1) emit(rv_I(ADDI, 5, 5, 1));
    emit(rv_CSR(CSRRS, 23, CSR_MCAUSE, 0)); emit(rv_CSR(CSRRS, 24, CSR_MEPC, 0));
    store_result(5); store_result(20); store_result(21); store_result(22); store_result(23); store_result(24);
    prog_halt;
end endtask

task t_irq_mret; begin build_irq(MRET, 1, 0); end endtask
task t_irq_ecall; begin build_irq(ECALL, 1, 0); end endtask
task t_irq_ebreak; begin build_irq(EBREAK, 1, 0); end endtask
task t_irq_masked; begin build_irq(MRET, 0, 0); end endtask
task t_irq_pending_masked; begin      // la peticion queda recordada (sticky) y se atiende al habilitar MIE
    tb_init; init_results; nexp = 0;
    org(32'h1000); emit(rv_I(ADDI, 20, 20, 1)); emit(MRET);
    org(0); init_results; emit(rv_I(ADDI, 20, 0, 0)); emit_li(1, 32'h1000); emit(rv_CSR(CSRRW, 0, CSR_MTVEC, 1));
    for (i = 0; i < 10; i = i + 1) emit(NOP);
    emit(rv_R(ADD, 21, 20, 0)); store_result(21);                       // x21 = copia de x20 ANTES de habilitar (esperado 0)
    emit(rv_CSR(CSRRSI, 0, CSR_MSTATUS, 5'd8)); for (i = 0; i < 6; i = i + 1) emit(NOP);
    store_result(20); prog_halt;
end endtask
task t_irq_nonest; begin build_irq(MRET, 1, 12); end endtask
task t_ecall_no_irq; begin tb_init; emit(rv_I(ADDI, 5, 0, 1)); emit(ECALL); emit(rv_I(ADDI, 6, 0, 32'h7AD)); prog_halt; end endtask
task t_irq_reset_clears; begin build_irq(MRET, 1, 0); end endtask

task bld; begin
    case (tc)
        1: t_reset_fetch;
        2: t_lui_auipc;
        3: t_auipc_width;
        4: t_alu_reg;
        5: t_alu_imm;
        6: t_shifts;
        7: t_shift_rdrs;
        8: t_branches;
        9: t_loops;
        10: t_far;
        11: t_jal;
        12: t_jalr;
        13: t_loadstore;
        14: t_storelanes;
        15: t_x0;
        16: t_rdcycle;
        17: t_cpi;
        18: t_fib;
        19: t_rand0;
        20: t_rand1;
        21: t_csr_rw;
        22: t_csr_ro;
        23: t_irq_mret;
        24: t_irq_ecall;
        25: t_irq_ebreak;
        26: t_irq_masked;
        27: t_irq_pending_masked;
        28: t_irq_nonest;
        29: t_ecall_no_irq;
    endcase
end endtask

always @(posedge build) bld;
endmodule
