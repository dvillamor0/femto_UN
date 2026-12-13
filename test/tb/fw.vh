// SPDX-License-Identifier: Apache-2.0
// fw.vh -- rutinas de firmware (ensamblador rvasm.vh) para pruebas a nivel SoC (equivale a fw.py/soc.py).
// Convencion: x28 = UART_BASE, x29/x30 = temporales, x27 = caracter.
localparam FLASH_DATA = 32'h3000;
localparam MINI_BASE = 32'h20000, STACK_TOP = 32'h30080;   // miniram (128 B ventana, 16 palabras reales) y stackram (128 B)
task fw_crt0; integer r; begin for (r = 1; r < 32; r = r + 1) emit(rv_I(ADDI, r, 5'd0, 0)); emit_li(5'd2, RAM_TOP - 4); end endtask
task fw_uart_init; begin emit_li(5'd28, UART_BASE); end endtask
task fw_prologue; input full; begin if (full) fw_crt0; else emit_li(5'd2, 32'h1FFFC); fw_uart_init; end endtask
task fw_putc; input [4:0] ch;       // escribe el byte de `ch` por la UART (espera tx_busy=0, dato, tx_wr=1, tx_wr=0)
    integer wait_pc;
    begin
        wait_pc = pc;
        emit(rv_L(LW, 5'd29, 5'd28, 16));
        emit(rv_I(ANDI, 5'd29, 5'd29, 32'h200));
        emit(rv_B(BNE, 5'd29, 5'd0, wait_pc - pc));
        emit(rv_S(SW, ch, 5'd28, 8));
        emit(rv_I(ADDI, 5'd30, 5'd0, 8));
        emit(rv_S(SW, 5'd30, 5'd28, 16));
        emit(rv_S(SW, 5'd0, 5'd28, 16));
    end
endtask
task fw_char; input [7:0] c; begin emit(rv_I(ADDI, 5'd27, 5'd0, c)); fw_putc(5'd27); end endtask
task fw_puts; input [8*32-1:0] s; integer i, len;
    begin
        len = 0; for (i = 0; i < 32; i = i + 1) if (s[8*i +: 8] != 0) len = i + 1;
        for (i = 0; i < len; i = i + 1) fw_char(s[8*(len-1-i) +: 8]);
    end
endtask
task fw_wait_idle;
    integer wait_pc;
    begin
        wait_pc = pc;
        emit(rv_L(LW, 5'd29, 5'd28, 16)); emit(rv_I(ANDI, 5'd29, 5'd29, 32'h200)); emit(rv_B(BNE, 5'd29, 5'd0, wait_pc - pc));
    end
endtask
task fw_put_hex; input [4:0] src; input integer ndig;     // usa x25, x26, x27, x29, x30
    integer i, sh;
    begin
        for (i = 0; i < ndig; i = i + 1) begin
            sh = 4 * (ndig - 1 - i);
            if (sh != 0) begin emit(rv_SH(SRLI, 5'd26, src, sh)); emit(rv_I(ANDI, 5'd26, 5'd26, 15)); end
            else emit(rv_I(ANDI, 5'd26, src, 15));
            emit(rv_I(ADDI, 5'd26, 5'd26, 48));
            emit(rv_I(SLTI, 5'd25, 5'd26, 58));
            emit(rv_B(BNE, 5'd25, 5'd0, 8));
            emit(rv_I(ADDI, 5'd26, 5'd26, 7));
            fw_putc(5'd26);
        end
    end
endtask
task fw_banner; input [8*32-1:0] s; integer h; begin fw_prologue(1); fw_puts(s); fw_wait_idle; emit_halt(h); end endtask
task fw_echo; integer top; begin
    fw_prologue(1);
    top = pc;
    emit(rv_L(LW, 5'd5, 5'd28, 16)); emit(rv_I(ANDI, 5'd5, 5'd5, 32'h100)); emit(rv_B(BEQ, 5'd5, 5'd0, top - pc));
    emit(rv_L(LW, 5'd10, 5'd28, 8)); emit(rv_I(ADDI, 5'd6, 5'd0, 1)); emit(rv_S(SW, 5'd6, 5'd28, 16)); emit(rv_S(SW, 5'd0, 5'd28, 16));
    fw_putc(5'd10);
    emit(rv_JAL(5'd0, top - pc));
end endtask

// ---------------- autotest de ISA (un firmware que reporta por UART: "ISA " + 10 letras P/F) ----------------
function integer iop2alu; input integer k;
    begin case (k) ADDI: iop2alu = ADD; SLTI: iop2alu = SLT; SLTIU: iop2alu = SLTU; XORI: iop2alu = XOR; ORI: iop2alu = OR; default: iop2alu = AND; endcase end
endfunction
function [63:0] fw_br_pair; input integer op; input integer kk;
    begin
        case (op)
            BEQ:  fw_br_pair = (kk == 0) ? {32'd5, 32'd5} : {32'd5, 32'd6};
            BNE:  fw_br_pair = (kk == 0) ? {32'd5, 32'd6} : {32'd7, 32'd7};
            BLT:  fw_br_pair = (kk == 0) ? {32'hFFFFFFFF, 32'd1} : {32'd1, 32'hFFFFFFFF};
            BGE:  fw_br_pair = (kk == 0) ? {32'd1, 32'hFFFFFFFF} : {32'hFFFFFFFF, 32'd1};
            BLTU: fw_br_pair = (kk == 0) ? {32'd1, 32'hFFFFFFFF} : {32'hFFFFFFFF, 32'd1};
            default: fw_br_pair = (kk == 0) ? {32'hFFFFFFFF, 32'd1} : {32'd1, 32'hFFFFFFFF};
        endcase
    end
endfunction
task fw_chk; input [4:0] rd; input [31:0] expv; input integer g;     // si rd != exp marca el bit g de x31
    begin emit_li(4, expv); emit(rv_B(BEQ, rd, 4, 8)); emit(rv_I(ORI, 31, 31, 1 << g)); end
endtask
reg [7:0] isa_fd [0:11];
task fw_isa_selftest; integer op, kk, s, j, off, sz, au, au2; reg [31:0] av, bv, raw, wv; reg [63:0] pr; integer imm; begin
    new_prog; fw_crt0; fw_uart_init; emit(rv_I(ADDI, 31, 0, 0));
    {isa_fd[11],isa_fd[10],isa_fd[9],isa_fd[8],isa_fd[7],isa_fd[6],isa_fd[5],isa_fd[4],isa_fd[3],isa_fd[2],isa_fd[1],isa_fd[0]} =
        {8'h92,8'h34,8'h56,8'h78,8'hCA,8'hFE,8'h00,8'h80,8'h7F,8'hFF,8'h82,8'h01};
    for (j = 0; j < 12; j = j + 1) flash_put(FLASH_DATA + j, isa_fd[j]);
    // G0 ALU reg-reg
    for (kk = 0; kk < 3; kk = kk + 1) begin
        case (kk) 0: begin av = 32'h80000000; bv = 32'h1F; end 1: begin av = 32'hDEADBEEF; bv = 32'h12345678; end default: begin av = 32'hFFFFFFFF; bv = 1; end endcase
        for (op = 0; op < 10; op = op + 1) begin emit_li(1, av); emit_li(2, bv); emit(rv_R(op, 3, 1, 2)); fw_chk(3, ref_alu(op, av, bv), 0); end
    end
    // G1 ALU inmediato
    for (kk = 0; kk < 3; kk = kk + 1) begin
        case (kk) 0: begin av = 32'h7FFFFFFF; imm = 1; end 1: begin av = 32'h80000000; imm = -1; end default: begin av = 32'h12345678; imm = -2048; end endcase
        for (op = 0; op < 6; op = op + 1) begin emit_li(1, av); emit(rv_I(op, 3, 1, imm)); fw_chk(3, ref_alu(iop2alu(op), av, sext32(imm, 12)), 1); end
    end
    // G2 desplazamientos
    av = 32'h80000001;
    for (kk = 0; kk < 4; kk = kk + 1) begin
        s = (kk == 0) ? 0 : (kk == 1) ? 1 : (kk == 2) ? 15 : 31;
        for (op = 0; op < 3; op = op + 1) begin emit_li(1, av); emit(rv_SH(op, 3, 1, s)); fw_chk(3, ref_alu((op==0)?SLL:(op==1)?SRL:SRA, av, s), 2); end
        for (op = 0; op < 3; op = op + 1) begin emit_li(1, av); emit_li(2, 32'hABC0 | s); emit(rv_R((op==0)?SLL:(op==1)?SRL:SRA, 3, 1, 2)); fw_chk(3, ref_alu((op==0)?SLL:(op==1)?SRL:SRA, av, s), 2); end
    end
    // G3 branches
    for (op = 0; op < 6; op = op + 1) for (kk = 0; kk < 2; kk = kk + 1) begin
        pr = fw_br_pair(op, kk);
        emit_li(1, pr[63:32]); emit_li(2, pr[31:0]); emit(rv_I(ADDI, 3, 0, 1)); emit(rv_B(op, 1, 2, 8)); emit(rv_I(ADDI, 3, 0, 0));
        fw_chk(3, ref_br(op, pr[63:32], pr[31:0]), 3);
    end
    // G4 JAL / JALR
    j = pc; emit(rv_JAL(5, 8)); emit(rv_I(ORI, 31, 31, 1 << 4));
    emit(rv_AUIPC(6, 0)); emit(rv_I(ADDI, 6, 6, -4)); emit(rv_B(BEQ, 5, 6, 8)); emit(rv_I(ORI, 31, 31, 1 << 4));
    au = pc; emit(rv_AUIPC(7, 0)); emit(rv_JALR(8, 7, 13)); emit(rv_I(ORI, 31, 31, 1 << 4)); fw_chk(8, au + 8, 4);
    // G5 LUI / AUIPC
    emit(rv_LUI(1, 20'hABCDE)); fw_chk(1, 32'hABCDE000, 5);
    au2 = pc; emit(rv_AUIPC(1, 20'h00003)); fw_chk(1, (au2 + 32'h3000) & 32'h00FFFFFF, 5);
    // G6 loads desde flash
    emit_li(1, FLASH_DATA);
    for (op = 0; op < 5; op = op + 1) begin
        sz = (op == LB || op == LBU) ? 1 : (op == LH || op == LHU) ? 2 : 4;
        for (off = 0; off < 12; off = off + sz) begin
            emit(rv_L(op, 3, 1, off));
            raw = 0; for (j = 0; j < sz; j = j + 1) raw = raw | (isa_fd[off + j] << (8 * j));
            fw_chk(3, (op == LB || op == LH) ? sext32(raw, 8 * sz) : raw, 6);
        end
    end
    // G7 SW/LW: SPI RAM (RAM principal), miniram y pila (push/pop). Solo palabras: en la SPI RAM no hay SB/SH/LB/LH por diseño del SPI.
    for (s = 0; s < 2; s = s + 1) begin                      // s=0: SPI RAM (0x10000), s=1: miniram (0x20000)
        emit_li(1, (s == 0) ? 32'h10000 : MINI_BASE);
        for (kk = 0; kk < 4; kk = kk + 1) begin
            case (kk) 0: av = 32'h12345678; 1: av = 32'h7FFFFFFF; 2: av = 32'h80000001; default: av = 32'h55555555; endcase
            emit_li(2, av); emit(rv_S(SW, 2, 1, 4 * kk));
        end
        for (kk = 0; kk < 4; kk = kk + 1) begin
            case (kk) 0: av = 32'h12345678; 1: av = 32'h7FFFFFFF; 2: av = 32'h80000001; default: av = 32'h55555555; endcase
            emit(rv_L(LW, 3, 1, 4 * kk)); fw_chk(3, av, 7);
        end
    end
    // pila (stackram 0x30000, 128 B): push = ADDI sp,sp,-4 + SW ; pop = LW + ADDI sp,sp,4 (orden LIFO, sp se verifica en cada paso)
    emit_li(2, STACK_TOP);
    for (kk = 0; kk < 4; kk = kk + 1) begin
        case (kk) 0: av = 32'h12345678; 1: av = 32'h7FFFFFFF; 2: av = 32'h80000001; default: av = 32'hA5A5A5A5; endcase
        emit_li(6, av); emit(rv_I(ADDI, 2, 2, -4)); emit(rv_S(SW, 6, 2, 0));
    end
    fw_chk(2, STACK_TOP - 16, 7);
    for (kk = 3; kk >= 0; kk = kk - 1) begin
        case (kk) 0: av = 32'h12345678; 1: av = 32'h7FFFFFFF; 2: av = 32'h80000001; default: av = 32'hA5A5A5A5; endcase
        emit(rv_L(LW, 3, 2, 0)); fw_chk(3, av, 7); emit(rv_I(ADDI, 2, 2, 4));
    end
    fw_chk(2, STACK_TOP, 7);
    // G8 SB / SH en miniram: solo cambia el byte/halfword escrito (el resto de bits de rs2 se ignora)
    emit_li(1, MINI_BASE + 32'h10); emit_li(2, 32'h11223344); emit(rv_S(SW, 2, 1, 0)); wv = 32'h11223344;
    for (kk = 0; kk < 4; kk = kk + 1) begin
        case (kk) 0: raw = 32'hFFFFFFA1; 1: raw = 32'h123456B2; 2: raw = 32'h000000C3; default: raw = 32'h89ABCDD4; endcase
        emit_li(2, raw); emit(rv_S(SB, 2, 1, kk)); emit(rv_L(LW, 3, 1, 0));
        wv = (wv & ~(32'hFF << (8 * kk))) | ((raw & 32'hFF) << (8 * kk)); fw_chk(3, wv, 8);
    end
    emit_li(2, 32'h11223344); emit(rv_S(SW, 2, 1, 0)); wv = 32'h11223344;
    for (kk = 0; kk < 2; kk = kk + 1) begin
        raw = (kk == 0) ? 32'hDEAD8765 : 32'h0000FEDC;
        emit_li(2, raw); emit(rv_S(SH, 2, 1, 2 * kk)); emit(rv_L(LW, 3, 1, 0));
        wv = (wv & ~(32'hFFFF << (16 * kk))) | ((raw & 32'hFFFF) << (16 * kk)); fw_chk(3, wv, 8);
    end
    // G9 LB / LBU / LH / LHU en miniram (todos los carriles de byte y de halfword, con y sin extension de signo)
    emit_li(1, MINI_BASE + 32'h20); emit_li(2, 32'h80FF7F81); emit(rv_S(SW, 2, 1, 0)); wv = 32'h80FF7F81;
    for (kk = 0; kk < 4; kk = kk + 1) begin
        raw = (wv >> (8 * kk)) & 32'hFF;
        emit(rv_L(LBU, 3, 1, kk)); fw_chk(3, raw, 9);
        emit(rv_L(LB, 3, 1, kk));  fw_chk(3, sext32(raw, 8), 9);
    end
    for (kk = 0; kk < 2; kk = kk + 1) begin
        raw = (wv >> (16 * kk)) & 32'hFFFF;
        emit(rv_L(LHU, 3, 1, 2 * kk)); fw_chk(3, raw, 9);
        emit(rv_L(LH, 3, 1, 2 * kk));  fw_chk(3, sext32(raw, 16), 9);
    end
    // informe por UART
    fw_char("I"); fw_char("S"); fw_char("A"); fw_char(" ");
    for (kk = 0; kk < 10; kk = kk + 1) begin
        emit(rv_I(ANDI, 5, 31, 1 << kk)); emit(rv_I(ADDI, 27, 0, "P")); emit(rv_B(BEQ, 5, 0, 8)); emit(rv_I(ADDI, 27, 0, "F")); fw_putc(5'd27);
    end
    emit(rv_I(ADDI, 27, 0, 10)); fw_putc(5'd27); fw_wait_idle; end_prog;
end endtask
function [8*24-1:0] isa_group_name; input integer g;
    begin case (g) 0: isa_group_name = "ALU reg-reg"; 1: isa_group_name = "ALU inmediato"; 2: isa_group_name = "Desplazamientos"; 3: isa_group_name = "Branches";
        4: isa_group_name = "JAL/JALR"; 5: isa_group_name = "LUI/AUIPC"; 6: isa_group_name = "Loads (flash)"; 7: isa_group_name = "SW/LW (SPI/mini/pila)";
        8: isa_group_name = "SB/SH (miniram)"; default: isa_group_name = "LB/LH/LBU/LHU (miniram)"; endcase end
endfunction
