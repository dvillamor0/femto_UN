// SPDX-License-Identifier: Apache-2.0
// rvasm.vh -- mini-ensamblador RV32I en Verilog (se incluye DENTRO del modulo de prueba).
// Requiere `define PMEM <arreglo de bytes>  (flash0.memory en el SoC, mem en el Quark).
// Codificaciones segun el manual RISC-V (RV32I) -- equivalentes a las del antiguo rvlib.py.
localparam [6:0] OP_LOAD = 7'h03, OP_ALUI = 7'h13, OP_AUIPC = 7'h17, OP_STORE = 7'h23, OP_ALU = 7'h33,
                 OP_LUI = 7'h37, OP_BRANCH = 7'h63, OP_JALR = 7'h67, OP_JAL = 7'h6F, OP_SYSTEM = 7'h73;
// indices de operacion (mismo orden que en rvlib.py)
localparam ADD = 0, SUB = 1, SLL = 2, SLT = 3, SLTU = 4, XOR = 5, SRL = 6, SRA = 7, OR = 8, AND = 9;
localparam ADDI = 0, SLTI = 1, SLTIU = 2, XORI = 3, ORI = 4, ANDI = 5;
localparam SLLI = 0, SRLI = 1, SRAI = 2;
localparam LB = 0, LH = 1, LW = 2, LBU = 3, LHU = 4;
localparam SB = 0, SH = 1, SW = 2;
localparam BEQ = 0, BNE = 1, BLT = 2, BGE = 3, BLTU = 4, BGEU = 5;
localparam [31:0] ECALL = 32'h00000073, EBREAK = 32'h00100073, NOP = 32'h00000013;

function [31:0] rv_R; input integer op; input [4:0] rd, rs1, rs2;
    reg [6:0] f7; reg [2:0] f3;
    begin
        case (op)
            ADD: begin f7 = 7'h00; f3 = 0; end  SUB: begin f7 = 7'h20; f3 = 0; end
            SLL: begin f7 = 7'h00; f3 = 1; end  SLT: begin f7 = 7'h00; f3 = 2; end
            SLTU: begin f7 = 7'h00; f3 = 3; end XOR: begin f7 = 7'h00; f3 = 4; end
            SRL: begin f7 = 7'h00; f3 = 5; end  SRA: begin f7 = 7'h20; f3 = 5; end
            OR: begin f7 = 7'h00; f3 = 6; end   default: begin f7 = 7'h00; f3 = 7; end
        endcase
        rv_R = {f7, rs2, rs1, f3, rd, OP_ALU};
    end
endfunction

function [31:0] rv_I; input integer op; input [4:0] rd, rs1; input integer imm;
    reg [2:0] f3; reg [11:0] i12;
    begin
        case (op) ADDI: f3 = 0; SLTI: f3 = 2; SLTIU: f3 = 3; XORI: f3 = 4; ORI: f3 = 6; default: f3 = 7; endcase
        i12 = imm[11:0];
        rv_I = {i12, rs1, f3, rd, OP_ALUI};
    end
endfunction

function [31:0] rv_SH; input integer op; input [4:0] rd, rs1; input integer shamt;
    begin
        case (op)
            SLLI: rv_SH = {7'h00, shamt[4:0], rs1, 3'd1, rd, OP_ALUI};
            SRLI: rv_SH = {7'h00, shamt[4:0], rs1, 3'd5, rd, OP_ALUI};
            default: rv_SH = {7'h20, shamt[4:0], rs1, 3'd5, rd, OP_ALUI};
        endcase
    end
endfunction

function [31:0] rv_L; input integer op; input [4:0] rd, rs1; input integer imm;
    reg [2:0] f3;
    begin
        case (op) LB: f3 = 0; LH: f3 = 1; LW: f3 = 2; LBU: f3 = 4; default: f3 = 5; endcase
        rv_L = {imm[11:0], rs1, f3, rd, OP_LOAD};
    end
endfunction

function [31:0] rv_S; input integer op; input [4:0] rs2, rs1; input integer imm;
    reg [2:0] f3; reg [11:0] i12;
    begin
        case (op) SB: f3 = 0; SH: f3 = 1; default: f3 = 2; endcase
        i12 = imm[11:0];
        rv_S = {i12[11:5], rs2, rs1, f3, i12[4:0], OP_STORE};
    end
endfunction

function [31:0] rv_B; input integer op; input [4:0] rs1, rs2; input integer off;
    reg [2:0] f3; reg [12:0] o;
    begin
        case (op) BEQ: f3 = 0; BNE: f3 = 1; BLT: f3 = 4; BGE: f3 = 5; BLTU: f3 = 6; default: f3 = 7; endcase
        o = off[12:0];
        rv_B = {o[12], o[10:5], rs2, rs1, f3, o[4:1], o[11], OP_BRANCH};
    end
endfunction

function [31:0] rv_LUI;   input [4:0] rd; input [19:0] imm; rv_LUI   = {imm, rd, OP_LUI};   endfunction
function [31:0] rv_AUIPC; input [4:0] rd; input [19:0] imm; rv_AUIPC = {imm, rd, OP_AUIPC}; endfunction
function [31:0] rv_JAL;   input [4:0] rd; input integer off;
    reg [20:0] o;
    begin o = off[20:0]; rv_JAL = {o[20], o[10:1], o[11], o[19:12], rd, OP_JAL}; end
