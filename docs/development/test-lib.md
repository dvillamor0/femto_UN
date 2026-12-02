---
title: "Banco de pruebas test/tb"
permalink: /development/test-lib/
lead: "Referencia del banco Verilog sobre el que corren las pruebas cocotb: el SoC con su flash, su RAM y su UART, el ensamblador, el simulador de referencia y las rutinas de firmware. Todo lo que no es un assert vive aquí."
---

## Visión general {#vision}

La suite se reparte en dos mitades. **cocotb** (`test_*.py`) pone el reloj, el *reset* y los pines de entrada, lee registros y señales, y hace **todos los `assert`**. El **banco Verilog** (`test/tb/` y un `tb_*.v` por nivel) contiene el SoC bajo prueba, los modelos de memoria y de UART, el programa de cada prueba y la referencia con la que se compara.

<figure class="figure">
<img src="{{ '/assets/img/test-arquitectura.svg' | relative_url }}" alt="A la izquierda cocotb: estímulo, escenario, observación y assert. A la derecha el banco femto_TB con el SoC, la flash, la SPI RAM, el receptor UART, el observador del bus y los archivos que se incluyen. Entre ambos, tc, sub y build hacia el banco; halt, exp, ram e info hacia cocotb.">
<figcaption>Figura 1. Reparto entre cocotb y el banco Verilog. Los <code>.py</code> no importan ninguna biblioteca propia.</figcaption>
</figure>

<div class="callout nota" markdown="1">
Antes de este diseño, las pruebas usaban una biblioteca de Python (`test/lib/`: `rvlib`, `spimodels`, `soc`, `fw`). Se eliminó: ese contenido se portó a Verilog en `test/tb/` y los `.py` ya no importan nada más que `cocotb` y la biblioteca estándar.
</div>

## Qué hay en test/tb {#archivos}

| Archivo | Para qué sirve |
|---|---|
| `soc_bench.vh` | Banco del SoC completo: instancia el DUT y los modelos, define el escenario que se publica a cocotb y el volcado `.fst` |
| `rvasm.vh` | Ensamblador RV32I en funciones y tareas Verilog, más la referencia aritmética (`ref_alu`, `ref_br`) |
| `rviss.vh` | Simulador de referencia (ISS) con decodificación independiente de `rvasm.vh` |
| `fw.vh` | Rutinas de firmware reutilizables (UART, eco, autotest de ISA) |
| `rng.vh` | Generador aleatorio determinista (xorshift32) |
| `spi_bus_mon.v` | Observador pasivo del bus SPI multidrop |
| `femto_TB_multidrop.v` | Banco del controlador `MappedSPIMultidrop` (nivel `unit-multidrop`) |
| `fst_dump.v` | Volcado de ondas para los DUT sueltos (`unit-regfile`, `unit-uart`, `unit-ram`) |
| `models/spiflash.v` | Flash SPI/QSPI de PicoSoC |
| `models/uart_mon.v` | Decodificador UART 8N1 de PicoSoC |
| `../fpga/fpga_models.v` | `spiram_model` (SPI RAM), y los modelos de la W25Q64 y de `USRMCLK` para el *top* de la FPGA |

Los `.vh` no son módulos: se incluyen **dentro** de un módulo `femto_TB` con `` `include ``. Por eso comparten variables (`pc`, `pm_hi`, `tc`, `sub`…) con el banco del nivel.

## Cómo se compone un nivel {#niveles}

Cada nivel SoC es un archivo corto que abre `module femto_TB;`, incluye `soc_bench.vh` y define una tarea `bld`:

```verilog
module femto_TB;
`include "soc_bench.vh"
task bld; begin
    case (tc)
        1: t_f01;  2: t_f02;  // ... una tarea por prueba
    endcase
end endtask
endmodule
```

`soc_bench.vh` ya contiene `always @(posedge build)`, que pone `exp_n = 0; ram_n = 0; nsub = 1;` y llama a `bld`. El `Makefile` compila el banco con `-I test/tb -DBENCH_COCOTB -DFEMTO_MINI_STACK`; el último define activa la mini RAM y la RAM de pila de `femto.v`.

| Nivel | Módulo raíz | Fuentes del DUT |
|---|---|---|
| `unit-quark` | `femto_TB` (`unit/tb_unit_quark.v`) | `femtorv32_quark.v`, `femto_regfile_sram.v`, macro del banco de registros |
| `unit-regfile` | `femto_regfile_sram` + `fst_dump` | `femto_regfile_sram.v`, macro |
| `unit-multidrop` | `femto_TB` (`tb/femto_TB_multidrop.v`) | `MappedSPIMultidrop.v` + modelos |
| `unit-uart` | `peripheral_uart` + `fst_dump` | `perip_uart.v`, `uart.v` |
| `unit-ram` | `tb_ram` + `fst_dump` | `femto_miniram.v`, `femto_stackram.v` y sus macros |
| `integration-soc`, `integration-isa`, `functional`, `e2e`, `acceptance` | `femto_TB` | SoC completo (`SOC_SRC`) + modelos |

