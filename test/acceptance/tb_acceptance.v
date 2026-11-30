// SPDX-License-Identifier: Apache-2.0
// PRUEBAS DE ACEPTACION (chip completo, criterios medibles desde el punto de vista del usuario).
// Cada prueba verifica un REQUISITO (REQ-xx) con un criterio cuantitativo.  Reloj de placa de referencia: 25 MHz (diseno);
// los criterios "a 24 MHz" se evaluan escalando los ciclos medidos (la UART cuenta ciclos, no tiempo).
//   REQ-01 Arranque | REQ-02 ISA | REQ-03 SPI RAM 32 bits | REQ-04 >=100 kIPS @24 MHz | REQ-05 UART TX 115200 +-3 %
//   REQ-06 UART RX 115200 +-3 % | REQ-07 robustez al encendido | REQ-08 memorias SPI estandar.   make acceptance
`timescale 1ns/1ps
`define LEVEL "acceptance"
`define WATCHDOG_NS 600000000
`include "soc_defs.vh"
module femto_TB;
`include "tb_common.vh"
`include "rvasm.vh"
`include "soc_tb.vh"
`include "fw.vh"
localparam real F_BOARD = 24000000.0;
integer i, used, seed_i; reg [31:0] vals [0:7]; reg [8*4-1:0] s4;

task banner_prog; input [8*8-1:0] text; begin new_prog; fw_prologue(1); fw_puts(text); fw_wait_idle; end_prog; end endtask

task t_req01; begin
    banner_prog("OK\n"); soc_boot(1, 1); wait_uart("OK\n", 50000, used);
    check(used >= 0, "sin banner en 50 000 ciclos");
    if (used >= 0) $display("  info: banner tras %0d ciclos = %0.2f ms @ 24 MHz", used, 1.0e3 * used / F_BOARD);
end endtask
task t_req02; integer g; begin
    fw_isa_selftest; soc_boot(1, 1); wait_uart_lines(1, 2500000, used);
    check(used >= 0, "autotest sin respuesta");
    if (used >= 0) for (g = 0; g < 10; g = g + 1) begin
        nchk = nchk + 1; if (umon.bytes[4 + g] !== "P") begin nfail = nfail + 1; $display("  FAIL: ISA fallan: %0s", isa_group_name(g)); end
    end
