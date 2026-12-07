// sky130_rf_cells.v -- modelos funcionales MINIMOS de las dos celdas sky130_fd_sc_hd que instancia
// src/femto_regfile_latch.v en la variante de silicio (dlclkp_1: puerta de reloj con latch; dlxtp_1: latch D
// transparente con GATE=1). Solo para simular el RTL de silicio sin el PDK (make unit-regfile-cells).
// Escritos para este repositorio; no son los modelos oficiales del PDK.
module sky130_fd_sc_hd__dlclkp_1 (input CLK, input GATE, output GCLK);
    reg gate_l;
    always @* if (!CLK) gate_l = GATE;      // habilitacion enganchada con CLK=0
    assign GCLK = CLK & gate_l;
endmodule

module sky130_fd_sc_hd__dlxtp_1 (input D, input GATE, output reg Q);
    always @* if (GATE) Q = D;              // transparente con GATE=1
endmodule
