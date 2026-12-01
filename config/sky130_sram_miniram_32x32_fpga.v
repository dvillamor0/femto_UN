// sky130_sram_miniram_32x32_fpga.v
// Sustituto SINTETIZABLE (FPGA) de la macro OpenRAM sky130_sram_miniram_32x32: misma interfaz y misma
// latencia (lectura síncrona). Solo para el flujo de la Colorlight i9.
module sky130_sram_miniram_32x32 (
    inout  wire        vccd1,
    inout  wire        vssd1,
    input  wire        clk0,
    input  wire        csb0,
    input  wire        web0,
    input  wire [3:0]  wmask0,
    input  wire        spare_wen0,
    input  wire [4:0]  addr0,
    input  wire [32:0] din0,
    output reg  [32:0] dout0
);
    (* ram_style = "block" *)
    reg [32:0] mem [0:31];
    integer k;
    // En el ECP5 la memoria arranca definida (0); en el ASIC arranca con basura.
    initial begin
        for (k = 0; k < 32; k = k + 1) mem[k] = 33'd0;
        dout0 = 33'd0;
    end
    always @(posedge clk0) begin
        if (!csb0) begin
            if (!web0) begin
                if (wmask0[0]) mem[addr0][7:0]   <= din0[7:0];
                if (wmask0[1]) mem[addr0][15:8]  <= din0[15:8];
                if (wmask0[2]) mem[addr0][23:16] <= din0[23:16];
                if (wmask0[3]) mem[addr0][31:24] <= din0[31:24];
                if (spare_wen0) mem[addr0][32]   <= din0[32];
            end else begin
                dout0 <= mem[addr0];
            end
        end
    end
endmodule
