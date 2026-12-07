// SPDX-License-Identifier: Apache-2.0
// Equivalencia del banco de registros de latches: estimulo aleatorio con el protocolo del nucleo
// (lectura en N con rd_en, captura al final de N+1; escritura de 1 ciclo; lectura pegada a la escritura)
// contra un modelo de referencia. Se compila 4 veces (celdas sky130 / latch comportamental / flops / RAM FPGA)
// y las cuatro deben dar los mismos datos.  make unit-regfile-equiv
`timescale 1ns/1ps
module tb_regfile_equiv;
    reg clk = 0; always #20 clk = ~clk;
    reg rd_en = 0, wr_en = 0; reg [4:0] rd_addr1 = 0, rd_addr2 = 0, wr_addr = 0; reg [31:0] wr_data = 0;
    wire [31:0] rd_data1, rd_data2;
    femto_regfile_latch uut (.clk(clk), .rd_en(rd_en), .rd_addr1(rd_addr1), .rd_data1(rd_data1),
        .rd_addr2(rd_addr2), .rd_data2(rd_data2), .wr_en(wr_en), .wr_addr(wr_addr), .wr_data(wr_data));
    reg [31:0] ref_m [0:31];
    integer i, n, errors = 0, reads = 0, writes = 0, idle, a1, a2, seed = 12345, fd;
    reg [31:0] e1, e2;
    task tick; begin @(negedge clk); rd_en = 0; wr_en = 0; end endtask
    initial begin
        fd = $fopen("equiv.log", "w");
        for (i = 0; i < 32; i = i + 1) ref_m[i] = 0;
        // inicializa los 31 registros (ref y DUT)
        @(negedge clk);
        for (i = 1; i < 32; i = i + 1) begin
            wr_en = 1; wr_addr = i; wr_data = $random(seed); ref_m[i] = wr_data; @(negedge clk); wr_en = 0;
        end
        for (n = 0; n < 20000; n = n + 1) begin
            idle = $random(seed) & 3;                       // 0..3 ciclos de hueco (0 = pegado)
            repeat (idle) tick;
            if (($random(seed) & 3) == 0) begin             // ESCRITURA (25 %), a veces a x0
                wr_en = 1; wr_addr = (($random(seed) & 15) == 0) ? 5'd0 : ($random(seed) & 31);
                wr_data = $random(seed);
                if (wr_addr != 0) ref_m[wr_addr] = wr_data;
                writes = writes + 1; @(negedge clk); wr_en = 0;
            end else begin                                  // LECTURA de 2 operandos
                a1 = $random(seed) & 31; a2 = $random(seed) & 31;
                rd_en = 1; rd_addr1 = a1; rd_addr2 = a2; @(negedge clk); rd_en = 0;
                rd_addr1 = $random(seed); rd_addr2 = $random(seed);   // ya no importan tras el muestreo
                @(posedge clk);                                 // captura (READ_REGS)
                e1 = (a1 == 0) ? 32'd0 : ref_m[a1]; e2 = (a2 == 0) ? 32'd0 : ref_m[a2];
                reads = reads + 1;
                $fwrite(fd, "%0d %h %h\n", n, rd_data1, rd_data2);
                if (rd_data1 !== e1 || rd_data2 !== e2) begin
                    errors = errors + 1;
                    if (errors < 5) $display("ERROR n=%0d a1=%0d a2=%0d got %h %h exp %h %h", n, a1, a2, rd_data1, rd_data2, e1, e2);
                end
                @(negedge clk);
            end
        end
        $fclose(fd);
        $display("REGFILE_EQUIV reads=%0d writes=%0d errors=%0d -> %s", reads, writes, errors, errors == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
