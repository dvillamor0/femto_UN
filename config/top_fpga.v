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
// Defines:  FPGA_FLASH_1BIT, FW_AT_ZERO, LED_ACTIVE_HIGH, FPGA_DEBUG, SIM.

`default_nettype none

module top_fpga (
    input  wire       clk,          // oscilador de 25 MHz (P3)
    input  wire       rst_n,        // pulsador / pin de reset, activo en bajo (K18)
    input  wire       irq, 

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

    // ui_in[2] = RXD ; ui_in[3] = IRQ
    wire [7:0] ui_in_w = {4'b0000, irq, uart_rx, 2'b00};

    tt_um_femto u_soc (
        .ui_in(ui_in_w), .uo_out(uo_out), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
        .ena(1'b1), .clk(clk), .rst_n(cpu_rst_n)
    );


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
    // Diagnostico (-DFPGA_DEBUG, `make fpga-prog FPGA_DEBUG=1`): baliza por la UART generada
    // en la propia FPGA, INDEPENDIENTE de la CPU y del firmware.  Cada ~335 ms envia
    //     D<S> <WWWWWWWW> <CCCC>\r\n
    //   S = bit0 init_done | bit1 init_fail | bit2 ya se leyo el 1er word de la flash
    //   W = primer word de 32 bits que la flash entrego a la CPU (bytes en orden de la flash;
    //       con el firmware de este repo debe ser 13000000 = nop en la direccion 0)
    //   C = numero de lecturas de flash (CS# a 0) desde el arranque; si crece, la CPU ejecuta
    // Si ves la baliza: el pin uart_tx y el baudio estan bien.  Si NO ves nada: prueba UART_SWAP=1.
    // ------------------------------------------------------------------
`ifdef FPGA_DEBUG
    reg [5:0]  d_rc = 6'd0;          // flancos de subida de SCK en la lectura en curso
    reg [31:0] d_fw = 32'd0;         // primer word entregado por la flash
    reg        d_ok = 1'b0;
    reg [15:0] d_cnt = 16'd0;        // lecturas de flash
    reg        d_csp = 1'b1;
    always @(posedge clk) begin
        d_csp <= soc_cs_f_n;
        if (d_csp & ~soc_cs_f_n) d_cnt <= d_cnt + 16'd1;
        if (soc_cs_f_n) d_rc <= 6'd0;
        else if (soc_sck & ~sck_prev) begin
            if (d_rc != 6'd63) d_rc <= d_rc + 6'd1;
`ifdef FPGA_FLASH_1BIT
            // 0x03: 8 cmd + 24 dir = 32 flancos; luego 32 bits de dato en flash_in[1]
            if (!d_ok && d_rc >= 6'd32 && d_rc <= 6'd63) begin
                d_fw <= {d_fw[30:0], flash_in[1]};
                if (d_rc == 6'd63) d_ok <= 1'b1;
            end
`else
            // 0xEB: 8 cmd + 6 dir + 2 modo + 4 dummy = 20 flancos; luego 8 nibbles de dato
            if (!d_ok && d_rc >= 6'd20 && d_rc <= 6'd27) begin
                d_fw <= {d_fw[27:0], flash_in};
                if (d_rc == 6'd27) d_ok <= 1'b1;
            end
`endif
        end
    end

`ifdef SIM
    localparam DBG_BITS = 17;        // simulacion: baliza cada ~5 ms
`else
    localparam DBG_BITS = 23;        // 2^23 ciclos = ~335 ms
`endif
    reg [DBG_BITS-1:0] d_t = 0;
    always @(posedge clk) d_t <= d_t + 1'b1;
    reg [4:0]  d_idx = 5'd18;        // >= 18: inactivo
    reg        d_busy = 1'b0;
    reg [7:0]  d_bc = 8'd0;
    reg [3:0]  d_nb = 4'd0;
    reg [9:0]  d_sh = 10'h3FF;
    reg [3:0]  d_s;  reg [31:0] d_w;  reg [15:0] d_c;
    wire [3:0] d_nib = (d_idx == 5'd1)  ? d_s :
                       (d_idx <= 5'd10) ? d_w[4*(10 - d_idx) +: 4] :
                                          d_c[4*(15 - d_idx) +: 4];
    wire [7:0] d_hex = (d_nib < 4'd10) ? (8'h30 + d_nib) : (8'h37 + d_nib);
    wire [7:0] d_ch  = (d_idx == 5'd0)  ? 8'h44 :                 // 'D'
                       (d_idx == 5'd2 || d_idx == 5'd11) ? 8'h20 : // ' '
                       (d_idx == 5'd16) ? 8'h0D :
                       (d_idx == 5'd17) ? 8'h0A : d_hex;
    always @(posedge clk) begin
        if (d_t == 0 && d_idx >= 5'd18 && !d_busy) begin
            d_idx <= 5'd0;
            d_s <= {1'b0, d_ok, init_fail, init_done};
            d_w <= d_fw;  d_c <= d_cnt;
        end else if (d_idx < 5'd18 && !d_busy) begin
            d_sh <= {1'b1, d_ch, 1'b0};  d_nb <= 4'd10;  d_bc <= 8'd0;
            d_busy <= 1'b1;  d_idx <= d_idx + 5'd1;
        end else if (d_busy) begin
            if (d_bc == 8'd216) begin      // 25 MHz / 115200 = 217 ciclos por bit
                d_bc <= 8'd0;  d_sh <= {1'b1, d_sh[9:1]};  d_nb <= d_nb - 4'd1;
                if (d_nb == 4'd1) d_busy <= 1'b0;
            end else d_bc <= d_bc + 8'd1;
        end
    end
    assign uart_tx = uo_out[7] & d_sh[0];
`else
    assign uart_tx = uo_out[7];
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
`ifdef FPGA_DEBUG
    // lento hasta que la flash entrega su primer word; despues sigue al bit LED de la CPU
    wire led_on = init_fail ? blink[21] : (d_ok ? uo_out[6] : d_t[DBG_BITS-1]);
`else
    wire led_on = init_fail ? blink[21] : uo_out[6];
`endif
`ifdef LED_ACTIVE_HIGH
    assign led = led_on;
`else
    assign led = ~led_on;
`endif

    wire _unused = &{1'b0, uio_oe[7:4], uio_out[7:4], uo_out[5:3], init_cs_n, init_sck, init_mosi};

endmodule

`default_nettype wire