## soc_bench.vh: el SoC en el banco {#soc-bench}

**Instancias.** `uut` es el módulo `femto` (la jerarquía `femto_TB.uut` es la que abre `test_femto.gtkw`). Alrededor: `flash0` (`spiflash`), `ram0` (`spiram_model`), `umon` (`uart_mon`, con `ser_half_period = 108`) y `smon` (`spi_bus_mon`). Las cuatro líneas `IO0`–`IO3` forman un bus `tri0` compartido, con buffers triestado controlados por `spi_io_oe`.

**Pines que maneja cocotb:** `clk`, `resetn`, `RXD` e `irq`. Salidas observables: `TXD`, `LEDS`.

**Constantes:** `UART_BASE = 0x400000`, `RAM_BASE = 0x10000`, `RAM_TOP = 0x20000`. El programa se escribe en `` `PMEM `` = `flash0.memory`.

**Volcado de ondas.** Con `+FST=<archivo>` guarda `femto_TB.uut` y el primer nivel de los modelos. Lo pasa solo `run_cocotb_level.sh`.

### Tareas de memoria y de programa

| Tarea | Qué hace |
|---|---|
| `new_prog` | Borra la flash y pone `pc = 0` |
| `end_prog` | Emite el lazo de parada (`jal x0, 0`) y publica su dirección en `halt_addr` |
| `flash_put(a, b)` | Escribe un byte en la flash |
| `ram_set_be(a, v)` | Precarga una palabra en la SPI RAM, **big-endian** |
| `flash_clear` | Limpia la flash hasta la marca de agua `pm_hi` |

## El protocolo con cocotb {#protocolo}

Cada escenario sigue la misma secuencia:

1. cocotb escribe `tc` (número de prueba) y `sub` (caso) y da un pulso a `build`.
2. El banco arma el programa en la flash y **publica** la referencia.
3. cocotb arranca la CPU (`resetn`), espera al lazo de parada, lee el estado y compara.

| Señal publicada | Contenido |
|---|---|
| `halt_addr` | Dirección del lazo de parada |
| `nsub` | Número de casos de la prueba; cocotb repite el ciclo completo por cada `sub` |
| `exp_n`, `exp_idx[]`, `exp_val[]` | Registros esperados (hasta 128), cargados con `ex_reg(i, v)` |
| `ram_n`, `ram_a[]`, `ram_v[]` | Palabras esperadas de la SPI RAM (hasta 64), con `ex_ram(a, v)` |
| `info[0..15]` | Datos propios de la prueba, con `ex_info(k, v)` |

<div class="callout nota" markdown="1">
La referencia se calcula en el banco con funciones **independientes del RTL** (`ref_alu`, `ref_br`, literales, o el ISS), de modo que un error de codificación del ensamblador no se cancela a sí mismo.
</div>

## rvasm.vh: ensamblador y referencia {#rvasm}

### Codificadores

Cada función devuelve la palabra de 32 bits de la instrucción:

| Función | Instrucciones |
|---|---|
| `rv_R(op, rd, rs1, rs2)` | `ADD SUB SLL SLT SLTU XOR SRL SRA OR AND` |
| `rv_I(op, rd, rs1, imm)` | `ADDI SLTI SLTIU XORI ORI ANDI` |
| `rv_SH(op, rd, rs1, shamt)` | `SLLI SRLI SRAI` |
| `rv_L(op, rd, rs1, imm)` | `LB LH LW LBU LHU` |
| `rv_S(op, rs2, rs1, imm)` | `SB SH SW` (nótese el orden: primero el registro fuente) |
| `rv_B(op, rs1, rs2, off)` | `BEQ BNE BLT BGE BLTU BGEU` |
| `rv_LUI`, `rv_AUIPC`, `rv_JAL`, `rv_JALR` | Saltos y constantes altas |
| `rv_RDCYCLE(rd)` | `csrrs rd, cycle, x0` |
| `rv_CSR(f3, rd, csr, rs1_o_uimm)` | `CSRRW/S/C` y sus variantes inmediatas |

Constantes útiles: `ECALL`, `EBREAK`, `NOP`, `MRET` (`0x30200073`) y los números de CSR (`CSR_MSTATUS`, `CSR_MTVEC`, `CSR_MEPC`, `CSR_MCAUSE`, `CSR_CYCLE`, `CSR_CYCLEH`).

### Emisión de programas

| Tarea o función | Efecto |
|---|---|
| `org(a)` | Mueve `pc` a otra dirección (para colocar una rutina de interrupción o datos aparte) |
| `emit(w)` | Escribe la palabra en `pc` y avanza 4 |
| `patch(a, w)` | Reescribe una palabra ya emitida (útil para saltos hacia adelante) |
| `emit_li(rd, v)` | Carga una constante con `LUI` y/o `ADDI` (1 o 2 palabras; `li_words(v)` dice cuántas) |
| `emit_halt(a)` | Emite `jal x0, 0` y devuelve su dirección |
| `init_results`, `store_result(rs)` | Buffer de resultados en memoria plana (`x31` apunta a `RES_BASE = 0x20000`); lo usa `unit-quark` |

El volcado va a `` `PMEM ``, que cada banco define: `flash0.memory` en el SoC y `mem` en `unit-quark`. `pm_hi` es la marca de agua de bytes escritos.

