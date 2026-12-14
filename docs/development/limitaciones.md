---
title: "Limitaciones conocidas"
permalink: /development/limitaciones/
lead: "Lo que hoy no funciona, o funciona con condiciones, con su causa en el RTL y la forma de evitarlo. Ordenado por impacto para quien escribe firmware o conecta hardware."
---

## Cómo leer esta lista {#como-leer}

Cada entrada indica de dónde sale la afirmación:

- **Medido**: aparece en los resultados de la suite del repositorio.
- **RTL**: se deduce de leer el código fuente, sin simularlo aquí.
- **Diseño**: es una decisión de diseño documentada en el propio RTL.

## Resumen {#resumen}

| ID | Área | Resumen | Origen | Gravedad |
|---|---|---|---|---|
| L1 | UART | **Resuelta en `main`**: la UART nueva da 217 ciclos por bit (115 207 baudios a 25 MHz) | RTL | — |
| L2 | UART | **Resuelta en `main`**: el receptor nuevo evalúa el bit de parada a mitad de bit | RTL | — |
| L3 | RAM | Los accesos de byte y media palabra no funcionan; solo `lw` y `sw` alineados | RTL y medido | Alta |
| L4 | CPU | `ecall` y `ebreak` actúan como `mret`; no hay excepciones ni `fence` | Diseño | Media |
| L5 | CPU | Direcciones truncadas a 24 bits | Diseño | Info |
| L6 | CPU | Los registros (flip-flops sin *reset*) arrancan sin valor definido | Diseño | Media |
| L7 | SoC | Las direcciones sin mapear hacen alias a la flash; escribir en la flash no hace nada | Diseño | Info |
| L8 | Memorias | Requieren flash con QE activo y RAM con dirección de 3 bytes | Diseño | Media |
| L9 | FPGA | Lazo combinacional: `nextpnr` necesita `--ignore-loops` | RTL | Media |
| L10 | Pruebas | En la última medición, 7 de 164 pruebas fallaban: seis por el defecto DEF-S3 del RTL y `REQ-05a` por usar un reloj de 24 MHz (medición anterior a los últimos cambios) | Medido | Media |
| L11 | ASIC | Restos de la macro SRAM del banco de registros en `open_ram/`, `README` de `open_ram/macros/` obsoleto y falta el `src/config.stack_only.json` que cita `config.json` | RTL | Baja |
| L12 | ASIC | La netlist `tt_um_femto.v` del repositorio solo instancia la macro de la RAM de pila: es anterior a la configuración actual con las dos RAM | RTL | Baja |
| L13 | SoC | La mini RAM tiene 16 palabras reales: su ventana de 128 B repite la mitad baja | Diseño | Info |

## L1 · Velocidad de la UART (resuelta) {#l1}

