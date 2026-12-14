---
title: "Verificación"
permalink: /development/verificacion/
lead: "Diez niveles de pruebas con cocotb sobre un banco Verilog en Icarus, los requisitos de aceptación, lo que se ha medido y cómo leer esas cifras. Para escribir pruebas nuevas, ve a Cómo crear tests."
---

## Estrategia {#estrategia}

La suite verifica el RTL de `src/` **sin modificarlo**. Se organiza de lo pequeño a lo grande: primero cada módulo aislado, luego el SoC completo y por último el chip visto solo desde sus pines. cocotb arranca la CPU y hace los `assert`; el banco Verilog (`test/tb/`) aporta el SoC, los modelos de flash, SPI RAM y UART, el ensamblador y el simulador de referencia ([detalle]({{ '/development/test-lib/' | relative_url }})).

<figure class="figure">
<img src="{{ '/assets/img/test-niveles.svg' | relative_url }}" alt="Tabla de los diez niveles de la suite, con su número de pruebas, banco Verilog, módulo bajo prueba y oráculo.">
<figcaption>Figura 1. Los niveles de la suite: 164 pruebas.</figcaption>
</figure>

| Nivel | Qué verifica | Carpeta | Pruebas |
|---|---|---|---|
| Unit | El Quark contra un simulador de referencia en Verilog (ISA, latencias, CSR, interrupciones, programas aleatorios); el banco de registros de flip-flops; el controlador multidrop; la UART; la mini RAM y la RAM de pila | `test/unit/` | 29 + 6 + 22 + 11 + 4 |
| Integración | SoC completo: decodificador, protocolo *busy*, UART, y una prueba por cada instrucción RV32I | `test/integration/` | 13 + 46 (ISA) |
| Funcional | Programas RV32I que se ejecutan sobre el SoC (ALU, saltos, pila en RAM, UART, LED, RAMs internas) | `test/functional/` | 17 |
| Extremo a extremo | Firmware real: hola mundo, Fibonacci, eco, LED, reinicio, autotest de ISA | `test/e2e/` | 6 |
| Aceptación | Los requisitos REQ-01 a REQ-08 con criterios cuantitativos | `test/acceptance/` | 10 |

Qué hace cada archivo, con detalle:

- `unit/test_unit_quark.py`: ISA completa contra el ISS de `tb/rviss.vh`, latencias, CSR (`mtvec`, `mstatus`, `mepc`, `mcause`), interrupciones (con `MRET`, `ECALL` y `EBREAK`, enmascaradas, pendientes y sin anidamiento) y programas aleatorios con y sin estados de espera.
- `unit/test_unit_regfile.py`: el banco de registros de flip-flops (`femto_regfile.v`): escritura y lectura, direcciones de los dos grupos de 16 registros, independencia entre registros, protocolo de latencia y que el dato leído se mantiene, sin pasar a `X`, hasta la siguiente lectura.
- `unit/test_unit_multidrop.py`: protocolos QSPI `0xEB` y SPI `0x03`/`0x02`, tiempos de SCK, fases del bus, prioridades, *reset* en mitad de una transacción y tráfico aleatorio.
- `unit/test_unit_uart.py`: trama 8N1, velocidad, `tx_busy`, recepción, error de trama, tramas seguidas, mapa de registros y LED.
- `unit/test_unit_ram.py`: la mini RAM y la RAM de pila (`femto_miniram`, `femto_stackram`); la mini RAM se prueba en sus 16 palabras reales y la pila en sus 32.
- `integration/test_integration.py`: primera lectura, mapa de direcciones, palabras de 31 y 32 bits en la RAM, subpalabras, *handshake* de `busy`, UART y alias de direcciones sin mapear.
- `integration/test_integration_isa.py`: una prueba por instrucción; compara la traza del PC y los registros con el ISS.

## Requisitos de aceptación {#aceptacion}

