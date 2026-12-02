// tb_ram.v -- banco de pruebas de mini RAM y RAM de pila (sel=0 mini, sel=1 pila)
module tb_ram (
    input  wire        clk,
    input  wire        sel,
    input  wire        rd,
    input  wire [3:0]  wmask,
    input  wire [4:0]  word_addr,
    input  wire [31:0] wdata,
    output wire [31:0] rdata
);
    wire [31:0] mini_r, stack_r;
    femto_miniram  u_mini  (.clk(clk), .rd(rd & ~sel), .wmask(sel ? 4'b0 : wmask),
                            .word_addr(word_addr), .wdata(wdata), .rdata(mini_r));
    femto_stackram u_stack (.clk(clk), .rd(rd &  sel), .wmask(sel ? wmask : 4'b0),
                            .word_addr(word_addr), .wdata(wdata), .rdata(stack_r));
    assign rdata = sel ? stack_r : mini_r;
endmodule
