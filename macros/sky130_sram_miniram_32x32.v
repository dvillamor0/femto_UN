// sky130_sram_miniram_32x32.v  --  MODELO FUNCIONAL DE SUSTITUCION (solo simulación)
//
// Escrito a mano siguiendo el modelo que genera OpenRAM para 1 puerto RW (entradas
// registradas en posedge, lectura/escritura en negedge, dout valido DELAY despues del
// negedge y X T_HOLD despues del posedge): 32 palabras x 32 bits, wmask de 4 bits y
// columna de reserva (num_spare_cols=1: din0/dout0 de 33 bits + spare_wen0).
// REEMPLAZAR por el .v que produce OpenRAM con open_ram/sram_miniram_config.py.

module sky130_sram_miniram_32x32(
`ifdef USE_POWER_PINS
    vccd1,
    vssd1,
`endif
    clk0, csb0, web0, wmask0, spare_wen0, addr0, din0, dout0
);
    parameter NUM_WMASKS = 4;
    parameter DATA_WIDTH = 33;   // 32 + columna de reserva
    parameter ADDR_WIDTH = 5;
    parameter RAM_DEPTH  = 1 << ADDR_WIDTH;
    parameter DELAY      = 3;
    parameter VERBOSE    = 0;
    parameter T_HOLD     = 1;

`ifdef USE_POWER_PINS
    inout vccd1;
    inout vssd1;
`endif
    input                   clk0;
    input                   csb0;
    input                   web0;
    input [NUM_WMASKS-1:0]  wmask0;
    input                   spare_wen0;
    input [ADDR_WIDTH-1:0]  addr0;
    input [DATA_WIDTH-1:0]  din0;
    output [DATA_WIDTH-1:0] dout0;

    reg [DATA_WIDTH-1:0] mem [0:RAM_DEPTH-1];
    reg                   csb0_reg;
    reg                   web0_reg;
    reg [NUM_WMASKS-1:0]  wmask0_reg;
    reg                   spare_wen0_reg;
    reg [ADDR_WIDTH-1:0]  addr0_reg;
    reg [DATA_WIDTH-1:0]  din0_reg;
    reg [DATA_WIDTH-1:0]  dout0;

    always @(posedge clk0) begin
        csb0_reg       = csb0;
        web0_reg       = web0;
        wmask0_reg     = wmask0;
        spare_wen0_reg = spare_wen0;
        addr0_reg      = addr0;
        din0_reg       = din0;
        #(T_HOLD) dout0 = {DATA_WIDTH{1'bx}};
    end

    always @(negedge clk0) begin : MEM_WRITE0
        if (!csb0_reg && !web0_reg) begin
            if (wmask0_reg[0]) mem[addr0_reg][7:0]   = din0_reg[7:0];
            if (wmask0_reg[1]) mem[addr0_reg][15:8]  = din0_reg[15:8];
            if (wmask0_reg[2]) mem[addr0_reg][23:16] = din0_reg[23:16];
            if (wmask0_reg[3]) mem[addr0_reg][31:24] = din0_reg[31:24];
            if (spare_wen0_reg) mem[addr0_reg][32]   = din0_reg[32];
        end
    end

    always @(negedge clk0) begin : MEM_READ0
        if (!csb0_reg && web0_reg)
            dout0 <= #(DELAY) mem[addr0_reg];
    end
endmodule
