/* verilator lint_off SYNCASYNCNET */
// Mini RAM y RAM de pila incluidas por defecto (tapeout 6x2). -DFEMTO_NO_MINI_STACK las quita (variante 4x2 con SPI RAM).
`ifndef FEMTO_NO_MINI_STACK
`ifndef FEMTO_MINI_STACK
`define FEMTO_MINI_STACK
`endif
`endif

module tt_um_femto(
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  // Register the reset on the negative edge of clock for safety.
  // This also allows the option of async reset in the design, which might be preferable in some cases
  
  reg resetn;
  /* verilator lint_on SYNCASYNCNET */
  always @(negedge clk) resetn <= rst_n;
  /* verilator lint_off UNDRIVEN */
	
	femto femto0( 
		.clk            (clk), 
		.resetn         (resetn), 
		.spi_sck        (uo_out[0]),
		.spi_cs_flash_n (uo_out[1]),
		.spi_cs_ram_n   (uo_out[2]),
		.LEDS           (uo_out[6]),
		.TXD            (uo_out[7]),
		.spi_io_o       (uio_out[3:0]),
		.spi_io_oe      (uio_oe[3:0]),
		.spi_io_i       (uio_in[3:0]),
		.RXD            (ui_in[2]),
		.interrupt_request (ui_in[3])
	);
	
	// uo_out[5:3] sin usar
	assign uo_out[5:3] = 3'b000;
	// uio[7:4] sin usar: entradas
	assign uio_out[7:4] = 4'h0;
	assign uio_oe[7:4]  = 4'h0;
	
	wire _unused = &{ena, uio_in[7:4], ui_in[7:4], ui_in[1:0], 1'b0};
	
/* verilator lint_on UNDRIVEN */
endmodule

// FEMTO_MINI_STACK (ACTIVO POR DEFECTO; FEMTO_NO_MINI_STACK lo desactiva): añade la mini RAM (0x0002_0000) y la RAM
// de pila (0x0003_0000), macros OpenRAM de 128 B. Con el tapeout 6x2 van en el chip junto al banco de registros de latches.
// NO se define en el tapeout (4x2: solo caben la macro del banco de registros y la lógica); sí en tests y FPGA.
module femto (
   input 	     clk,    // system clock 
   input 	     resetn, // reset button

   // bus SPI multi-drop (flash + RAM comparten SCK e IO0..IO3)
   output        spi_sck,
   output        spi_cs_flash_n,  // SPI flash chip select, active low
   output        spi_cs_ram_n,    // SPI RAM chip select, active low
   output [3:0]  spi_io_o,        // IO0 = MOSI, IO1 = MISO, IO2, IO3
   output [3:0]  spi_io_oe,       // 1 = el chip maneja el pin
   input  [3:0]  spi_io_i,

   output        wire LEDS,   // system LEDs
   input 	     RXD,    // UART receive
   output 	     TXD,    // UART transmit
   input         interrupt_request   // peticion de interrupcion (activa en alto)
);
   wire [31:0] mem_address;
   reg  [31:0] mem_rdata;
   wire mem_rstrb;
   wire  [31:0] mem_wdata;
   wire [3:0]  mem_wmask;

   wire mapped_spi_flash_rbusy;

   FemtoRV32 CPU(
      .clk(clk),
      .reset(resetn),		 
      .mem_addr(mem_address),
      .mem_rdata(mem_rdata),
      .mem_rstrb(mem_rstrb),
      .mem_wdata(mem_wdata),
      .mem_wmask(mem_wmask),
      .mem_rbusy(mapped_spi_flash_rbusy | spi_ram_rbusy),
      .mem_wbusy(spi_ram_wbusy),
      .interrupt_request(interrupt_request)
   );
   wire [31:0] RAM_rdata;
   wire  wr = |mem_wmask;
   wire  rd = mem_rstrb; 
   wire spi_ram_rbusy;
   wire spi_ram_wbusy;
   MappedSPIMultidrop mapped_spi_multidrop(
      .clk(clk),
      .reset(resetn),
      // flash
      .flash_rstrb(cs[0] & rd),
      .flash_word_address(mem_address[21:2]),
      .flash_rdata(RAM_rdata),
      .flash_rbusy(mapped_spi_flash_rbusy),
      // RAM
      .ram_rd(cs[6] & rd),
      .ram_wr(cs[6] & wr),
      .ram_word_address(mem_address[15:0]),
      .ram_wdata(mem_wdata[31:0]),
      .ram_rdata(dpram_dout),
      .ram_rbusy(spi_ram_rbusy),
      .ram_wbusy(spi_ram_wbusy),
      // pines SPI
      .spi_sck(spi_sck),
      .spi_cs_flash_n(spi_cs_flash_n),
      .spi_cs_ram_n(spi_cs_ram_n),
      .spi_io_o(spi_io_o),
      .spi_io_oe(spi_io_oe),
      .spi_io_i(spi_io_i)
   );

   wire [31:0] uart_dout;
   wire [31:0] dpram_dout;

`ifdef FEMTO_MINI_STACK
   // Mini RAM (0x0002_0000, 128 B: variables .data/.bss) y RAM de pila (0x0003_0000, 128 B).
   // Macros OpenRAM de 0 estados de espera: no aportan rbusy/wbusy.
   wire [31:0] mini_dout;
   wire [31:0] stack_dout;
   femto_miniram miniram (
      .clk(clk), .rd(cs[1] & rd), .wmask(cs[1] ? mem_wmask : 4'b0000),
      .word_addr(mem_address[6:2]), .wdata(mem_wdata), .rdata(mini_dout)
   );
   femto_stackram stackram (
      .clk(clk), .rd(cs[2] & rd), .wmask(cs[2] ? mem_wmask : 4'b0000),
      .word_addr(mem_address[6:2]), .wdata(mem_wdata), .rdata(stack_dout)
   );
`endif

  peripheral_uart #(
     .clk_freq(25000000),    // 27000000 for gowin
     .baud(115200)            // 57600 for gowin
   ) per_uart(
     .clk(clk), 
     .rst(!resetn), 
     .d_in(mem_wdata[7:0]), 
     .cs(cs[5]), 
     .addr(mem_address[4:0]), 
     .wr(wr), 
     .d_out(uart_dout), 
     .uart_tx(TXD), 
     .uart_rx(RXD), 
     .ledout(LEDS)
   ); 

  // ============== Chip_Select (Addres decoder) ======================== 
  // se hace con los 8 bits mas significativos de mem_addr
  // Se asigna el rango de la memoria de programa 0x00000000 - 0x003FFFFF
  // ====================================================================
  reg [6:0]cs;  // CHIP-SELECT
  always @*
  begin
      case (mem_address[31:16])	// direcciones - chip_select
        16'h0000: cs= 7'b0000001; 	//RAM
        16'h0040: cs= 7'b0100000; 	//uart
//        16'h0041: cs= 7'b0010000;	//gpio
//        16'h0042: cs= 7'b0001000;	//mult
//        16'h0044: cs= 7'b0000010;	//bin_to_bcd (slot libre: ahora mini RAM, ver abajo)
`ifdef FEMTO_MINI_STACK
        // Mini RAM y pila: 128 B cada una; fuera de esos 128 B no se selecciona nada (lee 0)
        16'h0002: cs= (mem_address[15:7] == 9'd0) ? 7'b0000010 : 7'b0000000;  //mini RAM
        16'h0003: cs= (mem_address[15:7] == 9'd0) ? 7'b0000100 : 7'b0000000;  //RAM de pila
`endif
        16'h0001: cs= 7'b1000000;   //dpRAM
        default: cs= 7'b0000001;
      endcase
  end
  // ============== MUX ========================  // se encarga de lecturas del RV32
  always @*
  begin
      case (cs)
        7'b1000000: mem_rdata = dpram_dout;
        7'b0100000: mem_rdata = uart_dout;
//        7'b0010000: mem_rdata = gpio_dout;
//        7'b0001000: mem_rdata = mult_dout;
`ifdef FEMTO_MINI_STACK
        7'b0000100: mem_rdata = stack_dout;
        7'b0000010: mem_rdata = mini_dout;
`endif
        7'b0000001: mem_rdata = RAM_rdata;
        default:    mem_rdata = 32'h00000000;
      endcase
  end
 // ============== MUX ========================  // 

`ifdef BENCH
   always @(posedge clk) begin
      if(cs[5] & wr ) begin
	 $write("%c", mem_wdata[7:0] );
	 $fflush(32'h8000_0001);
      end
   end
`endif

endmodule
