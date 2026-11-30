// SPDX-License-Identifier: Apache-2.0
// PRUEBAS UNITARIAS de src/MappedSPIMultidrop.v (controlador unico: flash QSPI 0xEB + RAM SPI 0x03/0x02 en un bus compartido).
//   flash: 8 opcode (IO0) | 6 direccion (IO3..IO0) | 2 modo (0x00, manejados) | 4 dummy | 8 datos = 28 pulsos de SCK
//   RAM  : 0x03/0x02 | 0x00 | addr[15:0] | 32 bits (IO0 = MOSI, IO1 = MISO) = 64 pulsos de SCK
// Esclavos (lib/models/README.md): spiflash (PicoSoC, ISC) y spiram_model (test/fpga/fpga_models.v) sobre el MISMO bus;
// spi_bus_mon registra las transacciones y este banco comprueba cada ciclo las invariantes del bus.
// Port de test_unit_multidrop.py.   make unit_multidrop
`timescale 1ns/1ps
`define LEVEL "unit_multidrop"
`define WATCHDOG_NS 300000000
`define DUMP_SCOPE $dumpvars(0, femto_TB);
module femto_TB;
`include "tb_common.vh"
localparam SYS_NS = 20, FLASH_DIV = 2, RAM_DIV = 5, FLASH_SCK_PERIOD = 4, RAM_SCK_PERIOD = 10, FLASH_CYCLES = 28, RAM_CYCLES = 64;
reg clk = 0; always #(SYS_NS / 2) clk = ~clk;
reg reset = 0, flash_rstrb = 0, ram_rd = 0, ram_wr = 0;
reg [19:0] flash_word_address = 0; reg [15:0] ram_word_address = 0; reg [31:0] ram_wdata = 0;
wire [31:0] flash_rdata, ram_rdata; wire flash_rbusy, ram_rbusy, ram_wbusy, spi_sck, spi_cs_flash_n, spi_cs_ram_n;
wire [3:0] spi_io_o, spi_io_oe; tri0 [3:0] io; reg [3:0] io_d = 4'b0000; real miso_dly = 0.0;
assign io[0] = spi_io_oe[0] ? spi_io_o[0] : 1'bz;  assign io[1] = spi_io_oe[1] ? spi_io_o[1] : 1'bz;
assign io[2] = spi_io_oe[2] ? spi_io_o[2] : 1'bz;  assign io[3] = spi_io_oe[3] ? spi_io_o[3] : 1'bz;
always @(io) io_d <= #(miso_dly) io;                 // retardo de salida de los esclavos (tV)
initial #0 io_d = io;

MappedSPIMultidrop #(.FLASH_DIV(FLASH_DIV), .RAM_DIV(RAM_DIV)) uut (
    .clk(clk), .reset(reset), .flash_rstrb(flash_rstrb), .flash_word_address(flash_word_address), .flash_rdata(flash_rdata), .flash_rbusy(flash_rbusy),
    .ram_rd(ram_rd), .ram_wr(ram_wr), .ram_word_address(ram_word_address), .ram_wdata(ram_wdata), .ram_rdata(ram_rdata), .ram_rbusy(ram_rbusy), .ram_wbusy(ram_wbusy),
    .spi_sck(spi_sck), .spi_cs_flash_n(spi_cs_flash_n), .spi_cs_ram_n(spi_cs_ram_n), .spi_io_o(spi_io_o), .spi_io_oe(spi_io_oe), .spi_io_i(io_d));
spiflash     flash0 (.csb(spi_cs_flash_n), .clk(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
spiram_model ram0   (.cs_n(spi_cs_ram_n), .sck(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
spi_bus_mon  smon   (.clk(clk), .sck(spi_sck), .cs_f_n(spi_cs_flash_n), .cs_r_n(spi_cs_ram_n), .io_o(spi_io_o), .io_oe(spi_io_oe));

// ---------------- monitor de invariantes (cada flanco de subida) ----------------
integer nviol = 0, sck_by_flash = 0, sck_by_ram = 0, sck_by_idle = 0, q;
integer fo_min [0:15]; integer fo_max [0:15]; integer fo_cnt [0:15]; reg [15:0] ro_seen;
initial begin for (q = 0; q < 16; q = q + 1) begin fo_min[q] = 999; fo_max[q] = -1; fo_cnt[q] = 0; end ro_seen = 0; end
task viol; input [8*80-1:0] m; begin nviol = nviol + 1; if (nviol <= 8) $display("  VIOL @%0t: %0s (io_oe=%b io_o=%b)", $time, m, spi_io_oe, spi_io_o); end endtask
reg [1:0] who;      // 0 idle, 1 flash, 2 ram
always @(posedge clk) if (reset === 1'b1 && ^{spi_cs_flash_n, spi_cs_ram_n, spi_sck, spi_io_oe} !== 1'bx) begin
    if (spi_cs_flash_n == 0 && spi_cs_ram_n == 0) viol("ambos CS_N en 0");
    who = (spi_cs_flash_n == 0) ? 1 : (spi_cs_ram_n == 0) ? 2 : 0;
    if (spi_sck) begin
        if (who == 1) sck_by_flash = sck_by_flash + 1; else if (who == 2) sck_by_ram = sck_by_ram + 1;
        else begin sck_by_idle = sck_by_idle + 1; viol("SCK en 1 sin ningun CS_N activo"); end
    end
    if (who == 0) begin if (spi_io_oe !== 4'b1100 || spi_io_o[3:2] !== 2'b11) viol("bus en reposo mal (esperado oe=1100, IO2/IO3=1)"); end
    else if (who == 2) begin ro_seen[spi_io_oe] = 1; if (spi_io_oe !== 4'b1101 || spi_io_o[3:2] !== 2'b11) viol("RAM: esperado oe=1101 y IO2/IO3=1"); end
    else begin
        fo_cnt[spi_io_oe] = fo_cnt[spi_io_oe] + 1;
        if (smon.fl_nr_now < fo_min[spi_io_oe]) fo_min[spi_io_oe] = smon.fl_nr_now;
        if (smon.fl_nr_now > fo_max[spi_io_oe]) fo_max[spi_io_oe] = smon.fl_nr_now;
        if (spi_io_oe !== 4'b1101 && spi_io_oe !== 4'b1111 && spi_io_oe !== 4'b0000) viol("flash: io_oe inesperado");
        if (spi_io_oe === 4'b1101 && spi_io_o[3:1] !== 3'b111) viol("flash/opcode: IO1/IO2/IO3 deben ir en 1");
    end
end
task check_bus; begin check_eq(nviol, 0, "invariantes del bus violadas"); end endtask

// ---------------- banco de prueba ----------------
task start; begin
    reset = 0; flash_rstrb = 0; ram_rd = 0; ram_wr = 0; flash_word_address = 0; ram_word_address = 0; ram_wdata = 0;
    repeat (6) @(posedge clk); @(negedge clk); reset = 1; repeat (3) @(posedge clk);
end endtask
task put_flash_word; input integer wa; input [31:0] v; begin
    flash0.memory[4*wa] = v[7:0]; flash0.memory[4*wa+1] = v[15:8]; flash0.memory[4*wa+2] = v[23:16]; flash0.memory[4*wa+3] = v[31:24];
end endtask
task ram_put; input integer a; input [31:0] v; begin ram0.mem[a] = v[31:24]; ram0.mem[a+1] = v[23:16]; ram0.mem[a+2] = v[15:8]; ram0.mem[a+3] = v[7:0]; end endtask
function [31:0] ram_got; input integer a; begin ram_got = {ram0.mem[a], ram0.mem[a+1], ram0.mem[a+2], ram0.mem[a+3]}; end endfunction
task idle; input integer n; begin repeat (n) @(posedge clk); end endtask

// informacion de la ultima operacion (equivale al dict `info` del driver)
reg busy1; reg [1:0] oth1; integer cyc_n; reg csf_after, csr_after; reg [31:0] rdat;
task flash_read; input integer wa; integer n; begin
    @(posedge clk); flash_word_address <= wa; flash_rstrb <= 1;
    @(posedge clk); flash_rstrb <= 0;
    busy1 = flash_rbusy; oth1 = {ram_rbusy, ram_wbusy};
    n = 0; while (flash_rbusy === 1'b1 && n < 6000) begin @(posedge clk); n = n + 1; end
    check(n < 6000, "timeout esperando fin de flash_rbusy");
    cyc_n = n; csf_after = spi_cs_flash_n; csr_after = spi_cs_ram_n; rdat = flash_rdata;
end endtask
task ram_read; input integer a; integer n; begin
    @(posedge clk); ram_word_address <= a; ram_rd <= 1;
    @(posedge clk); ram_rd <= 0;
    busy1 = ram_rbusy; oth1 = {flash_rbusy, ram_wbusy};
    n = 0; while (ram_rbusy === 1'b1 && n < 6000) begin @(posedge clk); n = n + 1; end
    check(n < 6000, "timeout esperando fin de ram_rbusy");
    cyc_n = n; csf_after = spi_cs_flash_n; csr_after = spi_cs_ram_n; rdat = ram_rdata;
end endtask
task ram_write; input integer a; input [31:0] v; integer n; begin
    @(posedge clk); ram_word_address <= a; ram_wdata <= v; ram_wr <= 1;
    @(posedge clk); ram_wr <= 0;
    busy1 = ram_wbusy; oth1 = {flash_rbusy, ram_rbusy};
    n = 0; while (ram_wbusy === 1'b1 && n < 6000) begin @(posedge clk); n = n + 1; end
    check(n < 6000, "timeout esperando fin de ram_wbusy");
    cyc_n = n; csf_after = spi_cs_flash_n; csr_after = spi_cs_ram_n;
end endtask
function integer last_f; input dummy; begin last_f = smon.nf - 1; end endfunction
function integer last_r; input dummy; begin last_r = smon.nr - 1; end endfunction
function integer rnd_cyc; input real t0; input real t1; begin rnd_cyc = $rtoi((t1 - t0) / SYS_NS + 0.5); end endfunction

// ---------------- pruebas ----------------
task t_reset_idle; integer k; begin
    start;
    for (k = 0; k < 300; k = k + 1) begin
        @(posedge clk);
        if (spi_cs_flash_n !== 1 || spi_cs_ram_n !== 1) fail("CS_N != 1 en reposo");
        if (flash_rbusy !== 0 || ram_rbusy !== 0 || ram_wbusy !== 0) fail("busy != 0 en reposo");
        if (spi_sck !== 0) fail("SCK != 0 en reposo");
        if (spi_io_oe !== 4'b1100) fail("io_oe != 1100 en reposo");
        if (spi_io_o[3:2] !== 2'b11) fail("IO2/IO3 != 1 en reposo");
    end
    check_eq(smon.nf, 0, "transacciones de flash"); check_eq(smon.nr, 0, "transacciones de RAM"); check_bus;
end endtask
task t_flash_quad; integer t; begin
    start; put_flash_word(32'h123, 32'hA1B2C3D4); flash_read(32'h123); idle(20); t = last_f(0);
    $display("  info: cmd=0x%02x addr=0x%06x modo=0x%02x pulsos=%0d rdata=0x%08x ciclos=%0d", smon.fl_cmd[t], smon.fl_addr[t], smon.fl_mode[t], smon.fl_nrise[t], rdat, cyc_n);
    check_eq(busy1, 1, "flash_rbusy en el primer flanco"); check_eq(oth1, 0, "RAM no debe marcar busy");
    check_eq(smon.fl_cmd[t], 8'hEB, "opcode"); check_eq(smon.fl_addr[t], 4 * 32'h123, "direccion de bytes"); check_eq(smon.fl_mode[t], 8'h00, "byte de modo");
    check_eq(smon.fl_nrise[t], FLASH_CYCLES, "pulsos de SCK"); check_eq(rdat, 32'hA1B2C3D4, "rdata"); check_eq(smon.nr, 0, "RAM sin transacciones");
    check_eq(csf_after, 1, "CS_N de flash arriba al bajar busy"); check_bus;
end endtask
task t_flash_le; begin
    start; flash0.memory[0] = 1; flash0.memory[1] = 2; flash0.memory[2] = 3; flash0.memory[3] = 4;
    flash_read(0); check_eq(rdat, 32'h04030201, "rdata little-endian"); check_bus;
end endtask
task t_flash_range; integer k; reg [19:0] was [0:5]; begin
    start; was[0] = 20'h00000; was[1] = 20'h00001; was[2] = 20'h80000; was[3] = 20'hFFFFF; was[4] = 20'h55555; was[5] = 20'hAAAAA;
    for (k = 0; k < 6; k = k + 1) put_flash_word(was[k], 32'h13579BDF ^ was[k]);
    for (k = 0; k < 6; k = k + 1) begin
        flash_read(was[k]); check_idx(was[k], smon.fl_addr[last_f(0)], 4 * was[k], "direccion vista"); check_idx(was[k], rdat, 32'h13579BDF ^ was[k], "rdata");
    end
    check_bus;
end endtask
task t_flash_sck; integer t, k, bad_p, bad_h, bad_l, c; begin
    start; put_flash_word(5, 32'h11223344); flash_read(5); idle(20); t = last_f(0);
    bad_p = 0; bad_h = 0; bad_l = 0;
    for (k = 0; k + 1 < smon.fl_nrise[t]; k = k + 1) if (rnd_cyc(smon.fl_rise_t[k], smon.fl_rise_t[k+1]) != FLASH_SCK_PERIOD) bad_p = bad_p + 1;
    for (k = 0; k + 1 < smon.fl_nrise[t]; k = k + 1) begin
        if (rnd_cyc(smon.fl_rise_t[k], smon.fl_fall_t[k]) != FLASH_DIV) bad_h = bad_h + 1;
        if (rnd_cyc(smon.fl_fall_t[k], smon.fl_rise_t[k+1]) != FLASH_DIV) bad_l = bad_l + 1;
    end
    check_eq(bad_p, 0, "periodos de SCK != 4 ciclos"); check_eq(bad_h, 0, "SCK alto != 2 ciclos"); check_eq(bad_l, 0, "SCK bajo != 2 ciclos");
    check(cyc_n >= FLASH_CYCLES * FLASH_SCK_PERIOD - 2 && cyc_n <= FLASH_CYCLES * FLASH_SCK_PERIOD + 6, "duracion total de la transaccion"); check_bus;
end endtask
task t_flash_phases; integer c; begin
    start; put_flash_word(3, 32'h55AA55AA); flash_read(3); idle(10);
    $display("  info: oe=1101 n=[%0d..%0d] x%0d | 1111 n=[%0d..%0d] x%0d | 0000 n=[%0d..%0d] x%0d", fo_min[13], fo_max[13], fo_cnt[13], fo_min[15], fo_max[15], fo_cnt[15], fo_min[0], fo_max[0], fo_cnt[0]);
    c = 0; for (q = 0; q < 16; q = q + 1) if (fo_cnt[q] != 0 && q != 13 && q != 15 && q != 0) c = c + 1;
    check(fo_cnt[13] > 0 && fo_cnt[15] > 0 && fo_cnt[0] > 0 && c == 0, "io_oe vistos deben ser exactamente {1101, 1111, 0000}");
    check(fo_max[13] <= 8, "opcode: 1 linea manejada solo en los 8 primeros pulsos");
    check(fo_min[15] >= 7 && fo_max[15] <= 17, "direccion+modo (4 lineas) = pulsos 9..16");
    check(fo_min[0] >= 15, "el bus solo se libera tras la direccion y los 2 ciclos de modo");
    check(fo_cnt[0] >= 4 * (4 + 8) - 8, "dummy (4) + datos (8) ciclos de SCK con el bus liberado"); check_bus;
end endtask
task t_ram_read; integer t; begin
    start; ram_put(32'h120, 32'hDEADBEEF); ram_read(32'h120); idle(20); t = last_r(0);
    check_eq(busy1, 1, "ram_rbusy en el primer flanco"); check_eq(oth1, 0, "ni flash_rbusy ni ram_wbusy");
    check_eq(smon.rm_cmd[t], 8'h03, "cmd"); check_eq(smon.rm_addr[t], 32'h120, "addr"); check_eq(smon.rm_nrise[t], RAM_CYCLES, "pulsos");
    check_eq(rdat, 32'hDEADBEEF, "rdata"); check_eq(smon.nf, 0, "flash sin transacciones"); check_bus;
end endtask
task t_ram_write; integer t; begin
    start; ram_write(32'h200, 32'h12345678); idle(20); t = last_r(0);
    check_eq(busy1, 1, "ram_wbusy en el primer flanco"); check_eq(oth1, 0, "otros busy");
    check_eq(smon.rm_cmd[t], 8'h02, "cmd"); check_eq(smon.rm_addr[t], 32'h200, "addr"); check_eq(smon.rm_nrise[t], RAM_CYCLES, "pulsos");
    check_eq(ram_got(32'h200), 32'h12345678, "RAM[0x200]"); check_eq(smon.rm_wdata[t], 32'h12345678, "dato visto en MOSI"); check_eq(smon.nf, 0, "flash sin transacciones"); check_bus;
end endtask
task t_ram_sck; integer t, k, bad; begin
    start; ram_read(32'h10); idle(20); t = last_r(0); bad = 0;
    for (k = 0; k + 1 < smon.rm_nrise[t]; k = k + 1) if (rnd_cyc(smon.rm_rise_t[k], smon.rm_rise_t[k+1]) != RAM_SCK_PERIOD) bad = bad + 1;
    check_eq(bad, 0, "periodos de SCK de RAM != 10 ciclos"); check_bus;
end endtask
task t_ram_roundtrip; integer k; reg [15:0] aa [0:4]; reg [31:0] vv [0:4]; begin
    start; aa[0] = 16'h0000; vv[0] = 32'h00000001; aa[1] = 16'h0004; vv[1] = 32'hFFFFFFFF; aa[2] = 16'h0008; vv[2] = 32'h80000000;
    aa[3] = 16'h7FFC; vv[3] = 32'hCAFEBABE; aa[4] = 16'hFFFC; vv[4] = 32'h0BADF00D;
    for (k = 0; k < 5; k = k + 1) ram_write(aa[k], vv[k]);
    for (k = 0; k < 5; k = k + 1) begin ram_read(aa[k]); check_idx(aa[k], rdat, vv[k], "RAM[a] leida"); end
    check_bus;
end endtask
task t_alternate; integer k, bad; begin
    start; for (k = 0; k < 6; k = k + 1) put_flash_word(k, 32'h10000000 + k * 32'h01010101);
    for (k = 0; k < 6; k = k + 1) begin
        ram_write(4 * k, 32'hA0000000 + k); flash_read(k); check_idx(k, rdat, 32'h10000000 + k * 32'h01010101, "flash[k]");
        ram_read(4 * k); check_idx(k, rdat, 32'hA0000000 + k, "RAM[4k]");
    end
    check_eq(smon.nf, 6, "transacciones de flash"); check_eq(smon.nr, 12, "transacciones de RAM");
    bad = 0; for (k = 0; k < 6; k = k + 1) if (smon.fl_cmd[k] !== 8'hEB) bad = bad + 1; check_eq(bad, 0, "comandos de flash != 0xEB"); check_bus;
end endtask
reg [31:0] fw_ [0:31]; reg [31:0] rm_ [0:255]; reg rm_has [0:255];
task t_random; integer k, kind, wa, a, v; begin
    start; rng_seed(20260513);
    for (k = 0; k < 32; k = k + 1) begin fw_[k] = rng_next(0); put_flash_word(k, fw_[k]); end
    for (k = 0; k < 256; k = k + 1) rm_has[k] = 0;
    for (k = 0; k < 60; k = k + 1) begin
        kind = rng_range(0, 2);
        if (kind == 0) begin wa = rng_range(0, 31); flash_read(wa); check_idx(wa, rdat, fw_[wa], "flash[wa]"); end
        else if (kind == 1) begin a = 4 * rng_range(0, 255); v = rng_next(0); ram_write(a, v); rm_[a/4] = v; rm_has[a/4] = 1; end
        else begin
            a = 4 * rng_range(0, 255);
            if (rm_has[a/4]) begin ram_read(a); check_idx(a, rdat, rm_[a/4], "RAM[a]"); end
        end
        idle(rng_range(0, 14));
    end
    check_bus;
end endtask
task t_shared_sck; begin
    start; put_flash_word(3, 32'h55AA55AA); flash_read(3); ram_write(32'h40, 32'h0F0F0F0F); ram_read(32'h40); idle(30);
    check(sck_by_flash > 0 && sck_by_ram > 0, "SCK debe verse en ambas transacciones"); check_eq(sck_by_idle, 0, "SCK sin CS_N activo");
    check_eq(smon.nf, 1, "transacciones de flash"); check_eq(smon.fl_nrise[0], FLASH_CYCLES, "pulsos flash");
    check_eq(smon.nr, 2, "transacciones de RAM"); check_eq(smon.rm_nrise[0], RAM_CYCLES, "pulsos RAM #0"); check_eq(smon.rm_nrise[1], RAM_CYCLES, "pulsos RAM #1"); check_bus;
end endtask
task t_flash_prio; integer n; begin
    start; put_flash_word(9, 32'hFACEFEED);
    @(posedge clk); flash_word_address <= 9; ram_word_address <= 16'h80; ram_wdata <= 32'h77777777; flash_rstrb <= 1; ram_wr <= 1;
    @(posedge clk); flash_rstrb <= 0; ram_wr <= 0;
    n = 0; while (flash_rbusy === 1'b1 && n < 4000) begin @(posedge clk); n = n + 1; end
    check(n < 4000, "timeout"); check_eq(flash_rdata, 32'hFACEFEED, "flash_rdata"); idle(40);
    check_eq(smon.nf, 1, "transacciones de flash"); check_eq(smon.nr, 0, "el pedido simultaneo de RAM se descarta (un solo maestro)"); check_bus;
end endtask
task t_ram_prio; integer n; begin
    start;
    @(posedge clk); ram_word_address <= 16'h30; ram_wdata <= 32'h13579BDF; ram_rd <= 1; ram_wr <= 1;
    @(posedge clk); ram_rd <= 0; ram_wr <= 0;
    n = 0; while ((ram_wbusy === 1'b1 || ram_rbusy === 1'b1) && n < 4000) begin @(posedge clk); n = n + 1; end
    idle(20); check_eq(smon.nr, 1, "una sola transaccion de RAM"); check_eq(smon.rm_cmd[0], 8'h02, "gana la escritura"); check_eq(ram_got(32'h30), 32'h13579BDF, "RAM[0x30]"); check_bus;
end endtask
reg [2:0] seen_busy [0:7]; reg [7:0] seen_set; reg w_en = 0;
always @(posedge clk) if (w_en) begin
    if ((flash_rbusy + ram_rbusy + ram_wbusy) > 1) fail("busy simultaneos");
    seen_set[{flash_rbusy, ram_rbusy, ram_wbusy}] = 1;
end
task t_busy_excl; begin
    start; seen_set = 0; w_en = 1; put_flash_word(1, 1); flash_read(1); ram_write(0, 5); ram_read(0); idle(10); w_en = 0;
    check(seen_set[3'b100] && seen_set[3'b010] && seen_set[3'b001], "se esperaban (1,0,0), (0,1,0) y (0,0,1)"); check_bus;
end endtask
task t_b2b; integer k; begin
    start; for (k = 0; k < 4; k = k + 1) put_flash_word(k, 32'hC0DE0000 + k);
    for (k = 0; k < 4; k = k + 1) begin flash_read(k); check_idx(k, rdat, 32'hC0DE0000 + k, "lectura"); end
    ram_write(8, 32'h01020304); ram_read(8); check_eq(rdat, 32'h01020304, "RAM"); flash_read(0); check_eq(rdat, 32'hC0DE0000, "flash"); check_bus;
end endtask
task t_miso_delay; begin
    miso_dly = 2.0; start; put_flash_word(7, 32'h0BADCAFE); ram_put(32'h50, 32'h600DF00D);
    flash_read(7); check_eq(rdat, 32'h0BADCAFE, "flash con tV=2 ns"); ram_read(32'h50); check_eq(rdat, 32'h600DF00D, "RAM con tV=2 ns"); check_bus;
end endtask
task t_reset_flash; begin
    start; put_flash_word(2, 32'hABCD1234);
    @(posedge clk); flash_word_address <= 2; flash_rstrb <= 1; @(posedge clk); flash_rstrb <= 0; idle(40);
    check(spi_cs_flash_n === 0 && flash_rbusy === 1, "la lectura deberia estar en curso");
    @(negedge clk); reset = 0; idle(4);
    check(spi_cs_flash_n === 1 && spi_cs_ram_n === 1, "CS_N arriba tras reset"); check(flash_rbusy === 0 && spi_sck === 0, "busy=0 y SCK=0 tras reset");
    @(negedge clk); reset = 1; idle(4);
    flash_read(2); check_eq(rdat, 32'hABCD1234, "flash tras reset"); ram_write(32'h20, 32'hFEEDC0DE); check_eq(ram_got(32'h20), 32'hFEEDC0DE, "RAM tras reset");
end endtask
task t_reset_ram; begin
    start; ram_put(32'h70, 32'h0A0B0C0D);
    @(posedge clk); ram_word_address <= 16'h70; ram_rd <= 1; @(posedge clk); ram_rd <= 0; idle(60);
    check(spi_cs_ram_n === 0 && ram_rbusy === 1, "la lectura deberia estar en curso");
    @(negedge clk); reset = 0; idle(4);
    check(spi_cs_flash_n === 1 && spi_cs_ram_n === 1, "CS_N arriba tras reset"); check(ram_rbusy === 0 && ram_wbusy === 0 && spi_sck === 0, "busy=0 y SCK=0 tras reset");
    @(negedge clk); reset = 1; idle(4);
    ram_read(32'h70); check_eq(rdat, 32'h0A0B0C0D, "RAM tras reset");
end endtask
// ---- nuevas: contrato documentado en la cabecera del RTL ----
task t_addr_sampled; begin     // las direcciones se muestrean al aceptar el strobe
    start; put_flash_word(4, 32'h44444444); put_flash_word(5, 32'h55555555);
    @(posedge clk); flash_word_address <= 4; flash_rstrb <= 1; @(posedge clk); flash_rstrb <= 0; flash_word_address <= 5;     // cambia justo tras el strobe
    while (flash_rbusy === 1'b1) @(posedge clk);
    check_eq(flash_rdata, 32'h44444444, "debia leerse la palabra 4 (direccion muestreada al aceptar)"); check_eq(smon.fl_addr[0], 32'h10, "direccion enviada"); check_bus;
end endtask
task t_rdata_held; begin     // rdata valido al bajar busy y estable hasta el siguiente pedido
    start; put_flash_word(6, 32'hCAFE0006); flash_read(6); idle(200); check_eq(flash_rdata, 32'hCAFE0006, "flash_rdata estable 200 ciclos tras busy");
    ram_put(32'h60, 32'hBEEF0060); ram_read(32'h60); idle(200); check_eq(ram_rdata, 32'hBEEF0060, "ram_rdata estable 200 ciclos tras busy"); check_bus;
end endtask

task dispatch; input integer n;
    case (n)
        `T(1,  "reset_idle",                          t_reset_idle)
        `T(2,  "flash_quad_read_protocol_and_data",   t_flash_quad)
        `T(3,  "flash_byte_order_little_endian",      t_flash_le)
        `T(4,  "flash_address_range",                 t_flash_range)
        `T(5,  "flash_sck_period_and_duration",       t_flash_sck)
        `T(6,  "flash_bus_phases",                    t_flash_phases)
        `T(7,  "ram_read_protocol_and_data",          t_ram_read)
        `T(8,  "ram_write_protocol_and_data",         t_ram_write)
        `T(9,  "ram_sck_period",                      t_ram_sck)
        `T(10, "ram_write_then_read_roundtrip",       t_ram_roundtrip)
        `T(11, "alternating_flash_ram_traffic",       t_alternate)
        `T(12, "random_mixed_traffic",                t_random)
        `T(13, "shared_sck_never_moves_without_cs",   t_shared_sck)
        `T(14, "flash_priority_over_ram",             t_flash_prio)
        `T(15, "ram_write_priority_over_read",        t_ram_prio)
        `T(16, "busy_flags_exclusive",                t_busy_excl)
        `T(17, "back_to_back_requests",               t_b2b)
        `T(18, "miso_output_delay_tolerance",         t_miso_delay)
        `T(19, "reset_during_flash_transaction",      t_reset_flash)
        `T(20, "reset_during_ram_transaction",        t_reset_ram)
        `T(21, "addresses_sampled_at_strobe",         t_addr_sampled)
        `T(22, "rdata_held_after_busy_falls",         t_rdata_held)
    endcase
endtask
initial tb_main(22);
endmodule
