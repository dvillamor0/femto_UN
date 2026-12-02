# Suite de verificación de femto_UN (cocotb + banco Verilog nativo)

Los `test_*.py` siguen siendo **cocotb**: reloj/reset, pines de entrada (`RXD`, `irq`), lectura de registros internos, señales y
modelos, y **todos los `assert`**. Todo lo demás vive en un **banco Verilog nativo** (`tb/`): el SoC bajo prueba, la flash QSPI, la SPI
RAM, el receptor UART, el observador del bus SPI, el ensamblador RV32I, el ISS de referencia y el firmware de cada prueba. Los
`.py` ya **no importan** `rvlib`, `soc`, `fw` ni `spimodels` (el directorio `test/lib` se eliminó). Cada prueba corre en su propia
simulación y **guarda su `.fst`**. El flujo `iverilog → vvp → gtkwave` sigue el `Makefile` de
<https://github.com/cicamargoba/VLSI/tree/main/femtoRV>. **No se modifica el RTL** (`../src`).
Modelos y licencias: [`tb/models/README.md`](tb/models/README.md).

## Requisitos
Icarus Verilog ≥ 12, Python ≥ 3.9 y `pip install -r requirements.txt` (cocotb 2.0.0, pytest). GTKWave opcional.

## Uso
```bash
make                    # acceptance (lo que corre el CI)
make all JOBS=4         # unit + integration + functional + e2e + acceptance + report
make unit | integration | functional | e2e | acceptance
make unit-quark  unit-regfile  unit-multidrop  unit-uart  unit-ram  integration-soc  integration-isa
make acceptance T=req05           # solo las pruebas cuyo nombre case con la expresión regular T
make wave F=results/standard/acceptance/06_test_req05b_uart_tx_baud_at_25mhz.fst   # GTKWave + test_femto.gtkw
make report | clean
```
`make <nivel>` devuelve error si alguna prueba falla (el resumen siempre se imprime).

## Cómo se reparte el trabajo (cocotb ↔ Verilog)
| Verilog (`tb/`, `*/tb_*.v`) | cocotb (`*/test_*.py`) |
|---|---|
| DUT, flash `spiflash` (PicoSoC), SPI RAM `spiram_model`, `uart_mon` (PicoSoC), `spi_bus_mon` | `clk`, `resetn`/`reset`, `RXD`, `irq` |
| Arma el programa de cada prueba (rvasm.vh, fw.vh) y calcula la referencia (ALU, saltos, ISS) | Arranca la CPU, espera el halt, lee registros (`regfile.u_sram.mem`), TXD/LEDS, memorias y transacciones SPI |
| Publica expectativas: `halt_addr`, `exp_idx/exp_val`, `ram_a/ram_v`, `info[]`, `iss_*` | Compara y hace `assert` |

Protocolo: cocotb escribe `tc` (nº de prueba) y `sub` (caso) y da un pulso a `build`; ver `tb/soc_bench.vh`.

## Ondas
`results/<perfil>/<nivel>/<NN>_<prueba>.fst` (más `.xml` y `.log`). En los niveles SoC la jerarquía es **`femto_TB.uut` = `femto`**, así
que abren con [`test_femto.gtkw`](test_femto.gtkw) (el de VLSI adaptado a las señales del RTL actual: `spi_sck`, `spi_cs_flash_n`,
`spi_cs_ram_n`, `spi_io_o/oe/i`, `mapped_spi_multidrop.*`, `per_uart.uart0.*`). En `unit_*` el `uut` es el módulo bajo prueba.

## Niveles
| Nivel | Python | Banco Verilog | Pruebas |
|---|---|---|---|
| `unit-quark` | `unit/test_unit_quark.py` | `unit/tb_unit_quark.v` | 29 (ISA, latencias, aleatorio vs ISS, CSR, IRQ, MRET) |
| `unit-regfile` | `unit/test_unit_regfile.py` | (DUT directo) | 6 |
| `unit-multidrop` | `unit/test_unit_multidrop.py` | `tb/femto_TB_multidrop.v` | 22 |
| `unit-uart` | `unit/test_unit_uart.py` | (DUT directo) | 11 |
| `unit-ram` | `unit/test_unit_ram.py` | `unit/tb_ram.v` | RAM mini y de pila |
| `integration-soc` | `integration/test_integration.py` | `integration/tb_integration.v` | 13 |
| `integration-isa` | `integration/test_integration_isa.py` | `integration/tb_integration_isa.v` | 46 |
| `functional` | `functional/test_functional.py` | `functional/tb_functional.v` | 17 |
| `e2e` | `e2e/test_e2e.py` | `e2e/tb_e2e.v` | 6 |
| `acceptance` | `acceptance/test_acceptance.py` | `acceptance/tb_acceptance.v` | 10 |

## Cambios del RTL que reflejan las pruebas
* **UART**: 217 ciclos/bit a 25 MHz; `tx_wr` por nivel; `rx_ack` limpia `rx_avail` y `rx_error`.
* **MappedSPIMultidrop**: un solo motor para flash y RAM; direcciones muestreadas al aceptar el strobe; `rdata` estable hasta el siguiente pedido.
* **Quark**: CSR (`mstatus`, `mtvec`, `mepc`, `mcause`, `cycle/cycleh`), interrupción externa y MRET; **`ECALL`/`EBREAK` ya no son NOP: ejecutan MRET**.
* La instrucción de la dirección 0 sí se ejecuta (sin NOP sacrificial de DEF-R1). Las pruebas de RAM comprueban 32 bits.