El generador de baudios anterior daba 192 ciclos por bit (130 208 baudios, +13 %). El *commit* `0b692c7` reescribió `uart.v` con contadores y redondeo al entero más próximo: con 25 MHz salen **217 ciclos por bit, 115 207 baudios** (+0,006 %). Detalle en [UART]({{ '/development/uart/' | relative_url }}#baudios).

**Qué tener en cuenta.** El divisor depende del parámetro `freq_hz` (25 MHz), no del reloj real: a otro reloj, la velocidad se desvía en proporción (a 24 MHz sería −3,99 %).

## L2 · Bit de parada del receptor (resuelta) {#l2}

El receptor nuevo evalúa el bit de parada a mitad de bit y vuelve a `IDLE` sin esperar más, de modo que reconoce de inmediato una trama consecutiva. Es una conclusión de leer el RTL; no se ha simulado aquí.

## L3 · Accesos de byte y media palabra a la RAM {#l3}

La CPU envía `mem_address[15:0]` sin alinear y el controlador siempre escribe 32 bits sin máscara. Un `sb` o `sh` sobre la RAM no actúa como un almacenamiento parcial, y un `lb` o `lh` recibe 32 bits que empiezan en una dirección no alineada.
Las pruebas `i06`, `f10`, `sb` y `sh` fallan por esto.

**Qué hacer.**

- Usa solo `lw` y `sw` alineados en `0x0001_0000` y siguientes.
- No coloques `char`, `short` ni estructuras compactas en la RAM.
- Las constantes en flash no tienen esta restricción: `lb`, `lh`, `lbu` y `lhu` funcionan.

## L4 · `ecall`, `ebreak`, excepciones y `fence` {#l4}

`MRET` se decodifica como cualquier instrucción `SYSTEM` con `funct3 = 0`, de modo que `ecall` y `ebreak` saltan a `mepc` (que vale 0 hasta la primera interrupción). No hay excepciones: solo existe la línea de interrupción. `fence` decodifica como `jal`. Las pruebas que esperaban que `ecall` y `ebreak` fueran instrucciones nulas (ISA `ecall`/`ebreak` y `test_rdcycle_and_system`) fallan por esta causa. Evita ambas instrucciones en el firmware.

## L5 · Direcciones de 24 bits {#l5}

`ADDR_WIDTH = 24`: `PC`, `auipc` y las direcciones de carga o almacenamiento se truncan. Hay alias cada 16 MiB. Solo afecta a programas que generen direcciones fuera de la ventana de interés.

## L6 · Estado inicial indeterminado {#l6}

El banco de registros son flip-flops sin *reset* y no se inicializa: `x1`–`x31` arrancan con contenido arbitrario. Inicialízalos al arrancar (lo hace `crt0.S`). El contador `cycles` sí se pone a cero con el *reset*.

## L7 · Direcciones sin mapear {#l7}

El decodificador cae por defecto en la flash: leer fuera de los rangos de la RAM y la UART devuelve datos de la flash, no un error. Escribir en el rango de la flash no genera tráfico SPI.

## L8 · Requisitos de las memorias {#l8}

- **Flash:** el controlador solo implementa *Fast Read Quad I/O* (`0xEB`). Si el bit QE de la flash está desactivado, IO2 e IO3 no actúan como datos y la lectura falla.
- **RAM:** solo SPI estándar con comandos `0x03` y `0x02`, con tres bytes de dirección (`0x00` seguido de 16 bits). Las RAM de dos bytes de dirección no son compatibles, y la RAM debe permitir leer y escribir 32 bits seguidos en una sola transacción.

## L9 · Lazo combinacional {#l9}

Entre `MappedSPIMultidrop` y la CPU (`writeBack`, `aluWr`) existe un lazo combinacional. Para la FPGA, `nextpnr-ecp5` necesita `--ignore-loops`, y su informe de frecuencia deja de ser concluyente para ese camino.

## L10 · Estado de la suite de pruebas {#l10}

La última ejecución completa (`make -k acceptance`) dio **157 de 164 pruebas superadas**. Los siete fallos:

- **DEF-S3** (seis pruebas: `i06`, `isa_sb`, `isa_sh`, `f10`, `e06` y `req02`): defecto del RTL, relacionado con los accesos de byte y media palabra a la RAM (L3).
- **`REQ-05a`**: mide la velocidad con un reloj de referencia de 24 MHz; con el divisor de 25 MHz da −3,99 % y queda fuera de ±3 %. Véase [UART]({{ '/development/uart/' | relative_url }}#pruebas).

La constante de 208 ciclos por bit ya no existe: las pruebas usan 217. Desglose por nivel en [Verificación]({{ '/development/verificacion/' | relative_url }}).

**Esas cifras son anteriores a los últimos cambios.** Desde entonces el autotest de ISA ya no hace accesos de byte ni de media palabra sobre la SPI RAM (esos grupos usan la mini RAM) y `test/tools/defects.py` ya no atribuye `e06` ni `req02` a DEF-S3. Hay que repetir `make -k acceptance` para saber el recuento actual.

## L11 · Macros SRAM: restos por limpiar {#l11}

Las dos macros OpenRAM en uso (pila y mini RAM) tienen ya `.v`, `.lef`, `.gds` y `.lib` en `open_ram/macros/`. El banco de registros dejó de ser una macro, pero quedan sus restos: `open_ram/sram_32x32_1rw1r_config.py` y los archivos `sky130_sram_32x32_1rw1r.*` de `open_ram/macros/`, que nada usa, y el `README.md` de esa carpeta, que sigue describiendo la macro y diciendo que faltan el LEF, el GDS y el `.lib`. Además, un comentario de `src/config.json` remite a `src/config.stack_only.json`, que no existe. Detalles en [Flujo ASIC]({{ '/development/asic/' | relative_url }}#macro).

## L12 · Netlist desactualizada {#l12}

`tt_um_femto.v` se genera con `make submission` y solo instancia la macro `sky130_sram_stack_32x32`: corresponde a una síntesis con `FEMTO_STACK`. `src/config.json` define ahora `FEMTO_MINI_STACK` (pila y mini RAM) y `info.yaml` lista también `femto_miniram.v`. Hasta regenerar la netlist, `make fpga-bit-gl` no refleja la configuración actual.

## L13 · Mini RAM de 16 palabras {#l13}

La macro `sky130_sram_miniram_32x32` tiene `num_words = 16`, aunque el decodificador reserva una ventana de 128 B. `femto_miniram` pasa solo `word_addr[3:0]`, así que `0x0002_0040` apunta a lo mismo que `0x0002_0000`. Un firmware que use más de 64 B de la mini RAM sobrescribe sus propios datos sin ningún aviso. La RAM de pila sí tiene las 32 palabras de su ventana.

## Qué falta por hacer {#pendiente}

1. Eliminar los restos de la macro del banco de registros, actualizar el `README` de `open_ram/macros/` y decidir qué hacer con `src/config.stack_only.json` (L11); regenerar `tt_um_femto.v` con la configuración actual (L12).
2. Corregir DEF-S3 y decidir qué hacer con `REQ-05a` (L10).
3. Añadir máscara de bytes y alineación en el controlador de RAM, o documentar de forma definitiva que solo se admiten palabras completas (L3).
4. Repetir `make all -k` y actualizar [Verificación]({{ '/development/verificacion/' | relative_url }}) y `test/results/` tras los últimos cambios del RTL y de las pruebas, y mantenerlos al día en adelante.
5. Validar en hardware, con la FPGA y con el silicio, la salida esperada de `hello.c`.