| ID | Criterio |
|---|---|
| REQ-01 | El banner `OK` aparece en 50 000 ciclos o menos tras el *reset* |
| REQ-02 | Autotest RV32I: 10 de 10 grupos en *pass*. `SW`/`LW` se prueban en la SPI RAM, la mini RAM y la pila (con *push*/*pop*); `SB`/`SH`/`LB`/`LH`/`LBU`/`LHU`, en la mini RAM, porque la SPI RAM solo admite palabras |
| REQ-03 | Palabras de 32 bits íntegras en la RAM SPI |
| REQ-04 | Máximo 240 ciclos por instrucción (al menos 100 kIPS a 24 MHz), medido con `RDCYCLE` sobre 100 instrucciones ALU |
| REQ-05 | UART TX a 115 200 baudios ±3 % con relojes de 24 y 25 MHz (05a y 05b) |
| REQ-06 | UART RX desde un PC a 115 200 ±3 %: con pausa y sin pausa (06a, 06b); la variante de 27 MHz (06c) se eliminó con la UART nueva |
| REQ-07 | Tres estados iniciales aleatorios producen siempre el mismo banner |
| REQ-08 | Arranque con una flash W25Q y una RAM 23LC estándar |

## Resultados medidos {#resultados}

Cifras de una ejecución completa de `make all -k` sobre un *commit* anterior de la rama `dvillamor` (Icarus 12.0, cocotb 2.0.0, perfil `standard`): **164 pruebas, 157 pasan y 7 fallan**.

<div class="callout aviso" markdown="1">
**Estas cifras no se han repetido tras los últimos cambios.** Lo que cambió desde la medición: (1) el banco de registros pasó de macro SRAM a flip-flops, así que las pruebas leen `regfile.mem` en lugar de `regfile.u_sram.mem` y la prueba 6 de `unit-regfile` es ahora `data_held_without_new_read`; (2) el autotest de ISA se reorganizó: los grupos 7 a 9 se llaman «SW/LW (SPI/mini/pila)», «SB/SH (miniram)» y «LB/LH/LBU/LHU (miniram)», y `defects.py` ya no atribuye `e06` ni `req02` a DEF-S3; (3) `unit-ram` prueba 16 palabras en la mini RAM y 32 en la pila. El número de pruebas no cambió. Repite `make all -k` antes de citar estos resultados.
</div>

| Nivel | Pasan | Fallan |
|---|---|---|
| Unit Quark | 29 / 29 | — |
| Unit regfile | 6 / 6 | — |
| Unit Multidrop | 22 / 22 | — |
| Unit UART | 11 / 11 | — |
| Unit RAM | 4 / 4 | — |
| Integración | 12 / 13 | `i06` (acceso de byte y media palabra a la RAM) |
| Integración ISA | 44 / 46 | `isa_sb`, `isa_sh` |
| Funcional | 16 / 17 | `f10` (subpalabras en RAM) |
| Extremo a extremo | 5 / 6 | `e06` (autotest de ISA) |
| Aceptación | 8 / 10 | `req02` (autotest de ISA) y `req05a` (UART a 24 MHz) |

### Cómo leer los fallos {#lectura}

Los siete fallos tienen solo dos causas, y ninguna es un defecto de las pruebas:

<div class="callout analisis" markdown="1">
**1. Subpalabras en la RAM SPI (DEF-S3), en la medición anterior.** La SPI RAM ignora la máscara de bytes: un `sb` o un `sh` reescribe la palabra entera con datos erróneos. Explica `i06`, `f10`, `isa_sb`, `isa_sh`, `e06` y `req02`. En el autotest de ISA, `e06` y `req02` informan `ISA PPPPPPPPFF`: fallan los grupos SB/SH y LB/LH/LBU/LHU. Véase [Bus SPI multidrop]({{ '/development/spi-multidrop/' | relative_url }}).

**2. UART a 24 MHz.** El divisor de la UART se calcula para `clk_freq = 25000000` (217 ciclos por bit). Si la placa corre a 24 MHz, el bit dura los mismos 217 ciclos y la velocidad sale a 110 599 baudios (−3,99 %), fuera de ±3 %: es el criterio de `req05a`. Con 25 MHz (`req05b`) sale a 115 207 baudios y pasa. Véase [UART]({{ '/development/uart/' | relative_url }}#pruebas).
</div>

Los fallos que figuraban en versiones anteriores de esta página (`ecall` y `ebreak`, transmisión UART a 208 ciclos, `e01`–`e05` y el resto de aceptación) **ya pasan** en esta ejecución: las pruebas esperan ahora 217 ciclos por bit, y `ECALL`/`EBREAK` se tratan como `MRET`.

La **aceptación** es lo único que corre el CI (`make acceptance JOBS=2`); en la medición anterior fallaban `req02` y `req05a`; hay que repetirla para saber cómo queda tras la reorganización del autotest.

Tiempo simulado por nivel, para dimensionar la suite: `e2e` 19 ms, `acceptance` 16 ms, `unit_quark` 5,5 ms, `functional` 3,9 ms, `integration_isa` 3,9 ms, `integration` 1,6 ms, `unit_uart` 1,2 ms y `unit_multidrop` 1,1 ms.

## El informe de verificación en PDF {#informe}

`Informe_Verificacion_femto_UN.pdf` documenta la verificación del **silicio fabricado**, en el *commit* `f15fccd`, que tenía controladores separados para la flash y la RAM
(`MappedSPIFlash`, `MappedSPIRAM`) y ocho pines de memoria. Sus cifras (74 de 98 pruebas con el emulador de memoria; 0 de 45 pruebas de SoC con memorias estándar) **no son las del diseño actual**.
Sigue siendo útil para entender los defectos del silicio anterior y las reglas de firmware que de ahí salieron.

## Problemas conocidos de la infraestructura de pruebas {#infraestructura}

- `make native` apunta a `Makefile.native`, que no existe en el repositorio.
- `test/hw/` (`silicon_spi_mem.v`, `tb_soc_emu.v`) y `tools/defects.py` ya no los usa ningún objetivo del `Makefile`; `defects.py` conserva los defectos del silicio anterior (`DEF-F*`, `DEF-S*`).
- `make report` se alimenta de los directorios que haya en `results/<perfil>/`. Un directorio de una ejecución antigua (por ejemplo `integration_soc/`, anterior al nombre actual `integration/`) aparece como un nivel con 0 pruebas; `make clean` lo elimina.
- `test/results/` está versionado, y los resultados guardados pueden no corresponder al último RTL: repite `make all` antes de citarlos.
