// top_fpga.v  --  femto_UN en la Colorlight i9 v7.2 (Lattice ECP5 LFE5U-45F)
//
// Envuelve a tt_um_femto SIN modificarlo, de modo que sirve tanto para el RTL (src/femto.v)
// como para la netlist generada por Tiny Tapeout (./tt_um_femto.v).
//
//   * Codigo : flash W25Q64 de la placa, cableada a los pines de configuracion del ECP5.
//              Su SCK solo se alcanza con la primitiva USRMCLK; CS#/IO0..IO3 son pines normales.
//              En la Colorlight i9 v7.2, WP#(IO2)/HOLD#(IO3) de la W25Q64 no llegan al ECP5,
//              por lo que en FPGA (con -DFPGA_FLASH_1BIT) se usa lectura SPI 1-bit (0x03).
//   * Datos  : SPI RAM externa en cabecera (ram_*) o miniram/stackram internas (-DFEMTO_MINI_STACK).
//   * Arranque: envia 16 ciclos dummy en USRMCLK con CS#=1 para despertar el mux CCLK del ECP5.
//   * Offset : la flash tambien guarda el bitstream del FPGA desde la direccion 0, asi que el
//              firmware vive en 0x400000 (bit 22 forzado a 1 salvo -DFW_AT_ZERO).
//
// Defines:  FPGA_FLASH_1BIT, FW_AT_ZERO, LED_ACTIVE_HIGH, SIM.

`default_nettype none

module top_fpga (
    input  wire       clk,          // oscilador de 25 MHz (P3)
    input  wire       rst_n,        // pulsador / pin de reset, activo en bajo (K18)

    input  wire       uart_rx,
    output wire       uart_tx,
    output wire       led,          // LED de la placa (pin L2): bit LED de la UART / error QE

    // Flash W25Q64 integrada (SCK por USRMCLK)
    output wire       flash_cs_n,
    inout  wire [3:0] flash_io,

    // SPI RAM externa
    output wire       ram_sck,
    output wire       ram_cs_n,
    inout  wire [3:0] ram_io
);

    // ------------------------------------------------------------------
    // Reset de arranque (~42 ms a 25 MHz) y wakeup de USRMCLK
    // ------------------------------------------------------------------
`ifdef SIM
    localparam POR_BITS = 6;                     // simulacion: reset corto
`else
    localparam POR_BITS = 20;                    // 2^20 ciclos de 25 MHz = 42 ms
`endif
    reg [POR_BITS:0] por_cnt = 0;
    wire       por_done = por_cnt[POR_BITS];
    always @(posedge clk) if (!por_done) por_cnt <= por_cnt + 1'b1;

    // El primer par de flancos de USRMCLK tras configuracion se pierde despertando el mux CCLK.
    reg [8:0] wake_cnt = 0;
    wire      wake_done = wake_cnt[8];
    always @(posedge clk) if (por_done && !wake_done) wake_cnt <= wake_cnt + 1'b1;
    wire      wake_sck = wake_cnt[3];

    wire [3:0] flash_in;
`ifdef FPGA_FLASH_1BIT
    wire init_done = wake_done;
    wire init_fail = 1'b0;
    wire init_cs_n = 1'b1;
    wire init_sck  = 1'b0;
    wire init_mosi = 1'b0;
`else
    wire init_cs_n, init_sck, init_mosi, init_done, init_fail;
    flash_qe_init #(.DIV(4)) u_init (
        .clk(clk), .rst_n(wake_done),
        .cs_n(init_cs_n), .sck(init_sck), .mosi(init_mosi), .miso(flash_in[1]),
        .done(init_done), .fail(init_fail)
    );
