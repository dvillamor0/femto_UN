// SPDX-License-Identifier: Apache-2.0
// fst_dump.v -- volcado de formas de onda para los niveles cuyo DUT es un modulo suelto (sin banco Verilog propio).
// Se compila con -DTOP=<modulo raiz> y se ejecuta con  vvp ... -fst +FST=<archivo.fst>
`timescale 1ns/1ps
module fst_dump;
    reg [8*256-1:0] p;
    initial if ($value$plusargs("FST=%s", p)) begin
        $dumpfile(p);
        $dumpvars(0, `TOP);
    end
endmodule