### Referencia aritmética

`ref_alu(op, a, b)` y `ref_br(op, a, b)` calculan el resultado esperado de cualquier operación o salto; `sext32(x, bits)` extiende el signo.

## rviss.vh: el simulador de referencia {#iss}

Un ISS de RV32I en Verilog con decodificación propia. Estado: `iss_mem` (256 KiB), `iss_x[32]`, `iss_pc` y `iss_trace[]` con el PC de cada instrucción (`iss_nt` entradas). Trunca direcciones a 24 bits (`ISS_AMASK`), como el Quark.

| Tarea | Efecto |
|---|---|
| `iss_load_from_pmem` | Copia el programa emitido y pone a cero registros y PC |
| `iss_step` | Ejecuta una instrucción |
| `iss_run(halt, max_steps)` | Ejecuta hasta el PC de parada; si no llega, incrementa `iss_err` |
| `iss_rd`, `iss_wr` | Acceso a la memoria del ISS |

<div class="callout aviso" markdown="1">
**El ISS no modela CSR ni interrupciones**: las instrucciones `SYSTEM` son no-op. Sirve de oráculo para RV32I; las pruebas de interrupción calculan su referencia a mano.
</div>

## Programas aleatorios contra el ISS {#aleatorio}

`unit-quark` genera programas aleatorios y los ejecuta en el ISS y en el RTL. `rng.vh` aporta `rng_seed(s)`, `rng_next(0)` y `rng_range(lo, hi)` (xorshift32: la misma semilla da el mismo programa).

- `gen_random_program(n)` emite `n` elementos mezclando ALU, desplazamientos, `LUI`/`AUIPC`, cargas, almacenamientos, saltos condicionales, `JAL` y `JALR` (todos hacia adelante), con operandos que combinan valores límite (0, −1, `INT_MIN`, `INT_MAX`…) y aleatorios.
- `random_vs_iss(seed, rb, wb)` corre el programa en el ISS y deja publicados `iss_x`, `iss_trace` e `iss_mem`; `rb` y `wb` son los estados de espera máximos de lectura y escritura del modelo de memoria.
- Dos pruebas, con 12 casos (`sub`) cada una: `rand0` (semillas 100+`sub`, sin esperas) y `rand1` (semillas 500+`sub`, con esperas de hasta 4 ciclos).

cocotb compara tres cosas: la traza de PC, los 32 registros y la memoria de datos.

## fw.vh: rutinas de firmware {#fw}

Convención de registros: `x28` = `UART_BASE`, `x27` = carácter, `x29`/`x30` = temporales.

| Tarea | Qué emite |
|---|---|
| `fw_prologue(full)` | Con `full = 1`, pone `x1`–`x31` a 0, fija `sp = 0x1FFFC` y carga `UART_BASE`; con `0`, solo `sp` y la UART |
| `fw_putc(reg)` | Envía el byte de un registro: espera `tx_busy = 0`, escribe el dato, sube y baja `tx_wr` |
| `fw_char(c)`, `fw_puts("…")` | Envían un carácter o una cadena (máximo 32 caracteres) |
| `fw_wait_idle` | Espera a que termine la transmisión |
| `fw_put_hex(reg, n)` | Imprime `n` dígitos hexadecimales (usa `x25`, `x26`, `x27`, `x29`, `x30`) |
| `fw_banner("…")` | Prólogo + texto + espera + parada |
| `fw_echo` | Bucle que devuelve cada byte recibido |
| `fw_chk(reg, esperado, g)` | Marca el bit `g` de `x31` si `reg` no coincide |
| `fw_isa_selftest` | Autotest de ISA: imprime `ISA ` seguido de 10 letras `P`/`F`, una por grupo |

