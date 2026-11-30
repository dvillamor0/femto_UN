// SPDX-License-Identifier: Apache-2.0
// tb_common.vh -- infraestructura de pruebas en Verilog nativo (se incluye DENTRO de `module femto_TB`).
//   * check / check_eq / fail  : contadores de comprobaciones
//   * `T(n, "nombre", tarea)   : entrada del despachador (case) de cada TB
//   * ejecucion: vvp x.vvp -fst +T=<n> +FST=<ruta.fst>     (+LIST lista las pruebas; +T=0 = todas)
//   * cada prueba imprime una linea  RESULT|<nivel>|<n>|<nombre>|PASS/FAIL|<checks>|<fallos>|<ns>
integer nchk = 0, nfail = 0, sel_test = 0, listing_mode = 0, cur_n = 0;
reg [8*64-1:0]  cur_name = "";
reg [8*256-1:0] fst_path;
realtime        t_test0;

task check; input c; input [8*96-1:0] msg;
    begin
        nchk = nchk + 1;
        if (c !== 1'b1) begin nfail = nfail + 1; $display("  FAIL: %0s", msg); end
    end
endtask

task check_eq; input [31:0] got; input [31:0] exp; input [8*80-1:0] msg;
    begin
        nchk = nchk + 1;
        if (got !== exp) begin nfail = nfail + 1; $display("  FAIL: %0s: got=0x%08x exp=0x%08x", msg, got, exp); end
    end
endtask

task check_idx; input integer idx; input [31:0] got; input [31:0] exp; input [8*80-1:0] msg;
    begin
        nchk = nchk + 1;
        if (got !== exp) begin nfail = nfail + 1; $display("  FAIL: %0s #%0d: got=0x%08x exp=0x%08x", msg, idx, got, exp); end
    end
endtask

task fail; input [8*96-1:0] msg;
    begin nchk = nchk + 1; nfail = nfail + 1; $display("  FAIL: %0s", msg); end
endtask

task info; input [8*96-1:0] msg; input [31:0] v;
    begin $display("  info: %0s = %0d (0x%0x)", msg, v, v); end
endtask

`define T(N, NAME, TASK) N: begin cur_name = NAME; if (listing_mode) $display("%0d %0s", N, NAME); else begin TASK; end end

task run_test; input integer n;
    begin
        nchk = 0; nfail = 0; cur_n = n; t_test0 = $realtime;
        dispatch(n);
        $display("RESULT|%0s|%0d|%0s|%0s|%0d|%0d|%0t", `LEVEL, n, cur_name,
                 (nfail == 0 && nchk > 0) ? "PASS" : "FAIL", nchk, nfail, $realtime - t_test0);
    end
endtask

// ---- arranque comun: llamar desde un initial al inicio de cada TB ----
task tb_start;
    begin
        listing_mode = $test$plusargs("LIST");
        if (!$value$plusargs("T=%d", sel_test)) sel_test = 0;
        if (!$value$plusargs("FST=%s", fst_path)) fst_path = "femto_TB.fst";
        if (!listing_mode) begin
            $dumpfile(fst_path);
            `DUMP_SCOPE
        end
    end
endtask

task tb_main; input integer ntests;
    integer k;
    begin
        tb_start;
        if (listing_mode) begin for (k = 1; k <= ntests; k = k + 1) dispatch(k); end
        else if (sel_test == 0) begin for (k = 1; k <= ntests; k = k + 1) run_test(k); end
        else run_test(sel_test);
        $finish;
    end
endtask

// ---- vigilante: una prueba que no termina se marca como FALLO ----
initial begin : watchdog
    #(`WATCHDOG_NS);
    $display("  FAIL: TIMEOUT de simulacion (%0d ns)", `WATCHDOG_NS);
    $display("RESULT|%0s|%0d|%0s|FAIL|%0d|%0d|TIMEOUT", `LEVEL, cur_n, cur_name, nchk, nfail + 1);
    $finish;
end

// ---- aleatorio determinista (xorshift32) ----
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
