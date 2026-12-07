// SPDX-License-Identifier: Apache-2.0
// PRUEBAS UNITARIAS del banco de registros con latches (src/femto_regfile_latch.v).
// Datos, grupos de direcciones 0-15 / 16-31, independencia entre registros y el protocolo de latencia del nucleo:
//   ciclo N: rd_en=1, rd_addr1=A, rd_addr2=B (el banco muestrea en el flanco que cierra N); ciclo N+1: se capturan rd_data1/2.
// Port de test_unit_regfile.py.   make unit_regfile
`timescale 1ns/1ps
`define LEVEL "unit_regfile"
`define WATCHDOG_NS 50000000
`define DUMP_SCOPE $dumpvars(0, femto_TB);
module femto_TB;
`include "tb_common.vh"
reg clk = 0; always #20 clk = ~clk;
reg rd_en = 0, wr_en = 0; reg [4:0] rd_addr1 = 0, rd_addr2 = 0, wr_addr = 0; reg [31:0] wr_data = 0;
wire [31:0] rd_data1, rd_data2;
femto_regfile_latch uut (.clk(clk), .rd_en(rd_en), .rd_addr1(rd_addr1), .rd_data1(rd_data1), .rd_addr2(rd_addr2), .rd_data2(rd_data2),
                        .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data));
reg [31:0] da, db; reg [31:0] ref_v [0:31]; integer a;

task rf_write; input [4:0] ad; input [31:0] d; begin
    @(negedge clk); rd_en = 0; wr_en = 1; wr_addr = ad; wr_data = d;
    @(negedge clk); wr_en = 0;
end endtask
task rf_read2; input [4:0] x, y; begin           // x -> rd_data1 (rs1), y -> rd_data2 (rs2)
    @(negedge clk); wr_en = 0; rd_en = 1; rd_addr1 = x; rd_addr2 = y;
    @(negedge clk); rd_en = 0;
    @(posedge clk); da = rd_data1; db = rd_data2;          // captura (READ_REGS)
end endtask

task t_same; begin rf_write(1, 32'h12345678); rf_read2(1, 1); check_eq(da, 32'h12345678, "rd_data1"); check_eq(db, 32'h12345678, "rd_data2"); end endtask
task t_indep; begin
    rf_write(1, 32'hAAAA5555); rf_write(2, 32'h0F0F0F0F);
    rf_read2(1, 2); check_eq(da, 32'hAAAA5555, "x1"); check_eq(db, 32'h0F0F0F0F, "x2");
    rf_read2(2, 1); check_eq(da, 32'h0F0F0F0F, "x2 (orden inverso)"); check_eq(db, 32'hAAAA5555, "x1 (orden inverso)");
end endtask
task t_groups; begin
    rf_write(15, 32'h0000000F); rf_write(16, 32'h00000010); rf_write(31, 32'hDEADBEEF);
    rf_read2(15, 16); check_eq(da, 32'h0F, "x15"); check_eq(db, 32'h10, "x16");
    rf_read2(31, 15); check_eq(da, 32'hDEADBEEF, "x31"); check_eq(db, 32'h0F, "x15");
end endtask
task t_sweep; begin
    rng_seed(7);
    for (a = 1; a < 32; a = a + 1) begin ref_v[a] = rng_next(0); rf_write(a, ref_v[a]); end
    for (a = 1; a < 31; a = a + 1) begin rf_read2(a, a + 1); check_idx(a, da, ref_v[a], "x[a]"); check_idx(a + 1, db, ref_v[a + 1], "x[a+1]"); end
end endtask
task t_overwrite; begin rf_write(5, 32'h11111111); rf_write(5, 32'h22222222); rf_read2(5, 5); check_eq(da, 32'h22222222, "x5"); end endtask
task t_valid_window; begin
    rf_write(3, 32'hCAFEF00D); rf_read2(3, 3);
    #3;
    check(rd_data1 === 32'hCAFEF00D && rd_data2 === 32'hCAFEF00D, "los operandos deben seguir validos en el ciclo de captura");
end endtask
task t_x0; begin
    rf_write(1, 32'h11111111); rf_write(0, 32'hFFFFFFFF);
    rf_read2(0, 1); check_eq(da, 32'h0, "x0"); check_eq(db, 32'h11111111, "x1");
end endtask

task dispatch; input integer n;
    case (n)
        `T(1, "write_read_same_register",         t_same)
        `T(2, "independent_registers",            t_indep)
        `T(3, "both_groups_and_last_register",    t_groups)
        `T(4, "full_sweep_no_aliasing",           t_sweep)
        `T(5, "overwrite",                        t_overwrite)
        `T(6, "data_valid_in_capture_cycle", t_valid_window)
        `T(7, "x0_reads_zero",                  t_x0)
    endcase
endtask
initial begin @(negedge clk); tb_main(7); end
endmodule