Los diez grupos del autotest (`isa_group_name`): ALU reg-reg, ALU inmediato, desplazamientos, *branches*, JAL/JALR, LUI/AUIPC, cargas de la flash, SW/LW (RAM), SB/SH (RAM) y LB/LH/LBU/LHU (RAM). Los dos últimos fallan hoy por la limitación de la RAM ([Limitaciones]({{ '/development/limitaciones/' | relative_url }}#l3)).

## Modelos {#modelos}

| Modelo | Origen y licencia | Notas |
|---|---|---|
| `spiflash` | PicoSoC (ISC) | Copia con 4 modificaciones mínimas (listadas en su cabecera y en `models/spiflash.patch`): `powered_up = 1`, `latency = 4`, memoria de 4 MiB y `$readmemh` solo con `+firmware=` |
| `uart_mon` | PicoSoC (ISC) | Decodificador envuelto en módulo; guarda cada byte en `bytes[]`, cuenta en `n`, y cuenta en `nerr` los bits de parada incorrectos |
| `spiram_model` | femto_UN (Apache-2.0) | SPI RAM `0x03`/`0x02`, dirección de 24 bits, un bit por línea; la memoria es `ram0.mem[]` |
| `w25q64_model`, `USRMCLK` | femto_UN | Solo para `tb_top_fpga.v`: W25Q64 mínima (el comando `0xEB` solo entrega datos con QE = 1) |

Procedencia y licencias completas: `test/tb/models/README.md`.

## spi_bus_mon: el observador del bus {#spi-bus-mon}

Mira los pines del **maestro** sin intervenir. Registra cada transacción y comprueba invariantes:

- **Flash** (`0xEB`): `fl_cmd`, `fl_addr`, `fl_mode`, `fl_nrise`; una lectura son 28 pulsos de SCK (8 de comando, 6 de dirección, 2 de modo, 4 *dummy*, 8 de datos). El contador es `nf`.
- **RAM** (`0x03`/`0x02`): `rm_cmd`, `rm_addr`, `rm_nrise`, `rm_wdata`; 64 pulsos. El contador es `nr`.
- **Invariantes:** `n_both_cs` (ambos CS# activos a la vez) y `n_sck_idle` (SCK moviéndose sin CS#). Ambos deben quedar en 0.

## femto_TB_multidrop.v {#multidrop}

Banco del controlador solo: cocotb maneja `flash_rstrb`, `ram_rd`, `ram_wr`, las direcciones y los datos. El DUT se instancia con `FLASH_DIV(2)` y `RAM_DIV(5)`. La señal `miso_dly_ps` retrasa la entrada del controlador para emular el tiempo de salida de los esclavos.

## Lo que hace cocotb {#cocotb-helpers}

Cada `test_*.py` define sus propias funciones auxiliares (no hay módulo compartido). Las de `test_functional.py` son representativas:

| Función | Qué hace |
|---|---|
| `build(dut, tc, sub)` | Escribe `tc`/`sub` y da el pulso a `build` |
| `boot(dut, seed, …)` | Arranca el reloj de 25 MHz, rellena el banco de registros con valores aleatorios (el silicio arranca con basura) y suelta el *reset* |
| `reg(dut, i)` | Lee `uut.CPU.regfile.u_sram.mem[i]`; `x0` devuelve 0 |
| `run_to_halt(dut, max)` | Avanza hasta que el PC llega al lazo de parada |
| `uart_text(dut)`, `uart_errors(dut)` | Texto recibido por `umon` y errores de trama |
| `flash_tx(dut)`, `ram_tx(dut)` | Transacciones de `smon` |
| `ram_word(dut, a)` | Palabra de la SPI RAM |
| `check_exp(dut)` | Compara `exp_idx/exp_val` y `ram_a/ram_v` |
| `run_prog`, `run_cases` | `build` + `boot` + `run_to_halt` + `check_exp` (con y sin varios `sub`) |

Para escribir una prueba nueva, véase [Cómo crear tests]({{ '/development/crear-tests/' | relative_url }}).

## Restos y discrepancias {#restos}

- `test/hw/` (`silicon_spi_mem.v`, `tb_soc_emu.v`) y `test/tools/defects.py` ya no los invoca ningún objetivo del `Makefile`; son restos de la versión anterior de la suite.
- `make native` apunta a `Makefile.native`, que **no existe** en el repositorio; el flujo de testbenches autónomos de la versión anterior ya no está disponible.
- `rvasm.vh` y `fw.vh` mencionan en sus comentarios a `rvlib.py` y `fw.py`: son el origen del port, no una dependencia.
