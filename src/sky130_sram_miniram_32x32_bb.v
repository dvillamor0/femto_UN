// sky130_sram_miniram_32x32_bb.v
// Blackbox de síntesis (Yosys) de la macro OpenRAM sky130_sram_miniram_32x32 (1RW, 32x32, wmask por byte,
// columna de reserva). Mismos puertos que macros/sky130_sram_miniram_32x32.lef: verificar contra el .v/.lef
// generado. NO usar en simulación (allí se compila macros/sky130_sram_miniram_32x32.v).
/* verilator lint_off UNUSED */
(* blackbox *)
module sky130_sram_miniram_32x32 (
`ifdef USE_POWER_PINS
    inout  wire        vccd1,
    inout  wire        vssd1,
`endif
    input  wire        clk0,
    input  wire        csb0,         // activo en bajo
    input  wire        web0,         // activo en bajo
    input  wire [3:0]  wmask0,       // máscara por byte, activa en alto
    input  wire        spare_wen0,   // escritura de la columna de reserva
    input  wire [4:0]  addr0,
    input  wire [32:0] din0,
    output wire [32:0] dout0
);
endmodule
/* verilator lint_on UNUSED */