end endtask
task t_req03; integer cnt; begin
    vals[0] = 32'h80000001; vals[1] = 32'hFFFFFFFF; vals[2] = 32'hDEADBEEF; vals[3] = 32'h12345678;
    vals[4] = 32'h80000000; vals[5] = 32'h7FFFFFFF; vals[6] = 32'hAAAAAAAA; vals[7] = 32'h55555555;
    new_prog; fw_prologue(1); emit_li(10, 32'h10000); emit(rv_I(ADDI, 20, 0, 0));
    for (i = 0; i < 8; i = i + 1) begin emit_li(11, vals[i]); emit(rv_S(SW, 11, 10, 4 * i)); end
    for (i = 0; i < 8; i = i + 1) begin emit(rv_L(LW, 12, 10, 4 * i)); emit_li(13, vals[i]); emit(rv_B(BEQ, 12, 13, 8)); emit(rv_I(ADDI, 20, 20, 1)); end
    fw_char("M"); fw_char("E"); fw_char("M"); fw_char("="); fw_put_hex(5'd20, 2); fw_char(8'h0A); fw_wait_idle; end_prog;
    soc_boot(1, 1); wait_uart_lines(1, 3000000, used); check(used >= 0, "sin respuesta");
    if (used >= 0) begin cnt = uart_hex_after_eq(0); check_eq(cnt, 0, "palabras de 32 bits leidas incorrectamente de la SPI RAM (de 8)"); end
end endtask
task t_req04; integer d; real cpi, ips; begin
    new_prog; fw_prologue(1); emit(rv_RDCYCLE(5));
    for (i = 0; i < 100; i = i + 1) emit(rv_I(ADDI, 7, 7, 1));
    emit(rv_RDCYCLE(6)); emit(rv_R(SUB, 8, 6, 5));
    fw_char("C"); fw_char("Y"); fw_char("="); fw_put_hex(5'd8, 4); fw_char(8'h0A); fw_wait_idle; end_prog;
    soc_boot(1, 1); wait_uart_lines(1, 400000, used); check(used >= 0, "sin respuesta");
    if (used >= 0) begin
        d = uart_hex_after_eq(0); cpi = d / 101.0; ips = F_BOARD / cpi;
        $display("  info: %0.1f ciclos/instruccion -> %0.0f kIPS @ 24 MHz", cpi, ips / 1e3);
        check(cpi <= 240.0 && ips >= 100.0e3, "REQ-04: >= 100 kIPS");
    end
end endtask
// medicion del periodo de bit de TXD transmitiendo 0x55 (todas las transiciones)
task measure_cpb; input real fclk; output real err_pct; real cpb, sum; integer q; begin
    new_prog; fw_prologue(1); emit(rv_I(ADDI, 27, 0, 8'h55)); fw_putc(5'd27); fw_wait_idle; end_prog;
    soc_boot(1, 1); txe_n = 0; run_cycles(14000);
    check(txe_n >= 9, "flancos de TXD insuficientes");
    sum = 0; for (q = 0; q < 8 && q + 1 < txe_n; q = q + 1) sum = sum + (txe_t[q + 1] - txe_t[q]) / (2.0 * half_ns);
    cpb = sum / 8.0; err_pct = 100.0 * ((fclk / cpb) - 115200.0) / 115200.0;
    $display("  info: cpb=%0.1f  baud=%0.0f  error=%+0.2f %%", cpb, fclk / cpb, err_pct);
end endtask
task t_req05a; real e; begin measure_cpb(F_BOARD, e); check(e <= 3.0 && e >= -3.0, "REQ-05a: baud TX a 24 MHz fuera de +-3 %"); end endtask
task t_req05b; real e; begin measure_cpb(25000000.0, e); check(e <= 3.0 && e >= -3.0, "REQ-05b: baud TX a 25 MHz fuera de +-3 %"); end endtask

task t_echo_boot; begin new_prog; fw_echo; soc_boot(1, 1); run_cycles(3000); end endtask
task t_req06a; reg [8*4-1:0] s; begin
    t_echo_boot; s = "RV32";
    for (i = 0; i < 4; i = i + 1) begin pc_send_byte(s[8*(3-i) +: 8], F_BOARD / 115200.0, 1); run_cycles(12000); end
    check(uart_has("RV32") && umon.n == 4, "eco distinto de RV32"); if (!uart_has("RV32")) uart_dump;
end endtask
task t_req06b; begin
    t_echo_boot;
    pc_send_byte("A", F_BOARD / 115200.0, 1); pc_send_byte("B", F_BOARD / 115200.0, 1); run_cycles(20000);
    check(uart_has("AB") && umon.n == 2, "eco distinto de AB (tramas consecutivas)"); if (!uart_has("AB")) uart_dump;
end endtask
task t_req07; begin
    banner_prog("OK\n");
    for (seed_i = 0; seed_i < 3; seed_i = seed_i + 1) begin
        soc_boot(101 * (seed_i + 1), 1);
        wait_uart_lines(seed_i + 1, 60000, used);
        check(used >= 0, "sin banner con estado inicial aleatorio");
    end
    check(uart_count_char("O") == 3 && uart_count_char("K") == 3, "tres banners OK esperados");
end endtask
task t_req08; begin banner_prog("OK\n"); soc_boot(1, 1); wait_uart("OK\n", 60000, used); check(used >= 0, "sin banner con memorias SPI estandar"); end endtask

task dispatch; input integer n_;
    case (n_)
        `T(1,  "req01_boot_banner_within_budget",      t_req01)
        `T(2,  "req02_isa_selftest_all_groups_pass",   t_req02)
        `T(3,  "req03_spiram_32bit_data_integrity",    t_req03)
        `T(4,  "req04_cpu_throughput",                 t_req04)
        `T(5,  "req05a_uart_tx_baud_at_24mhz",         t_req05a)
        `T(6,  "req05b_uart_tx_baud_at_25mhz",         t_req05b)
        `T(7,  "req06a_uart_rx_from_pc_24mhz_spaced",  t_req06a)
        `T(8,  "req06b_uart_rx_back_to_back",          t_req06b)
        `T(9,  "req07_power_up_robustness",            t_req07)
        `T(10, "req08_commercial_spi_memories",        t_req08)
    endcase
endtask
initial tb_main(10);
endmodule
