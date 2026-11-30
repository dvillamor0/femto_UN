// SPDX-License-Identifier: Apache-2.0
// soc_tb.vh -- banco comun del SoC `femto` (se incluye DENTRO de `module femto_TB`).
// Jerarquia compatible con test_femto.gtkw:  femto_TB.uut = femto (CPU, per_uart, mapped_spi_multidrop ...).
// Modelos (con su procedencia en lib/models/README.md):
//   flash0 = spiflash     (PicoSoC, ISC)             QSPI 0xEB
//   ram0   = spiram_model (test/fpga/fpga_models.v)  SPI 0x03 / 0x02
//   umon   = uart_mon     (PicoSoC icebreaker_tb)    decodificador UART
//   smon   = spi_bus_mon  (propio)                   registro de transacciones del bus
real half_ns = 20.0;                       // 25 MHz por defecto (cambiar antes de boot para 24 / 27 MHz)
reg  clk = 1'b0;
always #(half_ns) clk = ~clk;
reg  resetn = 1'b0;
reg  RXD = 1'b1;
reg  irq = 1'b0;
wire TXD, LEDS;
wire spi_sck, cs_f_n, cs_r_n;
wire [3:0] spi_io_o, spi_io_oe;
tri0 [3:0] io;
assign io[0] = spi_io_oe[0] ? spi_io_o[0] : 1'bz;
assign io[1] = spi_io_oe[1] ? spi_io_o[1] : 1'bz;
assign io[2] = spi_io_oe[2] ? spi_io_o[2] : 1'bz;
assign io[3] = spi_io_oe[3] ? spi_io_o[3] : 1'bz;

