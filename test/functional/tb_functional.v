// SPDX-License-Identifier: Apache-2.0
// PRUEBAS FUNCIONALES (femto completo): cada prueba ejecuta un programa RV32I desde la SPI Flash y comprueba una
// FUNCION del sistema contra una referencia independiente (ref_alu / ref_br / literales).  Port de test_functional.py.
//   make functional
`timescale 1ns/1ps
`define LEVEL "functional"
`define WATCHDOG_NS 400000000
`include "soc_defs.vh"
module femto_TB;
`include "tb_common.vh"
`include "rvasm.vh"
`include "soc_tb.vh"
`include "fw.vh"

integer i, k, r, s, n;
reg [31:0] a, b, v;
reg [7:0] dbytes [0:11];

task t_f01; integer pair; begin
    for (pair = 0; pair < 3; pair = pair + 1) begin
        case (pair) 0: begin a = 32'h80000000; b = 32'h1F; end 1: begin a = 32'hDEADBEEF; b = 32'h12345678; end default: begin a = 32'hFFFFFFFF; b = 1; end endcase
        new_prog; emit_li(1, a); emit_li(2, b);
        for (k = 0; k < 10; k = k + 1) emit(rv_R(k, 10 + k, 1, 2));
        end_prog; boot_run(600000);
        for (k = 0; k < 10; k = k + 1) check_idx(k, reg_get(10 + k), ref_alu(k, a, b), "ALU reg-reg");
    end
end endtask

task t_f02; integer pair; integer imm; begin
    for (pair = 0; pair < 4; pair = pair + 1) begin
        case (pair) 0: begin a = 32'h7FFFFFFF; imm = 1; end 1: begin a = 32'h80000000; imm = -1; end 2: begin a = 32'h12345678; imm = -2048; end default: begin a = 32'hFFFF; imm = 2047; end endcase
        new_prog; emit_li(1, a);
        for (k = 0; k < 6; k = k + 1) emit(rv_I(k, 10 + k, 1, imm));
        end_prog; boot_run(600000);
        for (k = 0; k < 6; k = k + 1) check_idx(k, reg_get(10 + k), ref_alu((k==0)?ADD:(k==1)?SLT:(k==2)?SLTU:(k==3)?XOR:(k==4)?OR:AND, a, sext32(imm, 12)), "ALU imm");
    end
end endtask

