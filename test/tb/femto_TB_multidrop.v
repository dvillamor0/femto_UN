// SPDX-License-Identifier: Apache-2.0
// femto_TB_multidrop.v -- banco Verilog para las pruebas cocotb de src/MappedSPIMultidrop.v.
// El DUT (uut) comparte el bus con una flash QSPI (spiflash, PicoSoC) y una SPI RAM (spiram_model), ambas en Verilog.
// cocotb maneja las entradas del controlador (flash_rstrb, ram_rd, ...) y lee salidas, modelos y spi_bus_mon.
// El retardo de salida de los esclavos (tV) se fija desde cocotb con `miso_dly_ps`.
`timescale 1ns/1ps
module femto_TB;
    reg         clk = 0, reset = 0;
    reg         flash_rstrb = 0, ram_rd = 0, ram_wr = 0;
    reg  [19:0] flash_word_address = 0;
    reg  [15:0] ram_word_address = 0;
    reg  [31:0] ram_wdata = 0;
    reg  [31:0] miso_dly_ps = 0;
    wire [31:0] flash_rdata, ram_rdata;
    wire        flash_rbusy, ram_rbusy, ram_wbusy, spi_sck, spi_cs_flash_n, spi_cs_ram_n;
    wire [3:0]  spi_io_o, spi_io_oe;
    tri0 [3:0]  io;
    reg  [3:0]  spi_io_i = 4'b0;                     // io retrasado miso_dly_ps (los esclavos tardan tV en responder)
    assign io[0] = spi_io_oe[0] ? spi_io_o[0] : 1'bz;
    assign io[1] = spi_io_oe[1] ? spi_io_o[1] : 1'bz;
    assign io[2] = spi_io_oe[2] ? spi_io_o[2] : 1'bz;
    assign io[3] = spi_io_oe[3] ? spi_io_o[3] : 1'bz;
    always @(io) spi_io_i <= #(miso_dly_ps / 1000.0) io;
    initial #0 spi_io_i = io;

    MappedSPIMultidrop #(.FLASH_DIV(2), .RAM_DIV(5)) uut (
        .clk(clk), .reset(reset),
        .flash_rstrb(flash_rstrb), .flash_word_address(flash_word_address), .flash_rdata(flash_rdata), .flash_rbusy(flash_rbusy),
        .ram_rd(ram_rd), .ram_wr(ram_wr), .ram_word_address(ram_word_address), .ram_wdata(ram_wdata),
        .ram_rdata(ram_rdata), .ram_rbusy(ram_rbusy), .ram_wbusy(ram_wbusy),
        .spi_sck(spi_sck), .spi_cs_flash_n(spi_cs_flash_n), .spi_cs_ram_n(spi_cs_ram_n),
        .spi_io_o(spi_io_o), .spi_io_oe(spi_io_oe), .spi_io_i(spi_io_i));
    spiflash     flash0 (.csb(spi_cs_flash_n), .clk(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
    spiram_model ram0   (.cs_n(spi_cs_ram_n), .sck(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
    spi_bus_mon  smon   (.clk(clk), .sck(spi_sck), .cs_f_n(spi_cs_flash_n), .cs_r_n(spi_cs_ram_n), .io_o(spi_io_o), .io_oe(spi_io_oe));

    reg [8*256-1:0] fst_path;
    initial if ($value$plusargs("FST=%s", fst_path)) begin $dumpfile(fst_path); $dumpvars(0, femto_TB); end
endmodule
