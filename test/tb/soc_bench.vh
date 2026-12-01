// SPDX-License-Identifier: Apache-2.0
// soc_bench.vh -- banco Verilog del SoC `femto` para las pruebas cocotb (se incluye DENTRO de `module femto_TB`).
//
// Reparto de tareas:
//   VERILOG (este banco): el SoC bajo prueba (uut = femto), la flash QSPI (spiflash, PicoSoC), la SPI RAM (spiram_model), el
//     receptor UART (uart_mon, PicoSoC), el observador del bus (spi_bus_mon), el ensamblador RV32I (rvasm.vh), el ISS de
//     referencia (rviss.vh) y el firmware de prueba (fw.vh).  Procedencia y licencias: tb/models/README.md
//   COCOTB (los test_*.py): reloj, reset y pines (clk, resetn, RXD, irq), lectura de registros / senales / modelos y TODOS los assert.
//
// Protocolo con cocotb (un escenario por prueba):
//   1) cocotb escribe  tc (prueba) y sub (caso)  y da un pulso a  build  -> Verilog arma el programa en la flash y publica:
//        halt_addr      direccion del lazo de parada (JAL x0,0)
//        nsub           numero de casos de la prueba (cocotb repite build/arranque/aserto por cada uno)
//        exp_n/exp_idx[]/exp_val[]   registros esperados (indice, valor) -- referencia calculada por rvasm.vh / rviss.vh
//        ram_n/ram_a[]/ram_v[]       palabras esperadas de la SPI RAM (direccion, valor)
//        info[0..15]    datos propios de la prueba (direcciones, nº de instrucciones, ...)
//   2) cocotb arranca la CPU (resetn), espera el halt, lee registros y modelos, y compara.
// Jerarquia compatible con test_femto.gtkw:  femto_TB.uut = femto.   +FST=<archivo> (vvp ... -fst) guarda las ondas.
`define PMEM flash0.memory
reg  clk    = 1'b0;
reg  resetn = 1'b0;
reg  RXD    = 1'b1;
reg  irq    = 1'b0;
wire TXD, LEDS;
wire spi_sck, cs_f_n, cs_r_n;
wire [3:0] spi_io_o, spi_io_oe;
tri0 [3:0] io;                                   // bus SPI compartido (IO0 = MOSI, IO1 = MISO)
assign io[0] = spi_io_oe[0] ? spi_io_o[0] : 1'bz;
assign io[1] = spi_io_oe[1] ? spi_io_o[1] : 1'bz;
assign io[2] = spi_io_oe[2] ? spi_io_o[2] : 1'bz;
assign io[3] = spi_io_oe[3] ? spi_io_o[3] : 1'bz;

femto uut (
    .clk(clk), .resetn(resetn),
    .spi_sck(spi_sck), .spi_cs_flash_n(cs_f_n), .spi_cs_ram_n(cs_r_n),
    .spi_io_o(spi_io_o), .spi_io_oe(spi_io_oe), .spi_io_i(io),
    .LEDS(LEDS), .RXD(RXD), .TXD(TXD), .interrupt_request(irq)
);
spiflash     flash0 (.csb(cs_f_n), .clk(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
spiram_model ram0   (.cs_n(cs_r_n), .sck(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
uart_mon #(.ser_half_period(108)) umon (.clk(clk), .ser_tx(TXD));
spi_bus_mon  smon   (.clk(clk), .sck(spi_sck), .cs_f_n(cs_f_n), .cs_r_n(cs_r_n), .io_o(spi_io_o), .io_oe(spi_io_oe));

reg [8*256-1:0] fst_path;
initial if ($value$plusargs("FST=%s", fst_path)) begin
    $dumpfile(fst_path);
    $dumpvars(0, femto_TB.uut);
    $dumpvars(1, femto_TB.flash0, femto_TB.ram0, femto_TB.umon, femto_TB);
end

`include "rng.vh"
`include "rvasm.vh"

// ---- constantes del SoC ----
localparam [31:0] UART_BASE = 32'h400000, RAM_BASE = 32'h10000, RAM_TOP = 32'h20000;

// ---- escenario publicado a cocotb ----
reg  [15:0] tc = 0, sub = 0;
reg         build = 0;
reg  [31:0] halt_addr = 0;
integer     nsub = 1;
integer     exp_n = 0, ram_n = 0;
integer     exp_idx [0:127];
reg  [31:0] exp_val [0:127];
reg  [31:0] ram_a [0:63];
reg  [31:0] ram_v [0:63];
reg  [31:0] info [0:15];
integer     halt_a;
task ex_reg;  input integer i; input [31:0] v; begin exp_idx[exp_n] = i; exp_val[exp_n] = v; exp_n = exp_n + 1; end endtask
task ex_ram;  input [31:0] a; input [31:0] v;   begin ram_a[ram_n] = a; ram_v[ram_n] = v; ram_n = ram_n + 1; end endtask
task ex_info; input integer k; input [31:0] v;  begin info[k] = v; end endtask

// ---- memorias externas ----
task flash_clear; integer i; begin for (i = 0; i < pm_hi; i = i + 1) flash0.memory[i] = 8'h00; pm_hi = 0; pc = 0; end endtask
task flash_put; input integer a; input [7:0] b; begin flash0.memory[a] = b; if (a + 1 > pm_hi) pm_hi = a + 1; end endtask
task ram_set_be; input integer a; input [31:0] v;
    begin ram0.mem[a] = v[31:24]; ram0.mem[a+1] = v[23:16]; ram0.mem[a+2] = v[15:8]; ram0.mem[a+3] = v[7:0]; end
endtask

// ---- programas ----
task new_prog; begin flash_clear; org(0); end endtask
task end_prog; begin emit_halt(halt_a); halt_addr = halt_a; end endtask

`include "fw.vh"
`include "rviss.vh"

// cada nivel define:  task bld;  (usa tc y sub)
always @(posedge build) begin
    exp_n = 0; ram_n = 0; nsub = 1;
    bld;
end