task t_f03; integer sh_list [0:4]; begin
    sh_list[0] = 0; sh_list[1] = 1; sh_list[2] = 5; sh_list[3] = 16; sh_list[4] = 31;
    a = 32'h80000001; new_prog; emit_li(1, a); r = 5; n = 0;
    for (i = 0; i < 5; i = i + 1) begin
        s = sh_list[i]; emit_li(2, (32'hABC << 5) | s);
        for (k = 0; k < 3; k = k + 1) begin emit(rv_R((k==0)?SLL:(k==1)?SRL:SRA, r, 1, 2)); rl_exp[n] = ref_alu((k==0)?SLL:(k==1)?SRL:SRA, a, s); rl_reg[n] = r; n = n + 1; r = r + 1; end
        for (k = 0; k < 3; k = k + 1) if (r <= 27) begin emit(rv_SH(k, r, 1, s)); rl_exp[n] = ref_alu((k==0)?SLL:(k==1)?SRL:SRA, a, s); rl_reg[n] = r; n = n + 1; r = r + 1; end
    end
    end_prog; boot_run(600000);
    for (i = 0; i < n; i = i + 1) check_idx(rl_reg[i], reg_get(rl_reg[i]), rl_exp[i], "desplazamiento");
end endtask
reg [31:0] rl_exp [0:63]; integer rl_reg [0:63];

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
        rl_exp[r] = ref_br(op, pr[63:32], pr[31:0]); r = r + 1;
    end
    end_prog; boot_run(600000);
    for (i = 10; i < r; i = i + 1) check_idx(i, reg_get(i), rl_exp[i], "branch (1=tomado)");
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
    end_prog; boot_run(600000);
    expect_reg(1, ret1, "x1 enlace"); expect_reg(20, 5, "x20"); expect_reg(21, 5, "x21"); expect_reg(4, 55, "x4 bucle");
    expect_reg(8, tgt + 8, "x8 enlace JALR"); expect_reg(10, 32'h2A, "x10 destino JALR");
    check(reg_get(9) !== 32'h7AD, "JALR a destino impar ejecuto la instruccion saltada");
end endtask

task t_f06; integer pa, pb; begin
    new_prog; emit(rv_LUI(1, 20'h12345)); emit(rv_LUI(2, 20'hFFFFF)); emit(rv_LUI(3, 20'h80000));
    pa = pc; emit(rv_AUIPC(4, 20'h00001)); pb = pc; emit(rv_AUIPC(5, 20'h000FF)); end_prog; boot_run(600000);
    expect_reg(1, 32'h12345000, "lui"); expect_reg(2, 32'hFFFFF000, "lui"); expect_reg(3, 32'h80000000, "lui");
    expect_reg(4, pa + 32'h1000, "auipc"); expect_reg(5, (pb + 32'hFF000) & 32'h00FFFFFF, "auipc (24 bits)");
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
            rl_exp[r] = (op == LB || op == LH) ? sext32(raw, 8 * sz) : raw; r = r + 1;
        end
    end
    end_prog; boot_run(600000);
    for (i = 10; i < r; i = i + 1) check_idx(i, reg_get(i), rl_exp[i], "load desde flash");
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
    end_prog; boot_run(3000000);
    expect_reg(10, 720, "fact(6)");
end endtask

task t_f09; begin
    rl_exp[0] = 32'h00000000; rl_exp[1] = 32'h7FFFFFFF; rl_exp[2] = 32'h2468ACE0; rl_exp[3] = 32'h13579BDF; rl_exp[4] = 32'h40000001; rl_exp[5] = 32'h00000002;
    rl_exp[6] = 32'h80000000; rl_exp[7] = 32'hFFFFFFFF;
    new_prog; emit_li(10, 32'h10400);
    for (i = 0; i < 8; i = i + 1) begin emit_li(11, rl_exp[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
    for (i = 0; i < 8; i = i + 1) emit(rv_L(LW, 12 + i, 10, 4 * i));
    end_prog; boot_run(3000000);
    for (i = 0; i < 8; i = i + 1) check_idx(i, reg_get(12 + i), rl_exp[i], "sw/lw en SPI RAM (32 bits)");
end endtask

task t_f10; begin
    new_prog; emit_li(10, 32'h10800); emit_li(11, 32'h01020304); emit(rv_S(SW, 11, 10, 0)); emit_li(12, 32'h7F); emit(rv_S(SB, 12, 10, 3));
    emit(rv_L(LBU, 13, 10, 3)); emit(rv_L(LBU, 14, 10, 0)); emit_li(15, 32'h1234); emit(rv_S(SH, 15, 10, 4)); emit(rv_L(LHU, 16, 10, 4));
    end_prog; boot_run(3000000);
    expect_reg(13, 32'h7F, "lbu@3"); expect_reg(14, 32'h04, "lbu@0"); expect_reg(16, 32'h1234, "lhu@4 (DEF-S3: la SPI RAM ignora wmask)");
end endtask

task t_f11; begin
    new_prog; fw_prologue(0); fw_char("A"); end_prog; boot_run(100000); run_cycles(4000);
    check(uart_has("A") && umon.n == 1, "UART debia recibir exactamente 'A'"); check_eq(umon.nerr, 0, "errores de trama UART");
end endtask

task t_f12; integer wait_pc; begin
    new_prog; fw_prologue(0);
    wait_pc = pc; emit(rv_L(LW, 5, 28, 16)); emit(rv_I(ANDI, 5, 5, 32'h100)); emit(rv_B(BEQ, 5, 0, wait_pc - pc));
    emit(rv_L(LW, 10, 28, 8)); emit(rv_I(ADDI, 6, 0, 1)); emit(rv_S(SW, 6, 28, 16)); emit(rv_S(SW, 0, 28, 16));
    end_prog; soc_boot(1, 1); run_cycles(3000);
    pc_send_byte(8'hC5, UART_CPB, 1);
    run_to_halt(halt_a, 400000);
    expect_reg(10, 32'hC5, "x10 (byte recibido)");
end endtask

task t_f13; begin
    new_prog; fw_prologue(0);
    emit(rv_I(ADDI, 5, 0, 4)); emit(rv_S(SW, 5, 28, 16)); emit(rv_S(SW, 0, 28, 16)); emit(rv_S(SW, 5, 28, 16)); emit(rv_S(SW, 0, 28, 16));
    end_prog; boot_run(100000); run_cycles(50);
    check(led_ups(0) >= 2, "LEDS debia subir al menos 2 veces");
    check(LEDS === 1'b0, "LEDS debia terminar en 0");
end endtask

task t_f14; integer d; real per; begin
    new_prog; emit(rv_RDCYCLE(5));
    for (i = 0; i < 10; i = i + 1) emit(rv_I(ADDI, 7, 7, 1));
    emit(rv_RDCYCLE(6)); end_prog; boot_run(200000);
    d = reg_get(6) - reg_get(5); per = d / 11.0;
    info("delta cycles (11 instr)", d); $display("  info: %0.1f ciclos/instruccion", per);
    check(per >= FETCH_CYCLES_MIN && per <= FETCH_CYCLES_MAX, "ciclos/instruccion fuera del rango esperado");
end endtask

task t_f15; reg [31:0] x0v, x1v; begin
    new_prog; emit(rv_R(ADD, 20, 9, 0)); end_prog;
    soc_boot(11, 1); run_to_halt(halt_a, 60000); x0v = reg_get(20);
    soc_boot(12, 1); run_to_halt(halt_a, 60000); x1v = reg_get(20);
    check(x0v !== x1v, "registros iguales en 2 arranques: no se modela el estado indeterminado");
end endtask

task dispatch; input integer n_;
    case (n_)
        `T(1,  "f01_alu_register_ops",             t_f01)
        `T(2,  "f02_alu_immediate_ops",            t_f02)
        `T(3,  "f03_shifts_all_forms",             t_f03)
        `T(4,  "f04_branches_taken_and_not_taken", t_f04)
        `T(5,  "f05_jal_jalr_call_return",         t_f05)
        `T(6,  "f06_lui_auipc",                    t_f06)
        `T(7,  "f07_loads_from_flash_all_widths",  t_f07)
        `T(8,  "f08_stack_recursion_in_spiram",    t_f08)
        `T(9,  "f09_ram_word_store_load_32bit",    t_f09)
        `T(10, "f10_ram_subword_store_load",       t_f10)
        `T(11, "f11_uart_transmit_char",           t_f11)
        `T(12, "f12_uart_receive_byte",            t_f12)
        `T(13, "f13_led_control",                  t_f13)
        `T(14, "f14_rdcycle_monotonic_and_latency", t_f14)
        `T(15, "f15_power_up_state_is_not_zero",   t_f15)
    endcase
endtask
initial tb_main(15);
endmodule
