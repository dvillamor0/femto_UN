// femto_miniram.v
// Mini RAM (variables principales: .data/.bss): una macro OpenRAM sky130_sram_miniram_32x32 (32 palabras x 32 bits = 128 bytes) con escritura por byte.
// Se conecta al bus del SoC como periferico de 0 estados de espera:
//   lectura : rd=1 en el ciclo N (mem_rstrb) -> la macro muestrea direccion en el flanco que
//             cierra N y entrega el dato a mitad del ciclo N+1; el nucleo lo captura al final
//             de N+1 (estado WAIT_ALU_OR_MEM) sin necesitar rbusy. Camino critico: dout ->
//             LOAD_data -> din del banco de registros en MEDIO ciclo (revisar en STA).
//   escritura: wmask != 0 en un ciclo -> escribe los bytes marcados.
// Nunca hay rbusy/wbusy.
module femto_miniram (
    input  wire        clk,
    input  wire        rd,          // cs & mem_rstrb
    input  wire [3:0]  wmask,       // cs & mem_wmask
    input  wire [4:0]  word_addr,   // mem_addr[6:2]
    input  wire [31:0] wdata,
    output wire [31:0] rdata
);
    wire        wr   = |wmask;
    wire        csb  = ~(rd | wr);
    wire [32:0] dout;

    sky130_sram_miniram_32x32 u_sram (
        // vccd1/vssd1 sin conectar a proposito: los cablea la PDN (PDN_MACRO_CONNECTIONS en config.json).
        // Atarlos a constantes en el RTL da PORTSHORT en el lint de TT (son inout en la macro).
        .clk0       (clk),
        .csb0       (csb),
        .web0       (~wr),
        .wmask0     (wmask),
        .spare_wen0 (1'b0),
        .addr0      (word_addr),
        .din0       ({1'b0, wdata}),
        .dout0      (dout)
    );
    assign rdata = dout[31:0];
endmodule
