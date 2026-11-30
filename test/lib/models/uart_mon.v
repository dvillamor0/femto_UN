/*
 *  Monitor/decodificador UART 8N1 para simulacion.
 *
 *  Basado en el decodificador serie del testbench de PicoSoC:
 *    https://github.com/YosysHQ/picorv32/blob/main/picosoc/icebreaker_tb.v  (bloque "always" de ser_tx)
 *  Licencia del origen: ISC (https://github.com/YosysHQ/picorv32/blob/main/COPYING)
 *
 *  PicoSoC - A simple example SoC using PicoRV32
 *
 *  Copyright (C) 2017  Claire Xenia Wolf <claire@yosyshq.com>
 *
 *  Permission to use, copy, modify, and/or distribute this software for any
 *  purpose with or without fee is hereby granted, provided that the above
 *  copyright notice and this permission notice appear in all copies.
 *
 *  THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
 *  WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
 *  MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
 *  ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
 *  WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
 *  ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
 *  OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
 *
 *  MODIFICACIONES para femto_UN (la logica de muestreo es la del original):
 *    - el decodificador se envuelve en un modulo con parametro ser_half_period
 *      (original: localparam = 53 para 12 MHz / 115200; aqui 108 para 25 MHz / 115200,
 *       la UART de src/uart.v usa 217 ciclos por bit);
 *    - cada byte recibido se guarda en bytes[] (n = cantidad) y se registra el instante
 *      del bit de inicio en t_start[];
 *    - se muestrea el bit de parada: si vale 0 se incrementa nerr;
 *    - el $display del original solo se emite con verbose = 1.
 */

`timescale 1 ns / 1 ps

module uart_mon #(
	parameter integer ser_half_period = 108,
	parameter integer verbose = 0
)(
	input clk,
	input ser_tx
);
	reg [7:0] buffer;
	reg [7:0] bytes [0:4095];
	realtime  t_start [0:4095];
	integer   n    = 0;
	integer   nerr = 0;

	always begin
		@(negedge ser_tx);
		t_start[n % 4096] = $realtime;

		repeat (ser_half_period) @(posedge clk);

		repeat (8) begin
			repeat (ser_half_period) @(posedge clk);
			repeat (ser_half_period) @(posedge clk);
			buffer = {ser_tx, buffer[7:1]};
		end

		repeat (ser_half_period) @(posedge clk);
		repeat (ser_half_period) @(posedge clk);
		if (ser_tx !== 1'b1) nerr = nerr + 1;      // bit de parada invalido

		bytes[n % 4096] = buffer;
		n = n + 1;

		if (verbose) begin
			if (buffer < 32 || buffer >= 127)
				$display("Serial data: %d", buffer);
			else
				$display("Serial data: '%c'", buffer);
		end
	end
endmodule
