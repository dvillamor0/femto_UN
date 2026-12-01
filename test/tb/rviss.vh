// SPDX-License-Identifier: Apache-2.0
// rviss.vh -- simulador de referencia RV32I (ISS) en Verilog, con decodificacion independiente del
// ensamblador (equivale a la clase ISS de rvlib.py).  Se incluye DENTRO del modulo de prueba.
// El Quark trunca PC, AUIPC y direcciones de load/store a ADDR_WIDTH = 24 bits (ISS_AMASK).
localparam ISS_MEM = 32'h40000;
localparam [31:0] ISS_AMASK = 32'h00FFFFFF;
reg [7:0]  iss_mem [0:ISS_MEM-1];
reg [31:0] iss_x [0:31];
reg [31:0] iss_pc;
reg [31:0] iss_trace [0:65535];
integer    iss_nt;
integer    iss_err;

task iss_load_from_pmem;           // copia el programa (marca de agua pm_hi) y pone a cero el resto
    integer i;
    begin
        for (i = 0; i < ISS_MEM; i = i + 1) iss_mem[i] = (i < pm_hi) ? `PMEM[i] : 8'h00;
        for (i = 0; i < 32; i = i + 1) iss_x[i] = 0;
        iss_pc = 0; iss_nt = 0; iss_err = 0;
    end
endtask

function [31:0] iss_rd; input [31:0] a; input integer n; input sgn;
    reg [31:0] v; reg [31:0] aa;
    begin
        aa = a & ISS_AMASK;
        v = 0;
        if (aa + n <= ISS_MEM) begin
            v = iss_mem[aa];
            if (n >= 2) v = v | (iss_mem[aa+1] << 8);
            if (n == 4) v = v | (iss_mem[aa+2] << 16) | (iss_mem[aa+3] << 24);
        end
        iss_rd = (sgn && n < 4) ? sext32(v, 8*n) : v;
    end
endfunction
task iss_wr; input [31:0] a; input integer n; input [31:0] v;
    reg [31:0] aa;
    begin
        aa = a & ISS_AMASK;
        if (aa + n <= ISS_MEM) begin
            iss_mem[aa] = v[7:0];
            if (n >= 2) iss_mem[aa+1] = v[15:8];
            if (n == 4) begin iss_mem[aa+2] = v[23:16]; iss_mem[aa+3] = v[31:24]; end
        end
    end
endtask

task iss_step;
    reg [31:0] ins, a, b, iimm, simm, bimm, jimm, uimm, nxt, wr, addr, t;
    reg [6:0] op; reg [4:0] rd, rs1, rs2; reg [2:0] f3; reg [6:0] f7; reg haswr; integer aop, bop;
    begin
        iss_trace[iss_nt % 65536] = iss_pc; iss_nt = iss_nt + 1;
        ins = iss_rd(iss_pc, 4, 0);
        op = ins[6:0]; rd = ins[11:7]; f3 = ins[14:12]; rs1 = ins[19:15]; rs2 = ins[24:20]; f7 = ins[31:25];
        a = iss_x[rs1]; b = iss_x[rs2];
        iimm = sext32(ins >> 20, 12);
        simm = sext32(((ins >> 25) << 5) | ((ins >> 7) & 32'h1F), 12);
        bimm = sext32((ins[31] << 12) | (ins[7] << 11) | (ins[30:25] << 5) | (ins[11:8] << 1), 13);
        jimm = sext32((ins[31] << 20) | (ins[19:12] << 12) | (ins[20] << 11) | (ins[30:21] << 1), 21);
        uimm = ins & 32'hFFFFF000;
        nxt = (iss_pc + 4) & ISS_AMASK; wr = 0; haswr = 0;
        case (op)
            OP_LUI:   begin wr = uimm; haswr = 1; end
            OP_AUIPC: begin wr = (iss_pc + uimm) & ISS_AMASK; haswr = 1; end
            OP_JAL:   begin wr = nxt; haswr = 1; nxt = (iss_pc + jimm) & ISS_AMASK; end
            OP_JALR:  begin wr = nxt; haswr = 1; nxt = ((a + iimm) & ISS_AMASK) & ~32'd1; end
            OP_BRANCH: begin
                case (f3) 0: bop = BEQ; 1: bop = BNE; 4: bop = BLT; 5: bop = BGE; 6: bop = BLTU; default: bop = BGEU; endcase
                if (ref_br(bop, a, b)) nxt = (iss_pc + bimm) & ISS_AMASK;
            end
            OP_LOAD: begin
                addr = a + iimm; haswr = 1;
                case (f3)
                    0: wr = iss_rd(addr, 1, 1);  1: wr = iss_rd(addr, 2, 1);  2: wr = iss_rd(addr, 4, 0);
                    4: wr = iss_rd(addr, 1, 0);  default: wr = iss_rd(addr, 2, 0);
                endcase
            end
            OP_STORE: begin
                addr = a + simm;
                case (f3) 0: iss_wr(addr, 1, b); 1: iss_wr(addr, 2, b); default: iss_wr(addr, 4, b); endcase
            end
            OP_ALUI: begin
                haswr = 1;
                case (f3)
                    1: wr = ref_alu(SLL, a, {27'd0, rs2});
                    5: wr = (f7[5]) ? ref_alu(SRA, a, {27'd0, rs2}) : ref_alu(SRL, a, {27'd0, rs2});
                    0: wr = ref_alu(ADD, a, iimm);   2: wr = ref_alu(SLT, a, iimm);  3: wr = ref_alu(SLTU, a, iimm);
                    4: wr = ref_alu(XOR, a, iimm);   6: wr = ref_alu(OR, a, iimm);   default: wr = ref_alu(AND, a, iimm);
                endcase
            end
            OP_ALU: begin
                haswr = 1;
                case (f3)
                    0: aop = f7[5] ? SUB : ADD;  1: aop = SLL;  2: aop = SLT;  3: aop = SLTU;  4: aop = XOR;
                    5: aop = f7[5] ? SRA : SRL;  6: aop = OR;   default: aop = AND;
                endcase
                wr = ref_alu(aop, a, b);
            end
            OP_SYSTEM: begin end                // ECALL/EBREAK = NOP en el Quark (rd = x0)
            default: iss_err = iss_err + 1;
        endcase
        if (haswr && rd != 0) iss_x[rd] = wr;
        iss_pc = nxt;
    end
endtask

task iss_run; input [31:0] halt; input integer max_steps;
    integer k; reg done;
    begin
        done = 0;
        for (k = 0; k < max_steps && !done; k = k + 1) begin
            if (iss_pc == halt) begin iss_trace[iss_nt % 65536] = iss_pc; iss_nt = iss_nt + 1; done = 1; end
            else iss_step;
        end
        if (!done) begin iss_err = iss_err + 1; $display("  ISS: no llego al halt"); end
    end
endtask
