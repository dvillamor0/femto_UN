// SPDX-License-Identifier: Apache-2.0
// spi_bus_mon.v -- observador pasivo del bus SPI multi-drop de femto (codigo propio de femto_UN).
// Registra cada transaccion vista en los pines del MAESTRO (spi_sck, cs_n, spi_io_o/oe) sin tocar los
// modelos de memoria (spiflash.v de PicoSoC y spiram_model de fpga_models.v se usan tal cual).
//   flash (QSPI 0xEB): 8 ciclos opcode | 6 direccion | 2 modo | 4 dummy | 8 datos = 28 pulsos
//   RAM   (SPI 0x03/0x02): 8 cmd | 8 (=0) | 16 direccion | 32 dato = 64 pulsos
`timescale 1ns/1ps
module spi_bus_mon (
    input        clk,
    input        sck,
    input        cs_f_n,
    input        cs_r_n,
    input  [3:0] io_o,       // valor que maneja el maestro
    input  [3:0] io_oe
);
    localparam MAXT = 4096;
    // ---- flash ----
    integer      nf = 0;
    reg [7:0]    fl_cmd   [0:MAXT-1];
    reg [23:0]   fl_addr  [0:MAXT-1];
    reg [7:0]    fl_mode  [0:MAXT-1];
    integer      fl_nrise [0:MAXT-1];
    // ---- RAM ----
    integer      nr = 0;
    reg [7:0]    rm_cmd   [0:MAXT-1];
    reg [23:0]   rm_addr  [0:MAXT-1];
    integer      rm_nrise [0:MAXT-1];
    reg [31:0]   rm_wdata [0:MAXT-1];
    // ---- tiempos de la transaccion en curso / ultima (por dispositivo) ----
    // instantes de SCK en ps (reg de 64 bits: cocotb no puede leer arreglos `realtime` por VPI)
    reg [63:0]   fl_rise_t [0:255]; reg [63:0] fl_fall_t [0:255];
    reg [63:0]   rm_rise_t [0:255]; reg [63:0] rm_fall_t [0:255];
    integer      fl_nr_now = 0, fl_nf_now = 0, rm_nr_now = 0, rm_nf_now = 0;   // pulsos de la tx actual
    reg [7:0]    c_cmd;  reg [23:0] c_addr; reg [7:0] c_mode; reg [31:0] c_wd;
    // ---- invariantes ----
    integer      n_both_cs = 0, n_sck_idle = 0;
    integer      sck_cnt_flash = 0, sck_cnt_ram = 0;

    wire act_f = ~cs_f_n, act_r = ~cs_r_n;
    reg fl_open = 0, rm_open = 0;      // evita contar el x->1 inicial de CS_N como fin de transaccion

    always @(negedge cs_f_n) begin
        fl_nr_now = 0; fl_nf_now = 0; c_cmd = 0; c_addr = 0; c_mode = 0; fl_open = 1;
    end
    always @(negedge cs_r_n) begin
        rm_nr_now = 0; rm_nf_now = 0; c_cmd = 0; c_addr = 0; c_wd = 0; rm_open = 1;
    end

    always @(posedge sck) begin
        if (act_f) begin
            if (fl_nr_now < 256) fl_rise_t[fl_nr_now] = $realtime * 1000.0;
            if      (fl_nr_now < 8)  c_cmd  = {c_cmd[6:0], io_o[0]};
            else if (fl_nr_now < 14) c_addr = {c_addr[19:0], io_o};
            else if (fl_nr_now < 16) c_mode = {c_mode[3:0], io_o};
            fl_nr_now = fl_nr_now + 1;
        end
        if (act_r) begin
            if (rm_nr_now < 256) rm_rise_t[rm_nr_now] = $realtime * 1000.0;
            if      (rm_nr_now < 8)  c_cmd  = {c_cmd[6:0], io_o[0]};
            else if (rm_nr_now < 32) c_addr = {c_addr[22:0], io_o[0]};
            else if (c_cmd == 8'h02 && rm_nr_now < 64) c_wd = {c_wd[30:0], io_o[0]};
            rm_nr_now = rm_nr_now + 1;
        end
    end
    always @(negedge sck) begin
        if (act_f && fl_nf_now < 256) begin fl_fall_t[fl_nf_now] = $realtime * 1000.0; fl_nf_now = fl_nf_now + 1; end
        if (act_r && rm_nf_now < 256) begin rm_fall_t[rm_nf_now] = $realtime * 1000.0; rm_nf_now = rm_nf_now + 1; end
    end

    always @(posedge cs_f_n) if (fl_open && nf < MAXT) begin
        fl_open = 0; fl_cmd[nf] = c_cmd; fl_addr[nf] = c_addr; fl_mode[nf] = c_mode; fl_nrise[nf] = fl_nr_now; nf = nf + 1;
    end
    always @(posedge cs_r_n) if (rm_open && nr < MAXT) begin
        rm_open = 0; rm_cmd[nr] = c_cmd; rm_addr[nr] = c_addr; rm_nrise[nr] = rm_nr_now; rm_wdata[nr] = c_wd; nr = nr + 1;
    end

    // invariantes del bus (muestreo en el flanco de subida de clk)
    always @(posedge clk) begin
        if (cs_f_n === 1'b0 && cs_r_n === 1'b0) n_both_cs = n_both_cs + 1;
        if (sck === 1'b1) begin
            if (act_f) sck_cnt_flash = sck_cnt_flash + 1;
            else if (act_r) sck_cnt_ram = sck_cnt_ram + 1;
            else n_sck_idle = n_sck_idle + 1;
        end
    end
endmodule