endfunction
function [31:0] rv_JALR;  input [4:0] rd, rs1; input integer imm;
    begin rv_JALR = {imm[11:0], rs1, 3'd0, rd, OP_JALR}; end
endfunction
function [31:0] rv_RDCYCLE; input [4:0] rd; rv_RDCYCLE = {12'hC00, 5'd0, 3'd2, rd, OP_SYSTEM}; endfunction
// CSR (Quark con interrupciones): f3 = 1 CSRRW, 2 CSRRS, 3 CSRRC, 5 CSRRWI, 6 CSRRSI, 7 CSRRCI
localparam CSR_MSTATUS = 12'h300, CSR_MTVEC = 12'h305, CSR_MEPC = 12'h341, CSR_MCAUSE = 12'h342, CSR_CYCLE = 12'hC00, CSR_CYCLEH = 12'hC80;
localparam CSRRW = 1, CSRRS = 2, CSRRC = 3, CSRRWI = 5, CSRRSI = 6, CSRRCI = 7;
function [31:0] rv_CSR; input integer f3; input [4:0] rd; input [11:0] csr; input [4:0] rs1_or_uimm;
    begin rv_CSR = {csr, rs1_or_uimm, f3[2:0], rd, OP_SYSTEM}; end
endfunction
localparam [31:0] MRET = 32'h30200073;

// ---- referencia independiente de la ALU / saltos (equivale a rvlib.alu / br_taken) ----
function [31:0] ref_alu; input integer op; input [31:0] a, b;   // op: ADD..AND
    begin
        case (op)
            ADD:  ref_alu = a + b;
            SUB:  ref_alu = a - b;
            SLL:  ref_alu = a << b[4:0];
            SLT:  ref_alu = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0;
            SLTU: ref_alu = (a < b) ? 32'd1 : 32'd0;
            XOR:  ref_alu = a ^ b;
            SRL:  ref_alu = a >> b[4:0];
            SRA:  ref_alu = $signed(a) >>> b[4:0];
            OR:   ref_alu = a | b;
            default: ref_alu = a & b;
        endcase
    end
endfunction
function ref_br; input integer op; input [31:0] a, b;
    begin
        case (op)
            BEQ: ref_br = (a == b);  BNE: ref_br = (a != b);
            BLT: ref_br = ($signed(a) < $signed(b));  BGE: ref_br = ($signed(a) >= $signed(b));
            BLTU: ref_br = (a < b);  default: ref_br = (a >= b);
        endcase
    end
endfunction
function [31:0] sext32; input [31:0] x; input integer bits;
    begin sext32 = (x[bits-1]) ? (x | (32'hFFFFFFFF << bits)) : (x & ~(32'hFFFFFFFF << bits)); end
endfunction

// ---- emision de programas en `PMEM ----
integer pc = 0, pm_hi = 0;       // pc = direccion de la proxima palabra; pm_hi = marca de agua (bytes escritos)
task org; input integer a; begin pc = a; end endtask
task pm_wr32; input integer a; input [31:0] w;
    begin
        `PMEM[a] = w[7:0]; `PMEM[a+1] = w[15:8]; `PMEM[a+2] = w[23:16]; `PMEM[a+3] = w[31:24];
        if (a + 4 > pm_hi) pm_hi = a + 4;
    end
endtask
function [31:0] pm_rd32; input integer a;
    begin pm_rd32 = {`PMEM[a+3], `PMEM[a+2], `PMEM[a+1], `PMEM[a]}; end
endfunction
task emit; input [31:0] w; begin pm_wr32(pc, w); pc = pc + 4; end endtask
task patch; input integer a; input [31:0] w; begin pm_wr32(a, w); end endtask
task emit_li; input [4:0] rd; input [31:0] val;          // LUI+ADDI como el li de rvlib
    reg [31:0] lo, hi;
    begin
        lo = sext32(val & 32'hFFF, 12);
        hi = ((val - lo) >> 12) & 32'hFFFFF;
        if (hi == 0)       emit(rv_I(ADDI, rd, 5'd0, lo));
        else if (lo == 0)  emit(rv_LUI(rd, hi[19:0]));
        else begin emit(rv_LUI(rd, hi[19:0])); emit(rv_I(ADDI, rd, rd, lo)); end
    end
endtask
function integer li_words; input [31:0] val;               // cuantas palabras ocupa emit_li
    reg [31:0] lo, hi;
    begin
        lo = sext32(val & 32'hFFF, 12); hi = ((val - lo) >> 12) & 32'hFFFFF;
        li_words = (hi == 0 || lo == 0) ? 1 : 2;
    end
endfunction
task emit_halt; output integer a; begin a = pc; emit(rv_JAL(5'd0, 0)); end endtask

// ---- buffer de resultados (pruebas del Quark: x31 apunta a RES_BASE) ----
localparam [31:0] RES_BASE = 32'h20000, DATA_BASE = 32'h20000;
integer n_res = 0;
task init_results; begin emit_li(5'd31, RES_BASE); n_res = 0; end endtask
task store_result; input [4:0] rs;
    begin
        emit(rv_S(SW, rs, 5'd31, (n_res % 256) * 4));
        n_res = n_res + 1;
        if (n_res % 256 == 0) emit(rv_I(ADDI, 5'd31, 5'd31, 1024));
    end
endtask
