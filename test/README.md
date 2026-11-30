# Suite de verificación de femto_UN (testbenches Verilog nativos)

Pruebas **sin cocotb ni Python**: cada prueba es una tarea de un testbench Verilog (`tb_*.v`) que se compila con Icarus Verilog,
se ejecuta con `vvp` y **guarda su propio `.fst`**. El flujo (`iverilog → vvp → gtkwave`, lista `OBJS` del diseño, jerarquía
`femto_TB.uut`) sigue el `Makefile` de <https://github.com/cicamargoba/VLSI/tree/main/femtoRV>. **No modifica el RTL** (`../src`).
Los modelos de simulación y sus licencias están en [`lib/models/README.md`](lib/models/README.md).

## Requisitos
Icarus Verilog ≥ 12 (`apt install iverilog`) y, para ver ondas, GTKWave (`apt install gtkwave`). Opcional: `riscv64-unknown-elf-gcc` para `firmware/`.

## Uso
```bash
make                  # todo: unit + integration + functional + e2e + acceptance + report   (~1 min con JOBS=4)
make unit             # unit_quark unit_regfile unit_multidrop unit_uart
make integration      # integration_soc (13) + integration_isa (46, una por instrucción / CSR / IRQ)
make functional | e2e | acceptance
make acceptance T=5   # solo la prueba 5 de ese nivel
make list             # lista numerada de todas las pruebas
make wave F=results/standard/acceptance/05_req05a_uart_tx_baud_at_24mhz.fst   # GTKWave + test_femto.gtkw
make report | clean   # JOBS=N paraleliza
```
`make` devuelve error si alguna prueba falla (el resumen siempre se imprime). Ejecución manual de una prueba:
`vvp sim_build/acceptance.vvp -fst +T=5 +FST=/tmp/x.fst` (`+LIST` lista, `+T=0` corre todas en una sola simulación).

## Salidas
`results/<perfil>/<nivel>/<NN>_<prueba>.fst` y `.log` por prueba, `results/<perfil>/<nivel>.log` y `summary.txt` (`make report`).
Cada prueba imprime `RESULT|nivel|n|nombre|PASS/FAIL|checks|fallos|tiempo`.

### Ondas
Todos los `.fst` de los niveles SoC tienen la jerarquía **`femto_TB.uut` = `femto`**, así que abren con
[`test_femto.gtkw`](test_femto.gtkw): `gtkwave <archivo>.fst test_femto.gtkw`. Ese `.gtkw` es el de VLSI **adaptado al RTL actual**:
`clk`, `resetn`, `CPU.PC`, `TXD`, `RXD` se mantienen; `spi_clk/spi_cs_n/spi_miso/spi_mosi/spi_*_ram` y `mapped_spi_flash.*` ya no existen
(bus multi-drop) y pasaron a `spi_sck`, `spi_cs_flash_n`, `spi_cs_ram_n`, `spi_io_o/oe/i[3:0]` y `mapped_spi_multidrop.*`; se añadieron `CPU.state`, `LEDS` y la UART
(`per_uart.uart0.*`). Los niveles `unit_*` tienen como `uut` el módulo bajo prueba (Quark, regfile, Multidrop, UART), por lo que el `.gtkw` solo resuelve las señales que existan allí.

## Niveles
| Nivel (`make …`) | Archivo | Pruebas | Objetivo |
|---|---|---|---|
| `unit_quark` | `unit/tb_unit_quark.v` | 29 | ISA completa contra el ISS (`lib/rviss.vh`), latencias, aleatorio diferencial con/sin esperas, **CSR, interrupción, MRET** |
| `unit_regfile` | `unit/tb_unit_regfile.v` | 6 | Banco de registros sobre la macro SRAM 1RW1R |
| `unit_multidrop` | `unit/tb_unit_multidrop.v` | 22 | QSPI `0xEB` y SPI `0x03/0x02`, SCK, fases `io_oe`, prioridades, reset, tráfico aleatorio, dirección muestreada en el strobe, `rdata` estable |
| `unit_uart` | `unit/tb_unit_uart.v` | 11 | UART refactorizada (217 ciclos/bit), `tx_wr` por nivel, `rx_ack`, error de trama |
| `integration_soc` | `integration/tb_integration.v` | 13 | Primer fetch, mapa de direcciones, RAM de 32 bits, busy, UART, alias |
| `integration_isa` | `integration/tb_integration_isa.v` | 46 | Una por instrucción (traza de PC + registros vs ISS) + CSR/IRQ/MRET/ECALL/EBREAK |
| `functional` | `functional/tb_functional.v` | 15 | Programas RV32I sobre el SoC |
| `e2e` | `e2e/tb_e2e.v` | 6 | Solo pines: hola mundo, Fibonacci, eco, LED, reset, autotest ISA |
| `acceptance` | `acceptance/tb_acceptance.v` | 10 | REQ-01 … REQ-08 |

## Cambios del RTL que reflejan las pruebas
* **UART** (`src/uart.v`): `CLKS_PER_BIT = (f + baud/2)/baud = 217` a 25 MHz; `tx_wr` es un **nivel** (si el firmware no lo baja, retransmite); `rx_ack` limpia `rx_avail` y `rx_error`.
* **MappedSPIMultidrop**: un solo motor para flash y RAM; direcciones muestreadas al aceptar el strobe; `*_rdata` comparten registro y se mantienen hasta el siguiente pedido.
* **Quark**: ahora tiene CSR (`mstatus`, `mtvec`, `mepc`, `mcause`, `cycle/cycleh`), interrupción externa y MRET. **`ECALL`/`EBREAK` ya no son NOP: ejecutan MRET** (PC ← `mepc`). `mepc`/`mcause` no son escribibles por CSR.
* La instrucción de la dirección 0 **sí** se ejecuta (ya no hace falta el NOP sacrificial de DEF-R1; `SAC_NOP` en `lib/soc_tb.vh` lo reactiva).
* Las pruebas de RAM comprueban 32 bits (antes se enmascaraban a 31).

## Resultados actuales (7 fallos, todos de comportamiento real del diseño, no de las pruebas)
| Prueba | Causa |
|---|---|
| `integration_soc/i06`, `integration_isa/isa_sb`, `isa_sh`, `functional/f10`, `e2e/e06` y `acceptance/req02` (grupos SB/SH y LB/LH/LBU/LHU de RAM) | **DEF-S3**: `MappedSPIMultidrop` solo lee/escribe palabras completas: `ram_wr = cs[6] & wr` ignora `mem_wmask` y la dirección de byte sin alinear llega a la RAM, por lo que `sb/sh` corrompen el resto de la palabra y los loads parciales de RAM no son correctos |
| `acceptance/req05a` | Con 24 MHz y 217 ciclos/bit el baud real es 110 599 (**−3,99 %**, fuera de ±3 %). A 25 MHz el error es +0,01 % (`req05b` pasa). La UART está dimensionada para 25 MHz |
