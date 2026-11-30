// SPDX-License-Identifier: Apache-2.0
// PRUEBAS END-TO-END: el chip visto como lo veria un usuario (solo pines: TXD, LEDS, RXD, resetn y el bus SPI con sus
// memorias externas).  No se lee ningun registro interno.  Port de test_e2e.py.   make e2e
`timescale 1ns/1ps
`define LEVEL "e2e"
`define WATCHDOG_NS 400000000
`include "soc_defs.vh"
module femto_TB;
`include "tb_common.vh"
`include "rvasm.vh"
`include "soc_tb.vh"
`include "fw.vh"
integer i, j, used, n0, bit_i; reg [8*16-1:0] msg; reg [7:0] ch;
task reset_pulse; begin @(negedge clk); resetn = 1'b0; repeat (12) @(posedge clk); @(negedge clk); resetn = 1'b1; end endtask
function integer count_str; input [8*8-1:0] pat; integer q, l, c, m; begin
    l = 0; for (q = 0; q < 8; q = q + 1) if (pat[8*q +: 8] != 0) l = q + 1;
    c = 0; for (q = 0; q + l <= umon.n; q = q + 1) begin m = 1; for (m = 1; m == 1; m = 0) begin end
        begin : cmp reg ok; integer w; ok = 1; for (w = 0; w < l; w = w + 1) if (umon.bytes[q+w] !== pat[8*(l-1-w) +: 8]) ok = 0; if (ok) c = c + 1; end
    end
    count_str = c; end endfunction

task t_e01; begin
    new_prog; fw_prologue(1); fw_puts("Hello, RISC-V!\n"); fw_wait_idle; end_prog;
    soc_boot(1, 1); wait_uart("Hello, RISC-V!\n", 400000, used);
    check(used >= 0, "salida UART incompleta"); check_eq(umon.nerr, 0, "errores de trama");
end endtask
task t_e02; integer lp; begin
    new_prog; fw_prologue(1);
    emit(rv_I(ADDI, 5, 0, 0)); emit(rv_I(ADDI, 6, 0, 1)); emit(rv_I(ADDI, 7, 0, 10));
    lp = pc; emit(rv_R(ADD, 8, 5, 6)); emit(rv_I(ADDI, 5, 6, 0)); emit(rv_I(ADDI, 6, 8, 0)); emit(rv_I(ADDI, 7, 7, -1)); emit(rv_B(BNE, 7, 0, lp - pc));
    fw_char("F"); fw_char("I"); fw_char("B"); fw_char("="); fw_put_hex(5'd5, 2); fw_char(8'h0A); fw_wait_idle; end_prog;
    soc_boot(1, 1); wait_uart("FIB=37\n", 500000, used); check(used >= 0, "FIB=37 no aparecio"); if (used < 0) uart_dump;
end endtask
task t_e03; reg [8*3-1:0] s; begin
    new_prog; fw_echo; soc_boot(1, 1); run_cycles(3000);
    s = "Hi!";
    for (i = 0; i < 3; i = i + 1) begin pc_send_byte(s[8*(2-i) +: 8], UART_CPB, 1); run_cycles(12000); end
    check_eq(umon.n, 3, "bytes de eco");
    check(uart_has("Hi!"), "eco = Hi!"); if (!uart_has("Hi!")) uart_dump;
end endtask
task t_e04; integer l1, l2; begin
    new_prog; fw_prologue(1);
    for (i = 0; i < 3; i = i + 1) begin
        emit(rv_I(ADDI, 5, 0, 4)); emit(rv_S(SW, 5, 28, 16));
        emit(rv_I(ADDI, 6, 0, 8)); l1 = pc; emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, l1 - pc));
        emit(rv_S(SW, 0, 28, 16));
        emit(rv_I(ADDI, 6, 0, 8)); l2 = pc; emit(rv_I(ADDI, 6, 6, -1)); emit(rv_B(BNE, 6, 0, l2 - pc));
    end
    end_prog; soc_boot(1, 1); run_cycles(60000);
    check_eq(led_ups(0), 3, "pulsos de LED");
end endtask
task t_e05; begin
    new_prog; fw_prologue(1); fw_puts("BOOT\n"); fw_wait_idle; end_prog;
    soc_boot(1, 1); wait_uart("BOOT\n", 200000, used); check(used >= 0, "primer BOOT"); run_cycles(3000);
    n0 = count_str("BOOT"); reset_pulse; run_cycles(120000);
    check_eq(count_str("BOOT"), n0 + 1, "BOOT tras reset");
end endtask
task t_e06; integer g; reg [7:0] c; reg okall; begin
    fw_isa_selftest; soc_boot(1, 1); wait_uart_lines(1, 2500000, used);
    check(used >= 0, "autotest sin respuesta"); if (used < 0) uart_dump;
    if (used >= 0) begin
        uart_dump;
        check(umon.n == 15 && umon.bytes[0] == "I" && umon.bytes[1] == "S" && umon.bytes[2] == "A", "formato inesperado (ISA + 10 letras)");
        for (g = 0; g < 10; g = g + 1) begin
            c = umon.bytes[4 + g];
            if (c !== "P") begin nchk = nchk + 1; nfail = nfail + 1; $display("  FAIL: grupo de instrucciones con FALLO: %0s", isa_group_name(g)); end
            else nchk = nchk + 1;
        end
    end
end endtask
task dispatch; input integer n_;
    case (n_)
        `T(1, "e01_hello_world",                    t_e01)
        `T(2, "e02_compute_and_print_fibonacci",    t_e02)
        `T(3, "e03_uart_echo",                      t_e03)
        `T(4, "e04_led_blink",                      t_e04)
        `T(5, "e05_reset_restarts_program",         t_e05)
        `T(6, "e06_isa_selftest",                   t_e06)
    endcase
endtask
initial tb_main(6);
endmodule
