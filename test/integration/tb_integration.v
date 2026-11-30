// SPDX-License-Identifier: Apache-2.0
// PRUEBAS DE INTEGRACION (femto completo): interfaces CPU <-> decodificador <-> {SPI Flash, SPI RAM, UART}.
// Port a Verilog nativo de test_integration.py.  Ejecutar: make integration_soc   (un .fst por prueba)
`timescale 1ns/1ps
`define LEVEL "integration_soc"
`define WATCHDOG_NS 400000000
`include "soc_defs.vh"
module femto_TB;
`include "tb_common.vh"
`include "rvasm.vh"
`include "soc_tb.vh"
`include "fw.vh"

integer i, k, dt, w1, w2;
reg [31:0] vals [0:7];

task t_i01; begin
    new_prog; emit(rv_I(ADDI, 5, 0, 7)); end_prog;
    mon_en = 1; boot_run(20000);
    check_eq(ev_addr[0], 0, "primer acceso: direccion");
    check_eq(ev_cs[0], CS_FLASH, "primer acceso: cs");
    check_eq(smon.fl_cmd[0], 8'hEB, "comando de la flash");
    expect_reg(5, 7, "x5");
end endtask

task t_i00; begin
    org(0); flash_clear; emit(rv_I(ADDI, 5, 0, 11)); emit(rv_I(ADDI, 6, 0, 22)); end_prog;
    boot_run(60000);
    expect_reg(6, 22, "x6"); expect_reg(5, 11, "x5 (instruccion de la direccion 0 ejecutada)");
end endtask

task t_i02; reg [31:0] s5, x6; integer nw; begin
    new_prog; s5 = 1;
    emit(rv_I(ADDI, 5, 0, 1));
    for (i = 2; i <= 20; i = i + 1) begin emit(rv_I(ADDI, 5, 5, i)); s5 = s5 + i; end
    x6 = 0;
    for (i = 0; i < 20; i = i + 1) begin emit(rv_I(XORI, 6, (i ? 6 : 0), 32'h55 + i)); x6 = x6 ^ (32'h55 + i); end
    end_prog; nw = pc / 4;
    boot_run(60000);
    expect_reg(5, s5, "x5"); expect_reg(6, x6, "x6");
    check(smon.nf >= nw - 1, "faltan transacciones de flash");
    for (i = 0; i < nw - 1; i = i + 1) check_idx(i, smon.fl_addr[i], 4 * i, "direccion pedida a la flash");   // la ultima (halt) sigue en curso
end endtask

task t_i03; begin
    new_prog;
    emit_li(10, 32'h00001000); emit(rv_L(LW, 11, 10, 0));
    emit_li(10, 32'h00010000); emit(rv_L(LW, 11, 10, 0));
    emit_li(10, 32'h00400010); emit(rv_L(LW, 11, 10, 0));
    emit_li(10, 32'h00020000); emit(rv_L(LW, 11, 10, 0));
    emit_li(10, 32'h01400010); emit(rv_L(LW, 11, 10, 0));
    end_prog; mon_en = 1; boot_run(400000);
    check_eq(ev_cs_of(32'h1000), CS_FLASH, "0x1000 -> flash");
    check_eq(ev_cs_of(32'h10000), CS_RAM, "0x10000 -> SPI RAM");
    check_eq(ev_cs_of(32'h400010), CS_UART, "0x400010 (y alias 0x01400010) -> UART");
    check_eq(ev_cs_of(32'h20000), CS_FLASH, "0x20000 no mapeada -> flash");
end endtask

task t_i04; begin
    vals[0] = 32'h1; vals[1] = 32'h12345678; vals[2] = 32'h7FFFFFFF; vals[3] = 32'h55555555; vals[4] = 32'h2AAAAAAA;
    new_prog; emit_li(10, 32'h10000);
    for (i = 0; i < 5; i = i + 1) begin emit_li(11, vals[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
    for (i = 0; i < 5; i = i + 1) emit(rv_L(LW, 12 + i, 10, 4 * i));
    end_prog; boot_run(600000);
    for (i = 0; i < 5; i = i + 1) begin
        check_idx(i, ram_get_be(4 * i), vals[i], "RAM[4*i]");
        check_idx(i, reg_get(12 + i), vals[i], "lw de vuelta");
    end
end endtask

task t_i05; begin
    vals[0] = 32'h80000000; vals[1] = 32'hFFFFFFFF; vals[2] = 32'hDEADBEEF; vals[3] = 32'h80000001;
    new_prog; emit_li(10, 32'h10100);
    for (i = 0; i < 4; i = i + 1) begin emit_li(11, vals[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
    for (i = 0; i < 4; i = i + 1) emit(rv_L(LW, 12 + i, 10, 4 * i));
    end_prog; boot_run(600000);
    for (i = 0; i < 4; i = i + 1) check_idx(i, reg_get(12 + i), vals[i], "palabra de 32 bits (bit 31)");
end endtask

task t_i06; begin
    new_prog; emit_li(10, 32'h10200); emit_li(11, 32'h11223344); emit(rv_S(SW, 11, 10, 0));
    emit_li(12, 32'hAA); emit(rv_S(SB, 12, 10, 1));
    emit(rv_L(LW, 13, 10, 0)); emit(rv_L(LBU, 14, 10, 2)); emit(rv_L(LHU, 15, 10, 2));
    end_prog; boot_run(900000);
    expect_reg(13, 32'h1122AA44, "lw tras sb @+1 (DEF-S3: la SPI RAM escribe la palabra completa, ignora wmask)");
    expect_reg(14, 32'h22, "lbu @+2"); expect_reg(15, 32'h1122, "lhu @+2");
end endtask

task t_i07; begin
    new_prog; emit_li(10, 32'h10000); emit_li(11, 5); emit(rv_S(SW, 11, 10, 0));
    emit_li(12, UART_BASE); emit(rv_S(SW, 0, 12, 16));
    end_prog; mon_en = 1; boot_run(300000);
    w1 = -1; w2 = -1;
    for (i = 0; i < ev_n; i = i + 1) if (ev_w[i]) begin if (w1 < 0) w1 = i; else if (w2 < 0) w2 = i; end
    check(w1 >= 0 && w2 >= 0, "se esperaban >= 2 escrituras");
    if (w1 >= 0 && w2 >= 0) begin
        dt = ev_cyc[w2] - ev_cyc[w1];
        info("ciclos sw->RAM a sw->UART", dt);
        check(dt > 600, "la CPU no espero a wbusy de la SPI RAM");
        check_eq(ev_cs[w1], CS_RAM, "cs de la 1a escritura"); check_eq(ev_cs[w2], CS_UART, "cs de la 2a escritura");
    end
end endtask

task t_i08; begin
    new_prog; fw_prologue(0);
    emit(rv_I(ADDI, 5, 0, "Z")); emit(rv_S(SW, 5, 28, 8)); emit(rv_I(ADDI, 6, 0, 8)); emit(rv_S(SW, 6, 28, 16)); emit(rv_S(SW, 0, 28, 16));
    end_prog; boot_run(60000); run_cycles(3000);
    check_eq(umon.n, 1, "bytes recibidos"); check_eq(umon.bytes[0], "Z", "byte recibido");
end endtask

task t_i09; begin
    new_prog; fw_prologue(0);
    emit(rv_I(ADDI, 5, 0, 8'h55)); emit(rv_S(SW, 5, 28, 8)); emit(rv_I(ADDI, 6, 0, 8)); emit(rv_S(SW, 6, 28, 16)); emit(rv_S(SW, 0, 28, 16));
    emit(rv_L(LW, 7, 28, 16));
    k = pc; emit(rv_L(LW, 8, 28, 16)); emit(rv_B(BNE, 8, 0, k - pc));
    emit(rv_L(LW, 9, 28, 16));
    end_prog; boot_run(100000);
    check((reg_get(7) & 32'h200) != 0, "tx_busy no visto en el registro de estado");
    expect_reg(9, 0, "estado tras TX");
end endtask

task t_i10; begin
    new_prog; emit_li(10, 32'h10000); emit_li(11, 9); emit(rv_S(SW, 11, 10, 0)); emit(rv_L(LW, 12, 10, 0));
    end_prog; boot_run(600000);
    check_eq(smon.n_both_cs, 0, "ciclos con ambos CS_N bajos");
    check(smon.sck_cnt_flash > 0 && smon.sck_cnt_ram > 0, "sin actividad en ambos CS_N");
    check(smon.nr >= 2, "transacciones de RAM >= 2");
end endtask

task t_i11; begin
    new_prog; emit_li(10, 32'h2000); emit_li(11, 32'h1234); emit(rv_S(SW, 11, 10, 0)); emit(rv_I(ADDI, 5, 0, 77));
    end_prog; boot_run(200000);
    expect_reg(5, 77, "x5");
    k = 0; for (i = 0; i < smon.nf; i = i + 1) if (smon.fl_cmd[i] !== 8'hEB) k = k + 1;
    check_eq(k, 0, "comandos de flash distintos de 0xEB");
    check_eq(smon.nr, 0, "transacciones de RAM");
end endtask

task t_i12; begin
    new_prog; emit_li(10, 32'h00500000); emit(rv_L(LW, 5, 10, 0)); emit_li(10, 32'h00100000); emit(rv_L(LW, 6, 10, 0));
    end_prog;
    flash_put(32'h100000, 8'h11); flash_put(32'h100001, 8'hEE); flash_put(32'h100002, 8'hFF); flash_put(32'h100003, 8'hC0);
    boot_run(200000);
    expect_reg(5, 32'hC0FFEE11, "x5 (alias 0x500000)"); expect_reg(6, 32'hC0FFEE11, "x6 (0x100000)");
end endtask

task dispatch; input integer n;
    case (n)
        `T(1,  "i01_first_fetch_from_flash_at_reset",    t_i01)
        `T(2,  "i00_first_instruction_is_executed",      t_i00)
        `T(3,  "i02_instruction_stream_integrity",       t_i02)
        `T(4,  "i03_address_decoder_map",                t_i03)
        `T(5,  "i04_cpu_spiram_word_roundtrip",          t_i04)
        `T(6,  "i05_cpu_spiram_full_32bit_words",        t_i05)
        `T(7,  "i06_cpu_spiram_byte_halfword_access",    t_i06)
        `T(8,  "i07_busy_handshake_stalls_cpu",          t_i07)
        `T(9,  "i08_uart_write_path",                    t_i08)
        `T(10, "i09_uart_status_read_path",              t_i09)
        `T(11, "i10_no_crosstalk_flash_ram",             t_i10)
        `T(12, "i11_store_to_flash_space_is_ignored",    t_i11)
        `T(13, "i12_unmapped_addresses_alias_to_flash",  t_i12)
    endcase
endtask
initial tb_main(13);
endmodule
