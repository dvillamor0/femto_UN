// femto_regfile_latch.v
// Banco de registros de FemtoRV32 (32 x 32 bits) con LATCHES sky130 (dlxtp) en lugar de la macro
// OpenRAM 1rw1r. Misma interfaz y MISMOS CICLOS que femto_regfile_sram.v, así que el núcleo no cambia:
//
//   lectura : rd_en=1 con rd_addr1 / rd_addr2 en el ciclo N -> rd_data1 / rd_data2 válidos
//             en el ciclo N+1 (el núcleo los captura al final de N+1, estado READ_REGS).
//   escritura: wr_en=1 en el ciclo N -> wr_data queda en wr_addr; visible desde el ciclo N+1.
//
// Ahorro de multiplexor (un solo árbol 32:1 x 32 bits, no dos):
//   ciclo N   (rd_en=1): el árbol lee rd_addr1 y su salida se registra (data1_q); se registra
//                        también rd_addr2 (addr2_q).
//   ciclo N+1 (rd_en=0): el MISMO árbol lee addr2_q -> rd_data2 (combinacional).
//   Desde fuera los dos operandos están disponibles a la vez en N+1, como con la macro.
//   x0 no se almacena (31 palabras): su lectura devuelve 0 (el núcleo además usa rs1_zero/rs2_zero).
//
// Escritura (variantes con latch): wr_data se registra al final de N (wr_data_q) y la palabra
//   direccionada se abre con una puerta de reloj (dlclkp: habilitación enganchada con CLK=0 ->
//   pulso en la fase ALTA del ciclo N+1). La latch es transparente en esa fase y se cierra en el
//   flanco de bajada: nunca hay glitches en la puerta y wr_data_q está estable todo el ciclo.
//   rd_en y wr_en no deben activarse a la vez en el mismo ciclo (en FemtoRV32 es así por construcción).
//
// Implementación (se elige con defines; el silicio usa la de celdas por defecto):
//   (por defecto)          celdas sky130_fd_sc_hd__dlclkp_1 + dlxtp_1 instanciadas (tapeout).
//   FEMTO_RF_LATCH_BEHAV   mismo circuito con latches/ICG comportamentales (simulación RTL, tests).
//   FEMTO_RF_BRAM          RAM de la FPGA (ECP5: EBR/LUT-RAM), lectura síncrona de 1 ciclo como la macro (FPGA, recomendada).
//   FEMTO_RF_FLOP          flip-flops con enable, mismos ciclos (FPGA, referencia; gasta ~7000 LUT).

module femto_regfile_latch (
    input  wire        clk,
    input  wire        rd_en,
    input  wire [4:0]  rd_addr1,
    output wire [31:0] rd_data1,
    input  wire [4:0]  rd_addr2,
    output wire [31:0] rd_data2,
    input  wire        wr_en,
    input  wire [4:0]  wr_addr,
    input  wire [31:0] wr_data
);

