// SPDX-License-Identifier: Apache-2.0
// PRUEBAS UNITARIAS de src/perip_uart.v + src/uart.v (UART refactorizada: CLKS_PER_BIT = (f + baud/2)/baud = 217 con 25 MHz,
// maquinas TX/RX de 2 bits, tx_wr por NIVEL de uart_ctrl[3], rx_ack = uart_ctrl[0] limpia rx_avail y rx_error).
// Mapa (addr = mem_address[4:0]): 0x08 dato TX / RX | 0x10 control (b0 rx_ack, b2 LED, b3 tx_wr) / estado (b9 tx_busy, b8 rx_avail, b7 rx_error).
// Port de test_unit_uart.py actualizado a la UART nueva.   make unit_uart
`timescale 1ns/1ps
`define LEVEL "unit_uart"
`define WATCHDOG_NS 200000000
`define DUMP_SCOPE $dumpvars(0, femto_TB);
module femto_TB;
`include "tb_common.vh"
localparam integer CLK_FREQ = 25000000, BAUD = 115200, CPB = (CLK_FREQ + BAUD / 2) / BAUD;     // 217
localparam real IDEAL_CPB = CLK_FREQ / 115200.0;                                               // 217.014
localparam [4:0] DATA = 5'h08, CTRL = 5'h10;
reg clk = 0; always #20 clk = ~clk;
reg rst = 1, cs = 0, wr = 0, uart_rx = 1; reg [4:0] addr = 0; reg [7:0] d_in = 0;
wire [31:0] d_out; wire uart_tx, ledout;
peripheral_uart #(.clk_freq(CLK_FREQ), .baud(BAUD)) uut (.clk(clk), .rst(rst), .d_in(d_in), .cs(cs), .addr(addr), .wr(wr),
    .d_out(d_out), .uart_tx(uart_tx), .uart_rx(uart_rx), .ledout(ledout));
integer ntxfall = 0; always @(uut.uart0.tx_state) if (uut.uart0.tx_state === 2'b01) ntxfall = ntxfall + 1;   // tramas iniciadas (START)

reg [31:0] rd_val; reg lev [0:3000]; integer edges [0:15]; integer nedges;

task setup; begin
    rst = 1; cs = 0; wr = 0; addr = 0; d_in = 0; uart_rx = 1;
    repeat (5) @(posedge clk); @(negedge clk); rst = 0; repeat (3) @(posedge clk);
end endtask
task bus_write; input [4:0] a; input [7:0] v; begin
    @(posedge clk); cs <= 1; addr <= a; d_in <= v; wr <= 1;
    @(posedge clk); cs <= 0; wr <= 0;
end endtask
task bus_read; input [4:0] a; begin
    @(posedge clk); cs <= 1; addr <= a; wr <= 0;
    @(negedge clk); rd_val = d_out;
    @(posedge clk); cs <= 0;
end endtask
task send_byte; input [7:0] v; begin bus_write(DATA, v); bus_write(CTRL, 8'h08); bus_write(CTRL, 8'h00); end endtask
// espera el bit de inicio y registra 2600 niveles de uart_tx (lev[0] = muestra en la deteccion) y los flancos
task capture_frame; integer n, k; reg prev; begin
    n = 0; while (uart_tx === 1'b1 && n < 6000) begin @(posedge clk); n = n + 1; end
    check(n < 6000, "no aparecio bit de inicio");
    nedges = 0; prev = 0; lev[0] = uart_tx;
    for (k = 1; k <= 2600; k = k + 1) begin
        @(posedge clk); lev[k] = uart_tx;
        if (lev[k] !== prev) begin if (nedges < 16) begin edges[nedges] = k; nedges = nedges + 1; end prev = lev[k]; end
    end
end endtask
function decode_bit; input integer i; begin decode_bit = lev[$rtoi(CPB * (i + 0.5))]; end endfunction
task send_rx_bits; input [7:0] v; input integer cpb_i; input stop; integer k; begin
    for (k = 0; k < 10; k = k + 1) begin
        uart_rx <= (k == 0) ? 1'b0 : (k == 9) ? stop : v[k-1];
        repeat (cpb_i) @(posedge clk);
    end
    uart_rx <= 1'b1;
end endtask
task send_rx_ideal; input [7:0] v; real t, tp; integer k, n; begin       // emisor ideal de 115200 con el reloj de 25 MHz
    t = 0.0;
    for (k = 0; k < 10; k = k + 1) begin
        uart_rx <= (k == 0) ? 1'b0 : (k == 9) ? 1'b1 : v[k-1];
        tp = t; t = t + IDEAL_CPB; n = $rtoi(t + 0.5) - $rtoi(tp + 0.5);
        repeat (n) @(posedge clk);
    end
    uart_rx <= 1'b1;
end endtask

task t_reset; begin setup; check(uart_tx === 1'b1, "uart_tx en reposo = 1"); bus_read(CTRL); check_eq(rd_val, 0, "estado tras reset"); check(ledout === 1'b0, "LED = 0"); end endtask
task t_regmap; begin
    setup; bus_write(CTRL, 8'h04); repeat (4) @(posedge clk); check(ledout === 1'b1, "LED no encendio");
    bus_write(CTRL, 8'h00); repeat (4) @(posedge clk); check(ledout === 1'b0, "LED no apago");
    bus_read(5'h00); check_eq(rd_val, 0, "offset 0x00"); bus_read(5'h18); check_eq(rd_val, 0, "offset 0x18");
end endtask
task t_txframe; integer q, kk; reg [7:0] vals [0:4]; reg [7:0] got; begin
    setup; vals[0] = 8'h55; vals[1] = 8'hA3; vals[2] = 8'h00; vals[3] = 8'hFF; vals[4] = 8'h41;
    for (q = 0; q < 5; q = q + 1) begin
        send_byte(vals[q]); capture_frame; got = 0;
        for (kk = 0; kk < 8; kk = kk + 1) got[kk] = decode_bit(kk + 1);
        check(decode_bit(0) === 1'b0 && decode_bit(9) === 1'b1, "bit de inicio/parada incorrectos");
        check_idx(q, got, vals[q], "byte transmitido");
        repeat (400) @(posedge clk);
    end
end endtask
task t_txbaud; integer w, sum; real cpb, err; begin
    setup; send_byte(8'h55); capture_frame; sum = 0;
    for (w = 1; w < nedges && w <= 8; w = w + 1) sum = sum + edges[w] - edges[w-1];
    cpb = sum * 1.0 / (w - 1); err = 100.0 * (cpb - IDEAL_CPB) / IDEAL_CPB;
    $display("  info: ciclos/bit medidos = %0.1f (ideal %0.1f) error de baud = %+0.2f %%", cpb, IDEAL_CPB, -err);
    check(err <= 3.0 && err >= -3.0, "ciclos/bit fuera de +-3 %");
    check_eq(sum / (w - 1), CPB, "ciclos/bit = CLKS_PER_BIT");
end endtask
task t_txbusy; begin
    setup; send_byte(8'h31); repeat (5) @(posedge clk); bus_read(CTRL); check((rd_val & 32'h200) != 0, "tx_busy deberia estar activo");
    bus_write(DATA, 8'h32); bus_write(CTRL, 8'h08); bus_write(CTRL, 8'h00);
    capture_frame; repeat (3000) @(posedge clk); bus_read(CTRL); check((rd_val & 32'h200) == 0, "tx_busy no bajo");
    check_eq(ntxfall, 1, "tramas transmitidas (la escritura con TX ocupado se ignora)");
end endtask
task t_txwr_level; begin      // NUEVO: tx_wr es un NIVEL; si el firmware no lo baja, la UART retransmite al quedar libre
    setup; bus_write(DATA, 8'h5A); bus_write(CTRL, 8'h08); repeat (2 * 10 * CPB + 200) @(posedge clk);
    check(ntxfall >= 2, "con tx_wr mantenido en 1 deberia retransmitir (nivel, no pulso)");
    bus_write(CTRL, 8'h00); repeat (12 * CPB) @(posedge clk); bus_read(CTRL); check((rd_val & 32'h200) == 0, "tx_busy tras bajar tx_wr");
end endtask
task t_rx_own; begin
    setup; send_rx_bits(8'hA7, CPB, 1); repeat (400) @(posedge clk);
    bus_read(CTRL); check((rd_val & 32'h100) != 0, "rx_avail no se activo");
    bus_read(DATA); check_eq(rd_val, 8'hA7, "dato recibido");
    bus_write(CTRL, 8'h01); bus_write(CTRL, 8'h00); repeat (4) @(posedge clk);
    bus_read(CTRL); check((rd_val & 32'h100) == 0, "rx_ack no limpio rx_avail");
end endtask
task t_rx_ideal; integer ok, q; reg [7:0] vals [0:4]; begin
    setup; ok = 0; vals[0] = 8'h55; vals[1] = 8'hA7; vals[2] = 8'h3C; vals[3] = 8'hFF; vals[4] = 8'h00;
    for (q = 0; q < 5; q = q + 1) begin
        send_rx_ideal(vals[q]); repeat (400) @(posedge clk);
        bus_read(CTRL); if ((rd_val & 32'h100) && !(rd_val & 32'h80)) begin bus_read(DATA); if (rd_val[7:0] == vals[q]) ok = ok + 1; end
        bus_write(CTRL, 8'h01); bus_write(CTRL, 8'h00); repeat (300) @(posedge clk);
    end
    check_eq(ok, 5, "bytes recibidos correctamente a 115200 nominal");
end endtask
task t_rx_framing; begin
    setup; send_rx_bits(8'h5A, CPB, 1'b0); repeat (400) @(posedge clk);
    bus_read(CTRL); check((rd_val & 32'h80) != 0, "rx_error no se activo"); check((rd_val & 32'h100) == 0, "rx_avail no debe activarse con stop=0");
end endtask
task t_rx_err_ack; begin      // NUEVO: rx_ack tambien limpia rx_error
    setup; send_rx_bits(8'h5A, CPB, 1'b0); repeat (400) @(posedge clk);
    bus_write(CTRL, 8'h01); bus_write(CTRL, 8'h00); repeat (4) @(posedge clk);
    bus_read(CTRL); check((rd_val & 32'h80) == 0, "rx_ack no limpio rx_error");
end endtask
task t_rx_b2b; begin
    setup; send_rx_bits(8'h11, CPB, 1); @(posedge clk); send_rx_bits(8'h22, CPB, 1); repeat (500) @(posedge clk);
    bus_read(CTRL); $display("  info: estado=0x%03x", rd_val); check((rd_val & 32'h80) == 0, "rx_error en tramas consecutivas validas");
    bus_read(DATA); check_eq(rd_val, 8'h22, "se esperaba el 2o byte (0x22)");
end endtask

task dispatch; input integer n;
    case (n)
        `T(1,  "reset_state",                    t_reset)
        `T(2,  "register_map_and_led",           t_regmap)
        `T(3,  "tx_frame_format",                t_txframe)
        `T(4,  "tx_baud_rate_vs_spec",           t_txbaud)
        `T(5,  "tx_busy_and_ignored_write",      t_txbusy)
        `T(6,  "tx_wr_level_retransmits",        t_txwr_level)
        `T(7,  "rx_at_own_timebase",             t_rx_own)
        `T(8,  "rx_from_ideal_115200_sender",    t_rx_ideal)
        `T(9,  "rx_framing_error",               t_rx_framing)
        `T(10, "rx_ack_clears_framing_error",    t_rx_err_ack)
        `T(11, "rx_back_to_back_frames",         t_rx_b2b)
    endcase
endtask
initial tb_main(11);
endmodule
