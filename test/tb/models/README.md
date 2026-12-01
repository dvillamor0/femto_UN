# Modelos de simulación: procedencia y licencias

Las pruebas de `test/` usan **cocotb solo para estímulo, lectura de registros/señales y `assert`**; ya no hay modelos escritos en Python
(el antiguo `test/lib` se eliminó). Todo lo que rodea al DUT (flash QSPI, SPI RAM, receptor UART, observador del bus SPI,
ensamblador RV32I, ISS y firmware de prueba) es Verilog, con la procedencia que se indica aquí.
Cada archivo conserva (o declara) su licencia en su propia cabecera.

| Archivo | Qué es | Origen | Licencia | Cómo se usa |
|---|---|---|---|---|
| `tb/models/spiflash.v` | Modelo de flash SPI/QSPI (incluye *Fast Read Quad I/O* `0xEB`) | **PicoSoC / PicoRV32** – <https://github.com/YosysHQ/picorv32/blob/main/picosoc/spiflash.v> (© 2017 Claire Xenia Wolf) | **ISC** – <https://github.com/YosysHQ/picorv32/blob/main/COPYING> | Copia del original **con 4 modificaciones mínimas**, listadas en la cabecera del archivo y en `tb/models/spiflash.patch` (`powered_up=1`, `latency=4`, memoria de 4 MiB, `$readmemh` solo con `+firmware=`). La cabecera de copyright/permiso original se conserva íntegra. |
| `tb/models/uart_mon.v` | Decodificador UART 8N1 (monitor de `TXD`) | Bloque `always` del decodificador serie de **PicoSoC** – <https://github.com/YosysHQ/picorv32/blob/main/picosoc/icebreaker_tb.v> | **ISC** (misma licencia que arriba) | La lógica de muestreo es la del original; se envuelve en un módulo, se guardan los bytes y se valida el bit de parada. Cabecera ISC conservada y modificaciones declaradas. |
| `test/fpga/fpga_models.v` → `spiram_model` | SPI RAM `0x03`/`0x02`, dirección de 24 bits, un bit por línea | **Este mismo repositorio** (femto_UN) | **Apache-2.0** (`LICENSE` en la raíz) | Se usa **sin modificar**. |
| `tb/spi_bus_mon.v` | Observador pasivo del bus SPI (registra transacciones, fases `io_oe`, invariantes) | Código propio de femto_UN | Apache-2.0 | – |
| `tb/soc_bench.vh`, `rng.vh`, `rvasm.vh`, `rviss.vh`, `fw.vh`, `femto_TB_multidrop.v`, `fst_dump.v` | Banco del SoC para cocotb, mini-ensamblador RV32I, ISS de referencia, firmware de prueba, volcado `.fst` | Código propio de femto_UN (portado de los antiguos `rvlib.py`, `soc.py`, `fw.py`, `spimodels.py`) | Apache-2.0 | – |
| `macros/sky130_sram_32x32_1rw1r.v` | Modelo de la macro SRAM del banco de registros | Este repositorio (OpenRAM) | según su cabecera | Sin modificar. |

## Verificación de la licencia (ISC)

* `COPYING` de `YosysHQ/picorv32` es una licencia **ISC**: permite "use, copy, modify, and/or distribute this software for any purpose
  with or without fee" siempre que el aviso de copyright y de permiso aparezca en todas las copias. Por eso `spiflash.v` y
  `uart_mon.v` llevan el encabezado completo del original.
* El archivo `spiflash.v` de `picosoc` comparado con la copia que hay en el repositorio de referencia
  (<https://github.com/cicamargoba/VLSI/tree/main/femtoRV/cores/sim_spi_flash/spiflash.v>) **no es idéntico**: esa copia ya venía
  modificada (`powered_up=1`, puertos de salida comentados/reasignados, memoria de otro tamaño; ver `diff`). Por eso se partió **del original de PicoSoC** y no de esa copia.

## Lo que NO se copió y por qué

* `cicamargoba/VLSI` **no tiene un `LICENSE`/`COPYING` propio en la raíz** (solo hay licencias dentro de los subárboles de terceros `reference/ITA-CORES/...`, que son otros proyectos) y `cores/sim_spi_ram/spiram.v` no tiene cabecera de licencia,
  así que no se puede afirmar que su copia esté permitida. Además es una RAM de 32 KiB con 15 bits de dirección (2 bytes de dirección),
  incompatible con el protocolo de `MappedSPIMultidrop` (`0x03/0x02` + `0x00` + 16 bits de dirección). Del repositorio de VLSI solo se
  tomó como **referencia** la estructura del flujo `iverilog → vvp → gtkwave` del `Makefile` y la jerarquía `femto_TB.uut`
  (el `Makefile` y los testbenches de `test/` son código nuevo; no se copió texto de ese repositorio).