`endif

    wire cpu_rst_n = rst_n & init_done;

    // ------------------------------------------------------------------
    // tt_um_femto
    // ------------------------------------------------------------------
    wire [7:0] uo_out, uio_in, uio_out, uio_oe;
    wire       soc_sck      = uo_out[0];
    wire       soc_cs_f_n   = uo_out[1];
    wire       soc_cs_r_n   = uo_out[2];

    // ui_in[2] = RXD ; ui_in[3] = IRQ (sin usar)
    wire [7:0] ui_in_w = {4'b0000, 1'b0, uart_rx, 2'b00};

    tt_um_femto u_soc (
        .ui_in(ui_in_w), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
        .ena(1'b1), .clk(clk), .rst_n(cpu_rst_n)
    );

    assign uart_tx = uo_out[7];

    // ------------------------------------------------------------------
    // Offset del firmware en la flash: bit 22 de la direccion
    //   En 0x03 (1-bit): 8 ciclos cmd + A23 (ciclo 8) + A22 (ciclo 9, en IO0)
    //   En 0xEB (4-bit): 8 ciclos cmd + A23..A20 (ciclo 8, A22 en IO2)
    // ------------------------------------------------------------------
    reg       sck_prev = 1'b0;
    reg [3:0] fall_cnt = 4'd0;
    always @(posedge clk) begin
        sck_prev <= soc_sck;
        if (soc_cs_f_n)                                    fall_cnt <= 4'd0;
        else if (sck_prev & ~soc_sck && fall_cnt != 4'd15) fall_cnt <= fall_cnt + 4'd1;
    end
`ifdef FW_AT_ZERO
    wire force_a22 = 1'b0;
`elsif FPGA_FLASH_1BIT
    wire force_a22 = init_done & ~soc_cs_f_n & (fall_cnt == 4'd9);
`else
    wire force_a22 = init_done & ~soc_cs_f_n & (fall_cnt == 4'd8);
`endif

    // ------------------------------------------------------------------
    // Pines de la flash
    // ------------------------------------------------------------------
    wire [3:0] soc_io_o  = uio_out[3:0];
    wire [3:0] soc_io_oe = uio_oe[3:0];

    wire       f_cs_n = !wake_done ? 1'b1 : (init_done ? soc_cs_f_n : init_cs_n);
    wire       f_sck  = !wake_done ? wake_sck : (init_done ? soc_sck : init_sck);
`ifdef FPGA_FLASH_1BIT
    wire [3:0] f_o    = init_done ? (soc_io_o | {3'b000, force_a22})
                                  : 4'b1100;
`else
    wire [3:0] f_o    = init_done ? (soc_io_o | {1'b0, force_a22, 2'b00})
                                  : {2'b11, 1'b0, init_mosi};
`endif
    wire [3:0] f_oe   = init_done ? soc_io_oe : 4'b1101;

    assign flash_cs_n = f_cs_n;

    // SCK de la flash: pin dedicado CCLK, solo accesible por USRMCLK
    USRMCLK u_usrmclk (.USRMCLKI(f_sck), .USRMCLKTS(!wake_done ? 1'b0 : f_cs_n));

    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : g_io
            assign flash_io[i] = f_oe[i]      ? f_o[i]       : 1'bz;
            assign flash_in[i] = flash_io[i];
            assign ram_io[i]   = soc_io_oe[i] ? soc_io_o[i]  : 1'bz;
        end
    endgenerate

    // ------------------------------------------------------------------
    // SPI RAM externa: mismo SCK / datos que la flash, su propio CS#
    // ------------------------------------------------------------------
    assign ram_sck  = soc_sck;
    assign ram_cs_n = soc_cs_r_n;

    // Entrada del SoC: la flash si su CS# esta activo; si no, la RAM
    assign uio_in = {4'b0000, soc_cs_f_n ? ram_io : flash_io};

    // ------------------------------------------------------------------
    // LED (pin L2): refleja el bit LED de la CPU; parpadeo rapido si falla QE.
    // ------------------------------------------------------------------
    reg [21:0] blink = 22'd0;
    always @(posedge clk) blink <= blink + 22'd1;
    wire led_on = init_fail ? blink[21] : uo_out[6];
`ifdef LED_ACTIVE_HIGH
    assign led = led_on;
`else
    assign led = ~led_on;
`endif

    wire _unused = &{1'b0, uio_oe[7:4], uio_out[7:4], uo_out[5:3], init_cs_n, init_sck, init_mosi};

endmodule

`default_nettype wire
