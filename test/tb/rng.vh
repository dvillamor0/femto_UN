// SPDX-License-Identifier: Apache-2.0
// rng.vh -- aleatorio determinista (xorshift32) para generar escenarios; se incluye DENTRO del modulo.
reg [31:0] rng_s = 32'h1;
function [31:0] rng_next; input dummy;
    begin
        rng_s = rng_s ^ (rng_s << 13);
        rng_s = rng_s ^ (rng_s >> 17);
        rng_s = rng_s ^ (rng_s << 5);
        rng_next = rng_s;
    end
endfunction
task rng_seed; input [31:0] s; begin rng_s = (s == 0) ? 32'h1 : (s ^ 32'h9E3779B9); end endtask
function integer rng_range; input integer lo; input integer hi;   // [lo, hi]
    reg [31:0] r;
    begin r = rng_next(0); rng_range = lo + (r % (hi - lo + 1)); end
endfunction