`ifdef FEMTO_RF_BRAM
    // ---- FPGA: RAM de la Lattice. Misma latencia que la macro 1rw1r: direcciones en N, datos en N+1 ----
    femto_rf_ram u_lat (
        .clk(clk), .rd_en(rd_en), .rd_addr1(rd_addr1), .rd_data1(rd_data1),
        .rd_addr2(rd_addr2), .rd_data2(rd_data2),
        .wr_en(wr_en & (wr_addr != 5'd0)), .wr_addr(wr_addr), .wr_data(wr_data)
    );
`else
    // ---------------- lectura: un solo árbol de multiplexores ----------------
    reg  [4:0]  addr2_q;
    reg  [31:0] data1_q;
    wire [4:0]  rsel = rd_en ? rd_addr1 : addr2_q;
    wire [1023:0] q_flat;                         // palabra i en q_flat[32*i +: 32]; palabra 0 = 0
    wire [31:0] rword = q_flat[{rsel, 5'b00000} +: 32];

    always @(posedge clk) begin
        if (rd_en) begin
            data1_q <= rword;                     // rs1
            addr2_q <= rd_addr2;                  // rs2 se lee en el ciclo siguiente
        end
    end

    assign rd_data1 = data1_q;
    assign rd_data2 = rword;                      // válido en N+1 (rsel = addr2_q)

    // ---------------- escritura ----------------
    // habilitación por palabra (x0 no existe)
    reg [31:1] we;
    integer k;
    always @* begin
        for (k = 1; k < 32; k = k + 1)
            we[k] = wr_en & (wr_addr == k[4:0]);
    end

`ifdef FEMTO_RF_FLOP
    wire [31:0] wd = wr_data;                     // flops: se escribe con el dato del propio ciclo N
`else
    reg  [31:0] wr_data_q;                        // latches: dato registrado, estable todo el ciclo N+1
    always @(posedge clk) wr_data_q <= wr_data;
    wire [31:0] wd = wr_data_q;
`endif

    femto_latch_array u_lat (
        .clk    (clk),
        .we     (we),
        .wd     (wd),
        .q_flat (q_flat)
    );

`endif

endmodule


`ifdef FEMTO_RF_BRAM
// 32 x 32 en RAM de la FPGA: un puerto de escritura y dos de lectura síncrona (yosys duplica la EBR).
// x0 nunca se escribe y arranca a 0 (initial), así que se lee 0.
module femto_rf_ram (
    input  wire        clk,
    input  wire        rd_en,
    input  wire [4:0]  rd_addr1,
    output reg  [31:0] rd_data1,
    input  wire [4:0]  rd_addr2,
    output reg  [31:0] rd_data2,
    input  wire        wr_en,
    input  wire [4:0]  wr_addr,
    input  wire [31:0] wr_data
);
    (* ram_style = "block" *)
    reg [31:0] mem [0:31];
    integer j;
    initial for (j = 0; j < 32; j = j + 1) mem[j] = 32'd0;
    always @(posedge clk) begin
        if (wr_en) mem[wr_addr] <= wr_data;
        if (rd_en) begin
            rd_data1 <= mem[rd_addr1];
            rd_data2 <= mem[rd_addr2];
        end
    end
endmodule
`else
// Matriz de 31 palabras x 32 bits (palabra 0 fija a 0).
module femto_latch_array (
    input  wire          clk,
    input  wire [31:1]   we,        // habilitación de escritura por palabra (válida en el ciclo N)
    input  wire [31:0]   wd,        // dato a escribir
    output wire [1023:0] q_flat
);

    assign q_flat[31:0] = 32'd0;

    genvar i, b;

`ifdef FEMTO_RF_FLOP
    // ---- FPGA / referencia: flip-flops con enable ----
    reg [31:0] mem [0:31];
    generate
        for (i = 1; i < 32; i = i + 1) begin : w
            always @(posedge clk) if (we[i]) mem[i] <= wd;
            assign q_flat[32*i +: 32] = mem[i];
        end
    endgenerate
    initial mem[0] = 32'd0;                    // x0 no se almacena (q_flat[31:0] = 0); solo para que mem[0] exista en simulación
`ifdef BENCH
    integer j;
    initial for (j = 0; j < 32; j = j + 1) mem[j] = 32'd0;
`endif

`elsif FEMTO_RF_LATCH_BEHAV
    // ---- simulación RTL del mismo circuito: ICG + latches comportamentales ----
    reg [31:0] mem [0:31];
    reg [31:1] en_l;                               // latch de habilitación (transparente con clk=0)
    always @* if (!clk) en_l = we;
    wire [31:1] gclk = {31{clk}} & en_l;           // pulso en la fase alta de N+1
    generate
        for (i = 1; i < 32; i = i + 1) begin : w
            always @* if (gclk[i]) mem[i] = wd;    // latch transparente mientras gclk=1
            assign q_flat[32*i +: 32] = mem[i];
        end
    endgenerate
    initial mem[0] = 32'd0;                    // x0 no se almacena (q_flat[31:0] = 0); solo para que mem[0] exista en simulación
`ifdef BENCH
    integer j;
    initial for (j = 0; j < 32; j = j + 1) mem[j] = 32'd0;
`endif

`else
    // ---- silicio: celdas estándar sky130 instanciadas (garantiza latches, sin flops) ----
    wire [31:1] gclk;
    generate
        for (i = 1; i < 32; i = i + 1) begin : w
            sky130_fd_sc_hd__dlclkp_1 u_icg (.CLK(clk), .GATE(we[i]), .GCLK(gclk[i]));
            for (b = 0; b < 32; b = b + 1) begin : bt
                sky130_fd_sc_hd__dlxtp_1 u_lat (.D(wd[b]), .GATE(gclk[i]), .Q(q_flat[32*i + b]));
            end
        end
    endgenerate
`endif

endmodule
`endif