femto uut (
    .clk(clk), .resetn(resetn),
    .spi_sck(spi_sck), .spi_cs_flash_n(cs_f_n), .spi_cs_ram_n(cs_r_n),
    .spi_io_o(spi_io_o), .spi_io_oe(spi_io_oe), .spi_io_i(io),
    .LEDS(LEDS), .RXD(RXD), .TXD(TXD), .interrupt_request(irq)
);
spiflash     flash0 (.csb(cs_f_n), .clk(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
spiram_model ram0   (.cs_n(cs_r_n), .sck(spi_sck), .io0(io[0]), .io1(io[1]), .io2(io[2]), .io3(io[3]));
uart_mon #(.ser_half_period(108)) umon (.clk(clk), .ser_tx(TXD));
spi_bus_mon  smon (.clk(clk), .sck(spi_sck), .cs_f_n(cs_f_n), .cs_r_n(cs_r_n), .io_o(spi_io_o), .io_oe(spi_io_oe));


// ---- constantes del SoC ----
localparam [31:0] UART_BASE = 32'h400000, RAM_BASE = 32'h10000, RAM_TOP = 32'h20000;
localparam CS_FLASH = 7'b0000001, CS_RAM = 7'b1000000, CS_UART = 7'b0100000;
localparam UART_CPB = 217;                 // ciclos por bit de src/uart.v con clk_freq=25 MHz, baud=115200
localparam FETCH_CYCLES_MIN = 108, FETCH_CYCLES_MAX = 125;   // 28 pulsos x 4 ciclos + CPU

integer cyc = 0;
always @(posedge clk) cyc <= cyc + 1;

// ---- LED ----
integer led_n = 0; realtime led_t [0:255]; reg led_v [0:255];
always @(LEDS) if (led_n < 256) begin led_t[led_n] = $realtime; led_v[led_n] = LEDS; led_n = led_n + 1; end
function integer led_ups; input dummy; integer i;
    begin led_ups = 0; for (i = 0; i < led_n; i = i + 1) if (led_v[i] === 1'b1) led_ups = led_ups + 1; end
endfunction

// ---- flanco de TXD (medicion de baudios) ----
integer txe_n = 0; realtime txe_t [0:255];
always @(TXD) if (txe_n < 256) begin txe_t[txe_n] = $realtime; txe_n = txe_n + 1; end

// ---- monitor del bus CPU (equivale a BusMonitor del cocotb) ----
integer ev_n = 0; reg mon_en = 0; integer mon_cyc = 0;
localparam MAXEV = 8192;
reg        ev_w [0:MAXEV-1];
reg [31:0] ev_addr [0:MAXEV-1];
reg [6:0]  ev_cs [0:MAXEV-1];
reg [3:0]  ev_wmask [0:MAXEV-1];
integer    ev_cyc [0:MAXEV-1];
reg [4:0]  ev_state [0:MAXEV-1];
always @(negedge clk) begin
    mon_cyc = mon_cyc + 1;
    if (mon_en && resetn === 1'b1 && ev_n < MAXEV) begin
        if (uut.mem_rstrb === 1'b1 || (|uut.mem_wmask) === 1'b1) begin
            ev_w[ev_n] = (|uut.mem_wmask); ev_addr[ev_n] = uut.mem_address; ev_cs[ev_n] = uut.cs;
            ev_wmask[ev_n] = uut.mem_wmask; ev_cyc[ev_n] = mon_cyc; ev_state[ev_n] = uut.CPU.state;
            ev_n = ev_n + 1;
        end
    end
end

// ---- acceso al estado interno ----
function [31:0] reg_get; input integer i;
    begin reg_get = (i == 0) ? 32'd0 : uut.CPU.regfile.u_sram.mem[i]; end
endfunction
task expect_reg; input integer i; input [31:0] exp; input [8*40-1:0] what;
    begin
        nchk = nchk + 1;
        if (reg_get(i) !== exp) begin nfail = nfail + 1; $display("  FAIL: %0s x%0d got=0x%08x exp=0x%08x", what, i, reg_get(i), exp); end
    end
endtask

// ---- memorias externas ----
task flash_clear; integer i; begin for (i = 0; i < pm_hi; i = i + 1) flash0.memory[i] = 8'h00; pm_hi = 0; pc = 0; end endtask
task flash_put; input integer a; input [7:0] b; begin flash0.memory[a] = b; if (a + 1 > pm_hi) pm_hi = a + 1; end endtask
function [31:0] ram_get_be; input integer a;
    begin ram_get_be = {ram0.mem[a], ram0.mem[a+1], ram0.mem[a+2], ram0.mem[a+3]}; end
endfunction
task ram_set_be; input integer a; input [31:0] v;
    begin ram0.mem[a] = v[31:24]; ram0.mem[a+1] = v[23:16]; ram0.mem[a+2] = v[15:8]; ram0.mem[a+3] = v[7:0]; end
endtask

// ---- arranque / ejecucion ----
task randomize_regs; input integer seed; integer i;
    begin rng_seed(seed); for (i = 0; i < 32; i = i + 1) uut.CPU.regfile.u_sram.mem[i] = rng_next(0); end
endtask
task soc_boot; input integer seed; input integer rnd;
    begin
        resetn = 1'b0; RXD = 1'b1; cyc = 0;
        if (rnd) randomize_regs(seed);
        repeat (12) @(posedge clk);
        @(negedge clk); resetn = 1'b1; mon_cyc = 0;
    end
endtask
task run_cycles; input integer n; begin repeat (n) @(posedge clk); end endtask

// espera a que la CPU este buscando/ejecutando la instruccion de halt (PC==halt y state FETCH/WAIT_INSTR/READ_REGS)
task run_to_halt; input [31:0] halt; input integer maxc;
    integer used; reg ok;
    begin
        ok = 0; used = 0;
        while (!ok && used < maxc) begin
            @(posedge clk); used = used + 1;
            if (uut.CPU.PC === halt[23:0] && (uut.CPU.state === 5'b00001 || uut.CPU.state === 5'b00010 || uut.CPU.state === 5'b00100)) ok = 1;
        end
        check(ok, "timeout: la CPU no alcanzo el halt");
        run_cycles(40);
    end
endtask

// ---- UART: busqueda de texto en lo recibido por el monitor ----
function uart_has; input [8*48-1:0] pat;
    integer len, i, j; reg match;
    begin
        len = 0;
        for (i = 0; i < 48; i = i + 1) if (pat[8*i +: 8] != 0) len = i + 1;
        uart_has = 0;
        for (i = 0; i + len <= umon.n && i < 4096; i = i + 1) begin
            match = 1;
            for (j = 0; j < len; j = j + 1) if (umon.bytes[i + j] !== pat[8*(len-1-j) +: 8]) match = 0;
            if (match) uart_has = 1;
        end
    end
endfunction
function integer uart_count_char; input [7:0] c; integer i;
    begin uart_count_char = 0; for (i = 0; i < umon.n && i < 4096; i = i + 1) if (umon.bytes[i] === c) uart_count_char = uart_count_char + 1; end
endfunction
// espera (hasta maxc ciclos) a que aparezca `pat`; devuelve ciclos usados o -1
task wait_uart; input [8*48-1:0] pat; input integer maxc; output integer used;
    integer k; reg ok;
    begin
        ok = 0; k = 0;
        while (!ok && k < maxc) begin
            @(posedge clk); k = k + 1;
            if ((k % 16) == 0 || k == maxc) ok = uart_has(pat);
        end
        used = ok ? k : -1;
    end
endtask
task wait_uart_lines; input integer nl; input integer maxc; output integer used;
    integer k; reg ok;
    begin
        ok = 0; k = 0;
        while (!ok && k < maxc) begin
            @(posedge clk); k = k + 1;
            if ((k % 16) == 0 || k == maxc) ok = (uart_count_char(8'h0A) >= nl);
        end
        used = ok ? k : -1;
    end
endtask
task uart_dump; integer i;
    begin $write("  UART[%0d]: ", umon.n); for (i = 0; i < umon.n && i < 64; i = i + 1) $write("%c", umon.bytes[i]); $write("\n"); end
endtask
function [8*64-1:0] uart_text; input dummy; integer i;
    begin uart_text = 0; for (i = 0; i < umon.n && i < 64; i = i + 1) uart_text = {uart_text[8*63-1:0], umon.bytes[i]}; end
endfunction
// numero hexadecimal tras '=' en la primera linea completa recibida (p. ej. "MEM=00\n")
function [31:0] uart_hex_after_eq; input dummy; integer i, st; reg [31:0] v; reg [7:0] c;
    begin
        v = 0; st = 0;
        for (i = 0; i < umon.n && i < 4096; i = i + 1) begin
            c = umon.bytes[i];
            if (st == 0 && c == "=") st = 1;
            else if (st == 1) begin
                if (c >= "0" && c <= "9") v = (v << 4) | (c - "0");
                else if (c >= "A" && c <= "F") v = (v << 4) | (c - "A" + 10);
                else st = 2;
            end
        end
        uart_hex_after_eq = v;
    end
endfunction

// ---- UART desde el "PC": transmite `val` por RXD con bit de `cpb` ciclos (fraccionario) ----
task pc_send_byte; input [7:0] val; input real cpb; input integer stop_bit;
    integer k; real t, tprev; integer n;
    begin
        t = 0.0;
        for (k = 0; k < 10; k = k + 1) begin
            if (k == 0) RXD = 1'b0; else if (k == 9) RXD = stop_bit[0]; else RXD = val[k-1];
            tprev = t; t = t + cpb;
            n = $rtoi(t + 0.5) - $rtoi(tprev + 0.5); if (n < 1) n = 1;
            repeat (n) @(posedge clk);
        end
        RXD = 1'b1;
    end
endtask

// ---- programas del SoC ----
// SAC_NOP=1 reproduce el NOP sacrificial de la direccion 0 (DEF-R1 del silicio f15fccd); con el
// controlador MappedSPIMultidrop actual NO hace falta: la instruccion de la direccion 0 se ejecuta.
localparam SAC_NOP = 0;
integer halt_a;
task new_prog; begin flash_clear; org(0); if (SAC_NOP) emit(NOP); end endtask
task end_prog; begin emit_halt(halt_a); end endtask
task boot_run; input integer maxc;            // arranca (regs aleatorios) y espera el halt
    begin soc_boot(1, 1); run_to_halt(halt_a, maxc); end
endtask
function [6:0] ev_cs_of; input [31:0] a; integer i;       // cs del primer acceso de DATOS a la direccion a
    begin
        ev_cs_of = 0;
        for (i = ev_n - 1; i >= 0; i = i - 1) if (ev_state[i] !== 5'b00001 && ev_addr[i] === a) ev_cs_of = ev_cs[i];
    end
endfunction

task irq_pulse; begin @(negedge clk); irq = 1'b1; @(negedge clk); irq = 1'b0; end endtask
